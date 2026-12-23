/*
===============================================================================
Lab setup: fact_sales_big (~3 million rows) with "yesterday's" statistics
===============================================================================
Every fact_sales row is copied 50 times (order_number gets a -1 .. -50 suffix).
The 19 orders without a date are left out, so order_date is NOT NULL and
interval partitioning works (one partition per month, created automatically).

Scenario for experiment 1 (stale statistics):
    1. the table is created and its statistics are gathered while it is EMPTY
    2. the nightly load inserts 3 million rows with a conventional INSERT
    3. nobody gathers statistics again -> the optimizer still thinks: 0 rows

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/01_setup_big_fact.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET TIMING ON
SET FEEDBACK ON

DROP TABLE IF EXISTS fact_sales_big PURGE;

CREATE TABLE fact_sales_big (
    order_number   VARCHAR2(60) NOT NULL,
    product_key    NUMBER,
    customer_key   NUMBER,
    order_date     DATE NOT NULL,
    shipping_date  DATE,
    due_date       DATE,
    sales_amount   NUMBER,
    quantity       NUMBER,
    price          NUMBER
)
PARTITION BY RANGE (order_date)
INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))
(
    PARTITION p_before_2011 VALUES LESS THAN (DATE '2011-01-01')
);

PROMPT === 1) "yesterday": statistics gathered on the EMPTY table
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'FACT_SALES_BIG');

PROMPT === 2) "tonight": 3 million rows, conventional INSERT, no new statistics
INSERT INTO fact_sales_big
SELECT f.order_number || '-' || g.n,
       f.product_key, f.customer_key, f.order_date, f.shipping_date, f.due_date,
       f.sales_amount, f.quantity, f.price
FROM   fact_sales f
CROSS JOIN (SELECT LEVEL AS n FROM dual CONNECT BY LEVEL <= 50) g
WHERE  f.order_date IS NOT NULL;
COMMIT;

PROMPT === 3) what the optimizer believes vs reality
COLUMN table_name FORMAT A16
SELECT table_name, num_rows, TO_CHAR(last_analyzed, 'YYYY-MM-DD HH24:MI') AS last_analyzed
FROM   user_tables WHERE table_name = 'FACT_SALES_BIG';
SELECT COUNT(*) AS real_rows FROM fact_sales_big;
SELECT COUNT(*) AS partitions FROM user_tab_partitions WHERE table_name = 'FACT_SALES_BIG';
EXIT
