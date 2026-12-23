/*
===============================================================================
Experiment 5: bitmap indexes and star transformation
===============================================================================
Star query: German customers buying Road Bikes. The filters are on the
DIMENSIONS; the fact table has only the keys.

    A) no index on the fact keys: hash joins + full scan of all partitions
    B) local BITMAP indexes on fact_sales_big (customer_key, product_key),
       size compared with a local B-tree on the same column
    C) star_transformation_enabled = TRUE: does the optimizer choose it?
    D) the STAR_TRANSFORMATION hint: the plan shape of a star transformation
       (keys from the dimensions -> BITMAP KEY ITERATION -> BITMAP AND ->
        only the matching fact rows are read)

A bitmap index on a partitioned table must be LOCAL (one per partition).
The bitmap indexes are kept for experiment 6.

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/06_bitmap_star.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET SERVEROUTPUT OFF
SET TIMING ON
COLUMN country     FORMAT A10
COLUMN category    FORMAT A10
COLUMN subcategory FORMAT A12
COLUMN index_name  FORMAT A22
COLUMN index_type  FORMAT A10

-- index from experiment 2 is dropped: only this experiment's indexes remain
DROP INDEX IF EXISTS ix_fsb_cust_date;
DROP INDEX IF EXISTS bix_fsb_customer;
DROP INDEX IF EXISTS bix_fsb_product;
DROP INDEX IF EXISTS ix_fsb_customer_btree;
ALTER SESSION SET star_transformation_enabled = FALSE;

PROMPT ===================== how selective are the dimension filters? =====================
SELECT (SELECT COUNT(*) FROM dim_customers WHERE country = 'Germany')        AS german_customers,
       (SELECT COUNT(*) FROM dim_products  WHERE subcategory = 'Road Bikes') AS road_bike_products
FROM dual;

PROMPT ===================== A) no indexes on the fact keys =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ c.country, p.subcategory,
       COUNT(*) AS lines, SUM(f.sales_amount) AS sales
FROM   fact_sales_big f
JOIN   dim_customers c ON c.customer_key = f.customer_key
JOIN   dim_products  p ON p.product_key  = f.product_key
WHERE  c.country = 'Germany'
AND    p.subcategory = 'Road Bikes'
GROUP  BY c.country, p.subcategory;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

PROMPT ===================== B) bitmap vs B-tree index size =====================
CREATE BITMAP INDEX bix_fsb_customer ON fact_sales_big (customer_key) LOCAL;
CREATE BITMAP INDEX bix_fsb_product  ON fact_sales_big (product_key)  LOCAL;
CREATE INDEX ix_fsb_customer_btree   ON fact_sales_big (customer_key) LOCAL INVISIBLE;

SELECT i.index_name, i.index_type, ROUND(SUM(s.bytes) / 1024 / 1024, 1) AS size_mb
FROM   user_indexes i
JOIN   user_segments s ON s.segment_name = i.index_name
WHERE  i.table_name = 'FACT_SALES_BIG'
GROUP  BY i.index_name, i.index_type
ORDER  BY i.index_name;

DROP INDEX ix_fsb_customer_btree;

PROMPT ===================== C) star_transformation_enabled = TRUE, no hint =====================
ALTER SESSION SET star_transformation_enabled = TRUE;

SELECT /*+ GATHER_PLAN_STATISTICS */ c.country, p.subcategory,
       COUNT(*) AS lines, SUM(f.sales_amount) AS sales
FROM   fact_sales_big f
JOIN   dim_customers c ON c.customer_key = f.customer_key
JOIN   dim_products  p ON p.product_key  = f.product_key
WHERE  c.country = 'Germany'
AND    p.subcategory = 'Road Bikes'
GROUP  BY c.country, p.subcategory;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

PROMPT ===================== D) forced: STAR_TRANSFORMATION hint =====================
SELECT /*+ GATHER_PLAN_STATISTICS STAR_TRANSFORMATION FACT(f) */ c.country, p.subcategory,
       COUNT(*) AS lines, SUM(f.sales_amount) AS sales
FROM   fact_sales_big f
JOIN   dim_customers c ON c.customer_key = f.customer_key
JOIN   dim_products  p ON p.product_key  = f.product_key
WHERE  c.country = 'Germany'
AND    p.subcategory = 'Road Bikes'
GROUP  BY c.country, p.subcategory;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));
EXIT
