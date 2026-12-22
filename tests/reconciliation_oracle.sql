/*
===============================================================================
Reconciliation: Oracle gold copy vs reference values
===============================================================================
Purpose:
    The same 10 metrics as tests/reconciliation_baraa.sql, calculated on the
    Oracle copy (schema DWH), plus 2 partition checks: p_unknown (MAXVALUE)
    holds only the 19 orders without a date. Expected: status = OK on every row, and the
    script ends with "Oracle reconciliation: all 12 checks match".
    Any mismatch stops the script with an error (exit code <> 0).

Usage (password is read inside the container, not typed):
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < tests/reconciliation_oracle.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
SET SERVEROUTPUT ON
SET LINESIZE 120
SET PAGESIZE 50
SET FEEDBACK OFF
COLUMN metric   FORMAT A18
COLUMN ours     FORMAT A12
COLUMN expected FORMAT A12
COLUMN status   FORMAT A8

CREATE OR REPLACE VIEW v_reconciliation AS
SELECT metric, ours, expected,
       CASE WHEN ours = expected THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (
    SELECT 1 AS n, 'customers' AS metric, TO_CHAR(COUNT(*)) AS ours, '18484' AS expected FROM dim_customers
    UNION ALL SELECT 2,  'products',          TO_CHAR(COUNT(*)), '295'        FROM dim_products
    UNION ALL SELECT 3,  'sales rows',        TO_CHAR(COUNT(*)), '60398'      FROM fact_sales
    UNION ALL SELECT 4,  'distinct orders',   TO_CHAR(COUNT(DISTINCT order_number)), '27659' FROM fact_sales
    UNION ALL SELECT 5,  'total sales',       TO_CHAR(SUM(sales_amount)), '29356250' FROM fact_sales
    UNION ALL SELECT 6,  'total quantity',    TO_CHAR(SUM(quantity)), '60423' FROM fact_sales
    UNION ALL SELECT 7,  'first order date',  TO_CHAR(MIN(order_date), 'YYYY-MM-DD'), '2010-12-29' FROM fact_sales
    UNION ALL SELECT 8,  'last order date',   TO_CHAR(MAX(order_date), 'YYYY-MM-DD'), '2014-01-28' FROM fact_sales
    UNION ALL SELECT 9,  'empty order dates', TO_CHAR(COUNT(*)), '19' FROM fact_sales WHERE order_date IS NULL
    UNION ALL SELECT 10, 'missing keys',      TO_CHAR(COUNT(*)), '0'  FROM fact_sales WHERE customer_key IS NULL OR product_key IS NULL
    -- Partition monitoring: p_unknown (MAXVALUE) must hold only the orders without a date
    UNION ALL SELECT 11, 'p_unknown rows',    TO_CHAR(COUNT(*)), '19' FROM fact_sales PARTITION (p_unknown)
    UNION ALL SELECT 12, 'p_unknown dated',   TO_CHAR(COUNT(*)), '0'  FROM fact_sales PARTITION (p_unknown) WHERE order_date IS NOT NULL
)
ORDER BY n;

SELECT metric, ours, expected, status FROM v_reconciliation;

DECLARE
    v_bad NUMBER;
BEGIN
    SELECT COUNT(*) INTO v_bad FROM v_reconciliation WHERE status <> 'OK';
    IF v_bad > 0 THEN
        RAISE_APPLICATION_ERROR(-20001, 'Oracle reconciliation failed: ' || v_bad || ' metric(s) differ');
    END IF;
    DBMS_OUTPUT.PUT_LINE('Oracle reconciliation: all 12 checks match');
END;
/

DROP VIEW v_reconciliation;
EXIT
