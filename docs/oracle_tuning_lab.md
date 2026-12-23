# Oracle tuning lab

Execution plans on Oracle Database Free 26ai (23.26.4) in Docker, on a copy of the
gold layer. Every experiment is a script in `scripts/oracle/lab/` and every number
below comes from `DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST')`
(actual rows, buffers and time of the last run).

## Setup

| Item | Value |
|---|---|
| Database | Oracle AI Database 26ai Free 23.26.4, PDB `FREEPDB1`, schema `DWH` |
| Test table | `fact_sales_big`: every `fact_sales` row copied 50 times = **3,018,950 rows** |
| Partitioning | `INTERVAL` by month on `order_date` (NOT NULL here), **38 partitions** |
| Dimensions | `dim_customers` (18,484 rows), `dim_products` (295 rows) |
| Plan privileges | `SELECT_CATALOG_ROLE` for `dwh` (`00_grants_sysdba.sql`) |

```bash
docker exec -i dwh-oracle sqlplus -s / as sysdba < scripts/oracle/lab/00_grants_sysdba.sql
docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' < scripts/oracle/lab/01_setup_big_fact.sql
```

How to read the plans:
- **E-Rows** = the optimizer's estimate, **A-Rows** = actual rows. A large gap is the first thing to look for.
- **Starts** = how many times a step ran. **Buffers** = logical reads (blocks).
- **access** = the condition is used to *find* rows (e.g. in an index); **filter** = rows are read first, then checked.
- **Pstart / Pstop** = partitions read: numbers (static pruning), `KEY` (decided at run time), `1 / 1048575` (all).

## Summary

| # | Experiment | Bad | Good | Gain |
|---|---|---|---|---|
| 1 | Stale statistics | NESTED LOOPS, 6,089K buffers, 4.98 s | HASH JOIN + group-by placement, 45.8K buffers, 0.79 s | 133x fewer blocks, 6.3x faster |
| 2 | Index column order | `(order_date, customer_key)`: skip scan, 622 index blocks | `(customer_key, order_date)`: range scan, 16 index blocks | 39x fewer index blocks |
| 3 | Function / conversion on the column | `TRUNC(order_date)`: no index, no pruning, 45,526 buffers | range on the column: index + pruning, 236 buffers | 193x fewer blocks |
| 4 | Partition pruning | `EXTRACT(YEAR ...)`: 38 partitions, 45,526 buffers | date range: 12 partitions, 2,829 buffers | 16x fewer blocks, ~20x faster |
| 5 | Star transformation | hash joins + full scan of 3,018K fact rows, 25,062 disk reads, 0.79 s | local bitmap indexes + star transformation: 41,400 fact rows, 1,202 disk reads, 0.20 s | 21x fewer disk reads, 4x faster |
| 6 | DROP PARTITION + global index | plain drop: global index UNUSABLE, lookup = full scan, 25,686 buffers; REBUILD 6.3 s | `UPDATE GLOBAL INDEXES`: index stays VALID, drop 0.03 s, lookup 4 buffers | no outage, no rebuild |
| 7 | Partition exchange | conventional INSERT straight into the fact table | load a staging table, then `EXCHANGE PARTITION`: segments swap owners, no row copied | constant-time publish, users never see a half-loaded month |

---

## 1. Stale statistics (`02_stale_statistics.sql`)

**Scenario:** statistics were gathered while the table was empty; the nightly load then
inserted 3 million rows and nobody gathered statistics again (`NUM_ROWS = 0`, real rows 3,018,950).
Query: total sales per country (fact joined to `dim_customers`, no filter).

**A) Stale statistics**
```
| Id | Operation                     | Name           | Starts | E-Rows | A-Rows | Buffers |
|  3 |    NESTED LOOPS               |                |      1 |      1 |  3018K |   6089K |
|  6 |       TABLE ACCESS FULL       | FACT_SALES_BIG |     38 |      1 |  3018K |   25772 |
|  7 |      INDEX UNIQUE SCAN        | SYS_C008959    |  3018K |      1 |  3018K |   3044K |
|  8 |     TABLE ACCESS BY INDEX ROWID| DIM_CUSTOMERS |  3018K |      1 |  3018K |   3018K |
```
The optimizer expected **1** fact row and chose NESTED LOOPS: the customer lookup ran
**3 million times** (Starts). 4.98 s.

