/*
===============================================================================
Reconciliation: PostgreSQL DWH vs reference SQL Server output
===============================================================================
Purpose:
    Compares the gold layer of this PostgreSQL warehouse with the gold output
    of the original SQL Server project (Data with Baraa, gold CSV files).
    Expected: ours = baraa on every row.

Last result (2026-12-09): all 10 metrics match.
===============================================================================
*/

-- Reconciliation: PostgreSQL DWH vs the original SQL Server gold output
SELECT 'customers'          AS metric, (SELECT COUNT(*) FROM gold.dim_customers)::TEXT AS ours, '18484' AS baraa
UNION ALL SELECT 'products',          (SELECT COUNT(*) FROM gold.dim_products)::TEXT,  '295'
UNION ALL SELECT 'sales rows',        (SELECT COUNT(*) FROM gold.fact_sales)::TEXT,    '60398'
UNION ALL SELECT 'distinct orders',   (SELECT COUNT(DISTINCT order_number) FROM gold.fact_sales)::TEXT, '27659'
UNION ALL SELECT 'total sales',       (SELECT SUM(sales_amount) FROM gold.fact_sales)::TEXT, '29356250'
UNION ALL SELECT 'total quantity',    (SELECT SUM(quantity) FROM gold.fact_sales)::TEXT,     '60423'
UNION ALL SELECT 'first order date',  (SELECT MIN(order_date) FROM gold.fact_sales)::TEXT,   '2010-12-29'
UNION ALL SELECT 'last order date',   (SELECT MAX(order_date) FROM gold.fact_sales)::TEXT,   '2014-01-28'
UNION ALL SELECT 'empty order dates', (SELECT COUNT(*) FROM gold.fact_sales WHERE order_date IS NULL)::TEXT, '19'
UNION ALL SELECT 'missing keys',      (SELECT COUNT(*) FROM gold.fact_sales WHERE customer_key IS NULL OR product_key IS NULL)::TEXT, '0';
