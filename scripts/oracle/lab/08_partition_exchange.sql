/*
===============================================================================
Experiment 7: partition exchange (monthly load into a partitioned fact)
===============================================================================
Experiment 6 dropped Jan and Feb 2011. Here we load them back in two ways:

    Jan 2011: PARTITION EXCHANGE
        1. a staging table with exactly the same structure
           (CREATE TABLE ... FOR EXCHANGE WITH TABLE, 18c+)
        2. load it with a direct-path INSERT, build its indexes, gather stats
           (the fact table is not touched yet, users see nothing)
        3. ALTER TABLE ... EXCHANGE PARTITION: the staging segment and the
           empty partition segment swap owners in the data dictionary.
           No row is copied: see DATA_OBJECT_ID before and after.
    Feb 2011: conventional INSERT into the fact table (for comparison)

At the end fact_sales_big has its original 3,018,950 rows again.

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/08_partition_exchange.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET TIMING ON
COLUMN object_name    FORMAT A22
COLUMN subobject_name FORMAT A12
COLUMN index_name     FORMAT A20
COLUMN status         FORMAT A9
COLUMN orphaned       FORMAT A8

DROP TABLE IF EXISTS fsb_stage PURGE;

PROMPT ===================== 1) staging table with the same structure =====================
CREATE TABLE fsb_stage FOR EXCHANGE WITH TABLE fact_sales_big;

PROMPT ===================== 2) load the staging table (direct path) =====================
INSERT /*+ APPEND */ INTO fsb_stage
SELECT f.order_number || '-' || g.n,
       f.product_key, f.customer_key, f.order_date, f.shipping_date, f.due_date,
       f.sales_amount, f.quantity, f.price
FROM   fact_sales f
CROSS JOIN (SELECT LEVEL AS n FROM dual CONNECT BY LEVEL <= 50) g
WHERE  f.order_date >= DATE '2011-01-01'
AND    f.order_date <  DATE '2011-02-01';
COMMIT;

PROMPT --- indexes matching the LOCAL indexes of the fact table
CREATE BITMAP INDEX fsb_stage_bix_customer ON fsb_stage (customer_key);
CREATE BITMAP INDEX fsb_stage_bix_product  ON fsb_stage (product_key);
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'FSB_STAGE');

SELECT COUNT(*) AS stage_rows FROM fsb_stage;

PROMPT ===================== 3) the target partition (empty, created on demand) =====================
PROMPT --- LOCK TABLE ... PARTITION FOR creates the interval partition without inserting rows
LOCK TABLE fact_sales_big PARTITION FOR (DATE '2011-01-15') IN SHARE MODE;
COMMIT;

SELECT COUNT(*) AS partition_rows FROM fact_sales_big PARTITION FOR (DATE '2011-01-15');

PROMPT --- DATA_OBJECT_ID = the physical segment. Remember these two numbers:
SELECT o.object_name, o.subobject_name, o.data_object_id
FROM   user_objects o
WHERE  (o.object_name = 'FSB_STAGE' AND o.object_type = 'TABLE')
OR     (o.object_name = 'FACT_SALES_BIG' AND o.object_type = 'TABLE PARTITION'
        AND o.subobject_name = (SELECT p.partition_name
                                FROM   user_tab_partitions p
                                WHERE  p.table_name = 'FACT_SALES_BIG'
                                AND    p.partition_position = 2))
ORDER  BY o.object_name;

PROMPT ===================== 4) EXCHANGE PARTITION =====================
ALTER TABLE fact_sales_big
    EXCHANGE PARTITION FOR (DATE '2011-01-15') WITH TABLE fsb_stage
    INCLUDING INDEXES
    WITH VALIDATION
    UPDATE GLOBAL INDEXES;

PROMPT --- the same two objects after the exchange: the numbers have swapped
SELECT o.object_name, o.subobject_name, o.data_object_id
FROM   user_objects o
WHERE  (o.object_name = 'FSB_STAGE' AND o.object_type = 'TABLE')
OR     (o.object_name = 'FACT_SALES_BIG' AND o.object_type = 'TABLE PARTITION'
        AND o.subobject_name = (SELECT p.partition_name
                                FROM   user_tab_partitions p
                                WHERE  p.table_name = 'FACT_SALES_BIG'
                                AND    p.partition_position = 2))
ORDER  BY o.object_name;

SELECT (SELECT COUNT(*) FROM fsb_stage) AS stage_rows,
       (SELECT COUNT(*) FROM fact_sales_big PARTITION FOR (DATE '2011-01-15')) AS partition_rows
FROM   dual;

SELECT index_name, COUNT(*) AS partitions, MIN(status) AS status
FROM   user_ind_partitions
WHERE  index_name IN ('BIX_FSB_CUSTOMER', 'BIX_FSB_PRODUCT')
GROUP  BY index_name
ORDER  BY index_name;

SELECT index_name, status, orphaned_entries AS orphaned
FROM   user_indexes
WHERE  index_name = 'IX_FSB_ORDER_NO';

PROMPT ===================== 5) for comparison: conventional INSERT (Feb 2011) =====================
INSERT INTO fact_sales_big
SELECT f.order_number || '-' || g.n,
       f.product_key, f.customer_key, f.order_date, f.shipping_date, f.due_date,
       f.sales_amount, f.quantity, f.price
FROM   fact_sales f
CROSS JOIN (SELECT LEVEL AS n FROM dual CONNECT BY LEVEL <= 50) g
WHERE  f.order_date >= DATE '2011-02-01'
AND    f.order_date <  DATE '2011-03-01';
COMMIT;

PROMPT ===================== 6) end state =====================
DROP TABLE fsb_stage PURGE;
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'FACT_SALES_BIG', no_invalidate => FALSE);

SELECT COUNT(*) AS partitions, SUM(num_rows) AS rows_by_stats
FROM   user_tab_partitions
WHERE  table_name = 'FACT_SALES_BIG';

SELECT COUNT(*) AS real_rows FROM fact_sales_big;
EXIT