**B) After `DBMS_STATS.GATHER_TABLE_STATS(..., no_invalidate => FALSE)`**
```
| Id | Operation          | Name           | Starts | E-Rows | A-Rows | Buffers |
|  3 |    HASH JOIN       |                |      1 |  18484 |  18482 |   45842 |
|  4 |     TABLE ACCESS FULL | DIM_CUSTOMERS |     1 |  18484 |  18484 |     316 |
|  5 |     VIEW           | VW_GBC_5       |      1 |  18652 |  18482 |   45526 |
|  6 |      HASH GROUP BY |                |      1 |  18652 |  18482 |   45526 |
|  8 |        TABLE ACCESS FULL | FACT_SALES_BIG | 38 |  3018K |  3018K |   45526 |
```
Estimates match reality. HASH JOIN, and the optimizer rewrote the query
(**group-by placement**, `VW_GBC_5`): it aggregated 3 million fact rows to 18,482
customers *before* the join. 0.79 s.

**Lessons**
- Same SQL, same data, same indexes: only the statistics changed. First question in tuning: *is E-Rows close to A-Rows?*
- No dynamic sampling note: with statistics present (even wrong ones), the optimizer trusts them. A load must gather statistics.
- `no_invalidate => FALSE` drops old cursors at once; the default (rolling invalidation) can keep the old plan for a while.
- Same `SQL_ID`, different `Plan hash value` (1256445664 -> 808618034): the first thing to check when "it was fast yesterday".
- Side effect: once the table is known to be large, Oracle switched to **direct path reads** (Reads 363 -> 25,068) so a big scan does not flush the buffer cache.

## 2. Column order in a composite index (`03_index_column_order.sql`)

Query: one customer (the most active one, key 186) since 2013:
`WHERE customer_key = 186 AND order_date >= DATE '2013-01-01'` (3,400 rows).

| | A) `(order_date, customer_key)` | B) `(customer_key, order_date)` |
|---|---|---|
| Operation | `INDEX SKIP SCAN` | `INDEX RANGE SCAN` |
| Predicates | `access(ORDER_DATE>=... AND CUSTOMER_KEY=186)` **+ `filter(CUSTOMER_KEY=186)`** | `access(CUSTOMER_KEY=186 AND ORDER_DATE>=...)` |
| Index blocks | **622** | **16** |
| Physical reads | 1,210 | 16 |
| Time | 0.08 s | 0.01 s |
| Table access (both) | 1,369 blocks | 1,369 blocks |

- The order of conditions in `WHERE` does not matter; the order of **columns in the index** does: equality column first, range column last.
- A used a **skip scan**: `order_date` has only ~400 distinct days after 2013, so Oracle probed each day for customer 186 instead of scanning millions of entries. With a timestamp column (millions of distinct values) this rescue would not exist.
- C) Without a hint the optimizer picked index B itself (same plan hash 128887160).
- E-Rows 56 vs A-Rows 3,400: the optimizer assumes an *average* customer; customer 186 is far from average (skew, no histogram).
- Clustering factor 1,406,604 for both indexes (close to the row count, not to the ~25K table blocks): the table is not stored in either index's order, so 3,400 rows cost ~1,369 table blocks.

## 3. Function or type conversion on the column (`04_function_and_conversion.sql`)

**A) Implicit conversion** on `order_number VARCHAR2` (index `ix_fsb_order`)

| | Predicate | Plan | Cost / buffers |
|---|---|---|---|
| A1 `order_number = 'SO43697-1'` | `access("ORDER_NUMBER"='SO43697-1')` | INDEX RANGE SCAN | 4 buffers |
| A2 `order_number = 43697` | `filter(TO_NUMBER("ORDER_NUMBER")=43697)` | TABLE ACCESS FULL, all partitions | cost 14,223 |

A2 at run time:
```
ORA-01722: unable to convert string value containing 'S' to a number: ORDER_NUMBER
ORA-03302: (ORA-01722 details) invalid string value: SO43697-1
```
Oracle converts the **column**, not the literal, so the index cannot be used; if all
values were numeric there would be no error, just a silent full scan.

**B) Function on `order_date`** (one day, 8,350 rows; index `ix_fsb_date`)

| | Query | Plan | Partitions | Buffers | Time |
|---|---|---|---|---|---|
| B1 | `TRUNC(order_date) = DATE '2013-06-15'` | TABLE ACCESS FULL | 1 -> 1048575 (all 38) | 45,526 | 0.95 s |
| B2 | `order_date >= DATE '2013-06-15' AND < DATE '2013-06-16'` | INDEX RANGE SCAN | 31 -> 31 | 236 | 0.01 s |
| B3 | B1 + function-based index on `TRUNC(order_date)` | INDEX RANGE SCAN | ROWID | 236 | 0.01 s |

- B1 loses both the index **and** partition pruning (`INTERNAL_FUNCTION` in the predicate).
- B2 is the fix: leave the column untouched. No extra index needed, pruning works.
- B3 works but costs an extra index (5.5 s to build, slower DML). It adds a hidden virtual
  column (`SYS_NC00010$`) without statistics, so the plan notes
  `dynamic statistics used: dynamic sampling`; gather `FOR ALL HIDDEN COLUMNS` after creating one.

