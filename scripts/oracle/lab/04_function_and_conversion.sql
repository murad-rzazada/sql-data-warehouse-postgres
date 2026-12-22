/*
===============================================================================
Experiment 3: a function or a type conversion on the column disables the index
===============================================================================
An index stores the column's own values. If the query changes the column
(TO_NUMBER, TRUNC, ...), the index no longer matches and is not used.

A) implicit conversion on VARCHAR2 order_number
   A1  order_number = 'SO43697-1'   -> index range scan
   A2  order_number = 43697         -> Oracle applies TO_NUMBER to the COLUMN:
                                       no index, full scan, and ORA-01722 at run time
B) function on DATE order_date (one day)
   B1  TRUNC(order_date) = DATE '2013-06-15'   -> no index, no partition pruning
   B2  order_date >= DATE '2013-06-15'
       AND order_date < DATE '2013-06-16'      -> index and/or pruning
   B3  B1 again with a function-based index on TRUNC(order_date)

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/lab/04_function_and_conversion.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 200
SET PAGESIZE 200
SET SERVEROUTPUT OFF
SET TIMING ON

DROP INDEX IF EXISTS ix_fsb_order;
DROP INDEX IF EXISTS ix_fsb_date;
DROP INDEX IF EXISTS ix_fsb_trunc_date;

CREATE INDEX ix_fsb_order ON fact_sales_big (order_number);
CREATE INDEX ix_fsb_date  ON fact_sales_big (order_date);

PROMPT ===================== A1) VARCHAR2 column compared with a string =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_number = 'SO43697-1';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

PROMPT ===================== A2) the same column compared with a NUMBER (plan only) =====================
EXPLAIN PLAN FOR
SELECT COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_number = 43697;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +PREDICATE +COST'));

PROMPT ===================== A2) ... and what happens when it runs =====================
SET SERVEROUTPUT ON
DECLARE
    v_lines NUMBER;
BEGIN
    SELECT COUNT(*) INTO v_lines FROM fact_sales_big WHERE order_number = 43697;
    DBMS_OUTPUT.PUT_LINE('Rows: ' || v_lines);
EXCEPTION
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('Failed: ' || SQLERRM);
END;
/
SET SERVEROUTPUT OFF

PROMPT ===================== B1) TRUNC(order_date) = one day =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  TRUNC(order_date) = DATE '2013-06-15';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== B2) the column untouched: a range of one day =====================
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  order_date >= DATE '2013-06-15'
AND    order_date <  DATE '2013-06-16';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== B3) B1 with a function-based index =====================
CREATE INDEX ix_fsb_trunc_date ON fact_sales_big (TRUNC(order_date));

SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) AS lines, SUM(sales_amount) AS sales
FROM   fact_sales_big
WHERE  TRUNC(order_date) = DATE '2013-06-15';

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION'));

PROMPT ===================== clean-up: drop this experiment's indexes =====================
DROP INDEX ix_fsb_order;
DROP INDEX ix_fsb_date;
DROP INDEX ix_fsb_trunc_date;
EXIT
