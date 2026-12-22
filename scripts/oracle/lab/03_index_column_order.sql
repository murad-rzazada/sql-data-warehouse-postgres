/*
===============================================================================
Experiment 2: column order in a composite index (access vs filter)
===============================================================================
Query: one customer's sales since 2013
    WHERE customer_key = <customer> AND order_date >= DATE '2013-01-01'

    A) index (order_date, customer_key): range column first
       -> only order_date can be used to FIND entries (access);
          customer_key is checked on every entry since 2013 (filter)
    B) index (customer_key, order_date): equality column first
       -> both conditions narrow the scan (access); few entries are read
    C) no hint: which plan does the optimizer choose with index B?

The INDEX hints in A and B force the index, so both plans can be compared
(without the hint the optimizer would not use index A at all).
Indexes are global (no LOCAL keyword): only the column order differs.

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/03_index_column_order.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET SERVEROUTPUT OFF
SET TIMING ON
SET VERIFY OFF
COLUMN ck NEW_VALUE ck
COLUMN index_name FORMAT A18

PROMPT ===================== test customer =====================
SELECT customer_key AS ck, orders_since_2013
FROM (
    SELECT customer_key, COUNT(*) AS orders_since_2013
    FROM   fact_sales_big
    WHERE  order_date >= DATE '2013-01-01'
    GROUP  BY customer_key
    ORDER  BY COUNT(*) DESC, customer_key
)
FETCH FIRST 1 ROW ONLY;

DROP INDEX IF EXISTS ix_fsb_date_cust;
DROP INDEX IF EXISTS ix_fsb_cust_date;

PROMPT ===================== A) index (order_date, customer_key) =====================
CREATE INDEX ix_fsb_date_cust ON fact_sales_big (order_date, customer_key);

SELECT /*+ GATHER_PLAN_STATISTICS INDEX(f ix_fsb_date_cust) */
       COUNT(*) AS orders, SUM(f.sales_amount) AS sales
FROM   fact_sales_big f
WHERE  f.customer_key = &ck
AND    f.order_date >= DATE '2013-01-01';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

SELECT index_name, blevel, leaf_blocks, distinct_keys, clustering_factor
FROM   user_indexes WHERE index_name = 'IX_FSB_DATE_CUST';

DROP INDEX ix_fsb_date_cust;

PROMPT ===================== B) index (customer_key, order_date) =====================
CREATE INDEX ix_fsb_cust_date ON fact_sales_big (customer_key, order_date);

SELECT /*+ GATHER_PLAN_STATISTICS INDEX(f ix_fsb_cust_date) */
       COUNT(*) AS orders, SUM(f.sales_amount) AS sales
FROM   fact_sales_big f
WHERE  f.customer_key = &ck
AND    f.order_date >= DATE '2013-01-01';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

SELECT index_name, blevel, leaf_blocks, distinct_keys, clustering_factor
FROM   user_indexes WHERE index_name = 'IX_FSB_CUST_DATE';

PROMPT ===================== C) no hint: the optimizer's own choice =====================
SELECT /*+ GATHER_PLAN_STATISTICS */
       COUNT(*) AS orders, SUM(f.sales_amount) AS sales
FROM   fact_sales_big f
WHERE  f.customer_key = &ck
AND    f.order_date >= DATE '2013-01-01';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));
EXIT