## 4. Partition pruning (`05_partition_pruning.sql`)

Query: total sales in 2012 (169,850 rows). No index on `order_date`.

| | Query | Operation | Pstart -> Pstop | Partitions scanned | Buffers | Time |
|---|---|---|---|---|---|---|
| A | `EXTRACT(YEAR FROM order_date) = 2012` | PARTITION RANGE ALL | 1 -> 1048575 | 38 | 45,526 | 0.42 s |
| B | `order_date >= DATE '2012-01-01' AND < DATE '2013-01-01'` | PARTITION RANGE ITERATOR | 14 -> 25 | 12 | 2,829 | 0.02 s |
| C | B with bind variables + `TO_DATE(:d_from, ...)` | PARTITION RANGE ITERATOR | KEY -> KEY | 12 | 2,829 | 0.02 s |

- B has **no predicate at all**: partitions 14-25 hold only 2012, so every row qualifies and no row-level filter is needed.
- C (dynamic pruning): partitions are resolved at run time from the bind values. A function on the **bind value** is harmless; on the **column** it is not. Oracle adds a guard step: `filter(TO_DATE(:D_TO) > TO_DATE(:D_FROM))`.
- `user_tab_partitions.high_value_clob` (new in 23ai) maps positions to months: 14 = Jan 2012, 25 = Dec 2012. Interval partitions get system names (`SYS_P1305`, ...).
- E-Rows 983K vs A-Rows 169K: without a histogram the optimizer assumes dates are spread evenly over 2010-12 .. 2014-01; in reality most rows are in 2013 (Jan 2013 alone: 83,100 rows). Same root cause as experiment 2: skew.
- A yearly analytic query needs no index: pruning + full scan of the right partitions is the efficient plan.

## 5. Bitmap indexes and star transformation (`06_bitmap_star.sql`)

Star query: sales of Road Bikes (43 products) to customers in Germany (1,780 customers).
The filters are on the dimensions; the fact table holds only keys. 41,400 of 3,018,950 fact rows (1.4%) qualify.

Index size on the same column (`customer_key`, local, 38 partitions):

| Index | Type | Size | Build time |
|---|---|---|---|
| `BIX_FSB_CUSTOMER` | BITMAP | 9.1 MB | 0.8 s |
| `BIX_FSB_PRODUCT` | BITMAP | 8.6 MB | 0.8 s |
| `IX_FSB_CUSTOMER_BTREE` | B-tree (INVISIBLE) | 60.5 MB | 4.0 s |

Plans:

| | Plan | Fact rows read | Buffers | Disk reads | Time |
|---|---|---|---|---|---|
| A) no fact-key indexes | 2 x HASH JOIN + TABLE ACCESS FULL (38 partitions) | 3,018K | 26,092 | 25,062 | 0.79 s |
| C) `star_transformation_enabled = TRUE` | TEMP TABLE TRANSFORMATION, BITMAP KEY ITERATION, BITMAP MERGE, BITMAP AND, TABLE ACCESS BY USER ROWID | 41,400 | 82,916 | 1,202 | 0.20 s |
| D) `STAR_TRANSFORMATION` hint | same plan as C (plan hash 2747228971) | 41,400 | 82,916 | 0 (cached) | 0.14 s |

How the star transformation works (plan C):

1. `dim_customers` filtered to 1,780 German customers, kept in a cursor-duration temp table (used twice).
2. `BITMAP KEY ITERATION`: for each partition and each key, probe the bitmap index (product: 38 x 43 = 1,634 probes; customer: 38 x 1,780 = 65,860 probes).
3. `BITMAP MERGE` ORs the bitmaps of one dimension; `BITMAP AND` intersects the two dimensions.
4. `BITMAP CONVERSION TO ROWIDS` -> 41,400 rowids -> only those fact rows are read.
5. Two small hash joins back to the dimensions for `country` and `subcategory`.

Lessons:

- A bitmap index is 6.6x smaller than a B-tree on a low-cardinality fact key. On a partitioned table it must be `LOCAL`.
- More buffers but less time: thousands of small bitmap probes are cheap memory reads; the full scan's disk reads are expensive. Read Buffers, Reads and A-Time together.
- The optimizer chose the transformation by itself (cost-based) once the parameter was on; the hint changed nothing. With weak filters a hash join + full scan would win.
- `ORA-01408`: two visible indexes on the same column are not allowed. A second index of a different type is allowed if it is `INVISIBLE`, the standard way to test a replacement index.
- Bitmap indexes are for DWH only: DML locks whole bitmap pieces, so concurrent OLTP updates block each other.

## 6. DROP PARTITION with local and global indexes (`07_drop_partition_global_index.sql`)

