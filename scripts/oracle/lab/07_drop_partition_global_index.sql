/*
===============================================================================
Experiment 6: DROP PARTITION, global vs local indexes
===============================================================================
Retention job: drop the oldest month. What happens to the indexes?

    LOCAL bitmap indexes (experiment 5): one index partition per table
        partition; it is dropped together with the table partition.
    GLOBAL B-tree on order_number: one index over all partitions.

    A) baseline: index status, a lookup by order_number uses the global index
    B) plain DROP PARTITION (Jan 2011): global index becomes UNUSABLE,
       the same lookup falls back to a full scan
    C) ALTER INDEX ... REBUILD: index usable again (costs time)
    D) DROP PARTITION ... UPDATE GLOBAL INDEXES (Feb 2011): index stays
       usable; since 12c the drop is metadata-only and the old entries
       are marked as orphaned and cleaned later
    E) COALESCE CLEANUP removes the orphaned entries

Note: this deletes Jan and Feb 2011 from fact_sales_big (lab table only).
01_setup_big_fact.sql rebuilds it.

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/07_drop_partition_global_index.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET SERVEROUTPUT OFF
SET TIMING ON
SET VERIFY OFF
COLUMN index_name       FORMAT A20
COLUMN index_type       FORMAT A10
COLUMN partitioned      FORMAT A4
COLUMN status           FORMAT A9
COLUMN orphaned_entries FORMAT A8
COLUMN ord              NEW_VALUE ord

-- the global index used in this experiment
DROP INDEX IF EXISTS ix_fsb_order_no;
CREATE INDEX ix_fsb_order_no ON fact_sales_big (order_number);

-- an order from mid-2013 to look up (not in the partitions we drop)
SELECT order_number AS ord
FROM   fact_sales_big
WHERE  order_date >= DATE '2013-06-01'
FETCH  FIRST 1 ROW ONLY;

PROMPT ===================== rows in the two partitions we will drop =====================
SELECT 'Jan 2011' AS month, COUNT(*) AS row_count FROM fact_sales_big PARTITION FOR (DATE '2011-01-15')
UNION ALL
SELECT 'Feb 2011', COUNT(*) FROM fact_sales_big PARTITION FOR (DATE '2011-02-15');

PROMPT ===================== A) baseline =====================
SELECT index_name, index_type, partitioned, status, orphaned_entries
FROM   user_indexes
WHERE  table_name = 'FACT_SALES_BIG'
ORDER  BY index_name;

SELECT index_name, COUNT(*) AS partitions, MIN(status) AS status
FROM   user_ind_partitions
WHERE  index_name IN ('BIX_FSB_CUSTOMER', 'BIX_FSB_PRODUCT')
GROUP  BY index_name
ORDER  BY index_name;

SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_number = '&ord';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== B) plain DROP PARTITION (Jan 2011) =====================
ALTER TABLE fact_sales_big DROP PARTITION FOR (DATE '2011-01-15');

SELECT index_name, index_type, partitioned, status, orphaned_entries
FROM   user_indexes
WHERE  table_name = 'FACT_SALES_BIG'
ORDER  BY index_name;

SELECT index_name, COUNT(*) AS partitions, MIN(status) AS status
FROM   user_ind_partitions
WHERE  index_name IN ('BIX_FSB_CUSTOMER', 'BIX_FSB_PRODUCT')
GROUP  BY index_name
ORDER  BY index_name;

PROMPT --- the same lookup with the global index UNUSABLE:
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_number = '&ord';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== C) REBUILD the global index =====================
ALTER INDEX ix_fsb_order_no REBUILD;

SELECT index_name, status, orphaned_entries
FROM   user_indexes
WHERE  index_name = 'IX_FSB_ORDER_NO';

PROMPT ===================== D) DROP PARTITION ... UPDATE GLOBAL INDEXES (Feb 2011) =====================
ALTER TABLE fact_sales_big DROP PARTITION FOR (DATE '2011-02-15') UPDATE GLOBAL INDEXES;

SELECT index_name, index_type, partitioned, status, orphaned_entries
FROM   user_indexes
WHERE  table_name = 'FACT_SALES_BIG'
ORDER  BY index_name;

PROMPT --- the same lookup, global index still usable:
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_number = '&ord';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== E) clean up the orphaned index entries =====================
ALTER INDEX ix_fsb_order_no COALESCE CLEANUP;

SELECT index_name, status, orphaned_entries
FROM   user_indexes
WHERE  index_name = 'IX_FSB_ORDER_NO';

SELECT COUNT(*) AS partitions_left, SUM(num_rows) AS rows_by_stats
FROM   user_tab_partitions
WHERE  table_name = 'FACT_SALES_BIG';

SELECT COUNT(*) AS real_rows FROM fact_sales_big;
EXIT
