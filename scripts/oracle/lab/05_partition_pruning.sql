/*
===============================================================================
Experiment 4: partition pruning (static and dynamic)
===============================================================================
Business question: total sales in 2012. fact_sales_big has one partition per
month (interval partitioning on order_date).

    A) EXTRACT(YEAR FROM order_date) = 2012
       -> function on the partition key: no pruning (PARTITION RANGE ALL)
    B) order_date >= DATE '2012-01-01' AND order_date < DATE '2013-01-01'
       -> static pruning: only the 12 partitions of 2012 (Pstart/Pstop numbers)
    C) the same range with bind variables (:d_from, :d_to)
       -> dynamic pruning: Pstart/Pstop = KEY, partitions resolved at run time.
          TO_DATE is applied to the bind value, not to the column, so pruning works.

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/05_partition_pruning.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET SERVEROUTPUT OFF
SET TIMING ON

PROMPT ===================== A) EXTRACT(YEAR FROM order_date) = 2012 =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  EXTRACT(YEAR FROM order_date) = 2012;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== B) range on the untouched column =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_date >= DATE '2012-01-01'
AND    order_date <  DATE '2013-01-01';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== C) the same range with bind variables =====================
VARIABLE d_from VARCHAR2(10)
VARIABLE d_to   VARCHAR2(10)
EXEC :d_from := '2012-01-01'; :d_to := '2013-01-01';

SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_date >= TO_DATE(:d_from, 'YYYY-MM-DD')
AND    order_date <  TO_DATE(:d_to,   'YYYY-MM-DD');

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== which partitions are 14 .. 25? =====================
COLUMN partition_name FORMAT A16
COLUMN upper_bound    FORMAT A12
SELECT partition_position, partition_name, num_rows,
       DBMS_LOB.SUBSTR(high_value_clob, 10, 11) AS upper_bound   -- 23ai: HIGH_VALUE as CLOB
FROM   user_tab_partitions
WHERE  table_name = 'FACT_SALES_BIG'
AND    partition_position BETWEEN 13 AND 26
ORDER  BY partition_position;
EXIT