Retention job: drop the oldest months (Jan and Feb 2011, 7,200 rows each).
Indexes: two LOCAL bitmap indexes (experiment 5) and one GLOBAL non-partitioned B-tree on `order_number`.
Lookup query: `order_number = 'SO59514-6'` (2 rows, mid-2013).

| Step | Action | Time | Global index | Local indexes | Lookup plan | Buffers |
|---|---|---|---|---|---|---|
| A | baseline | | VALID | 38 partitions, USABLE | INDEX RANGE SCAN | 4 |
| B | `DROP PARTITION` (Jan 2011) | 0.11 s | **UNUSABLE** | 37 partitions, USABLE | TABLE ACCESS FULL, 37 partitions | **25,686** |
| C | `ALTER INDEX ... REBUILD` | **6.26 s** | VALID | | | |
| D | `DROP PARTITION ... UPDATE GLOBAL INDEXES` (Feb 2011) | **0.03 s** | VALID, `ORPHANED_ENTRIES = YES` | | INDEX RANGE SCAN | 4 |
| E | `ALTER INDEX ... COALESCE CLEANUP` | 0.74 s | VALID, orphaned NO | | | |

End state: 36 partitions, 3,004,550 rows (3,018,950 - 2 x 7,200).

Lessons:

- A LOCAL index partition is dropped together with its table partition; nothing else is touched.
- A plain drop makes a GLOBAL index UNUSABLE. Queries do not fail (`skip_unusable_indexes = TRUE` by default), they silently fall back to a full scan: 4 -> 25,686 buffers. A UNIQUE global index would instead make DML fail with ORA-01502.
- `UPDATE GLOBAL INDEXES` keeps the index usable. Since 12c this is asynchronous global index maintenance: the drop only updates metadata and marks the old entries as orphaned.
- While entries are orphaned, Oracle hides them with an extra filter on the index step: `TBL$OR$IDX$PART$NUM(..., ROWID) = 1` (does the entry's partition still exist?).
- The orphans are removed later by the `PMO_DEFERRED_GIDX_MAINT_JOB` maintenance job, or at once with `COALESCE CLEANUP` / `DBMS_PART.CLEANUP_GIDX`.
- Design rule for a partitioned fact table: prefer LOCAL indexes; use a GLOBAL index only for lookups that do not contain the partition key (like `order_number` here), and always drop partitions with `UPDATE GLOBAL INDEXES`.

## 7. Partition exchange (`08_partition_exchange.sql`)

Experiment 6 dropped Jan and Feb 2011. Jan is loaded back with a partition exchange, Feb with a conventional INSERT.

| Step | Action | Time |
|---|---|---|
| 1 | `CREATE TABLE fsb_stage FOR EXCHANGE WITH TABLE fact_sales_big` (18c+): identical structure | 0.15 s |
| 2 | `INSERT /*+ APPEND */` 7,200 rows into the staging table, bitmap indexes, statistics | 0.7 s |
| 3 | `LOCK TABLE ... PARTITION FOR (DATE '2011-01-15')`: creates the empty interval partition | 0.02 s |
| 4 | `EXCHANGE PARTITION ... INCLUDING INDEXES WITH VALIDATION UPDATE GLOBAL INDEXES` | 0.26 s |
| 5 | Feb 2011: conventional `INSERT` of 7,200 rows into the fact table | 0.07 s |

Proof that no row was copied, `DATA_OBJECT_ID` (the physical segment):

| Object | Before | After | Rows after |
|---|---|---|---|
| `FACT_SALES_BIG` partition `SYS_P1448` (Jan 2011) | 74108 | **74105** | 7,200 |
| `FSB_STAGE` | 74105 | **74108** | 0 |

After the exchange: local bitmap indexes 37 partitions, all USABLE; global index VALID, no orphaned entries.
End state: 38 partitions, 3,018,950 rows (back to the original size).

Lessons:

- The exchange is a data dictionary operation: the staging segment becomes the partition and the empty partition segment becomes the staging table. Its time does not depend on the number of rows (except for `WITH VALIDATION` and `UPDATE GLOBAL INDEXES`, which do read the new rows).
- With only 7,200 rows the plain INSERT was faster (0.07 s vs 0.26 s). The exchange pays off for large months: the heavy work (load, index build, statistics) happens on the staging table, and the fact table changes in one short step.
- Users never see a half-loaded month, and a failed load leaves the fact table untouched.
- `INCLUDING INDEXES` needs staging indexes that match the LOCAL indexes; `UPDATE GLOBAL INDEXES` keeps the global index usable (experiment 6).
- `WITHOUT VALIDATION` skips the range check and is faster, but rows from the wrong month could land in the partition. Use it only when the source is trusted.
- Gathering statistics on the whole table took 11.8 s. Real DWHs use incremental statistics (`INCREMENTAL = TRUE`) so only the changed partitions are scanned.
