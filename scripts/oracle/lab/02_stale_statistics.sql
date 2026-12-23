/*
===============================================================================
Experiment 1: stale statistics -> wrong cardinality -> wrong plan
===============================================================================
Business question: total sales per country (all years, no date filter).
The same query runs twice:
    A) with the statistics of the empty table (optimizer expects ~0 rows)
    B) after DBMS_STATS (optimizer knows ~3 million rows)

Read in each plan:
    E-Rows  = optimizer estimate      A-Rows  = actual rows
    the join method (NESTED LOOPS / HASH JOIN) and the elapsed time

no_invalidate => FALSE: drop the old cursor at once. By default Oracle
invalidates dependent cursors gradually (rolling invalidation), so a query can
keep its old plan for a while after new statistics are gathered.

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/02_stale_statistics.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET SERVEROUTPUT OFF
SET TIMING ON
COLUMN country FORMAT A16

PROMPT ===================== A) stale statistics =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ c.country, SUM(f.sales_amount) AS total_sales
FROM   fact_sales_big f
JOIN   dim_customers c ON c.customer_key = f.customer_key
GROUP  BY c.country
ORDER  BY total_sales DESC;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

PROMPT ===================== gather statistics =====================
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'FACT_SALES_BIG', no_invalidate => FALSE);

PROMPT ===================== B) fresh statistics =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ c.country, SUM(f.sales_amount) AS total_sales
FROM   fact_sales_big f
JOIN   dim_customers c ON c.customer_key = f.customer_key
GROUP  BY c.country
ORDER  BY total_sales DESC;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));
EXIT
