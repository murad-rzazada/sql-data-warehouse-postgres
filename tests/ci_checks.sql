/*
===============================================================================
CI Checks: automated pass/fail tests for the whole warehouse
===============================================================================
Purpose:
    The other scripts in tests/ are for reading by eye. This one decides by
    itself: every check counts its violations, and if any count is not 0 the
    script stops with an error, so the CI job (and any psql run with
    ON_ERROR_STOP=1) fails.

Usage:
    Run after the full pipeline:
    docker exec -i dwh-postgres psql -U dwh -d datawarehouse -v ON_ERROR_STOP=1 < tests/ci_checks.sql
    Expected: the table shows violations = 0 on every row and
    "NOTICE: All N CI checks passed".
===============================================================================
*/

DROP TABLE IF EXISTS ci_checks;

CREATE TEMP TABLE ci_checks AS

-- ============ Reconciliation with the original project (Baraa, SQL Server) ============
WITH ours AS (
    SELECT
        (SELECT COUNT(*) FROM gold.dim_customers)                           AS customers,
        (SELECT COUNT(*) FROM gold.dim_products)                            AS products,
        (SELECT COUNT(*) FROM gold.fact_sales)                              AS sales_rows,
        (SELECT COUNT(DISTINCT order_number) FROM gold.fact_sales)          AS orders,
        (SELECT SUM(sales_amount) FROM gold.fact_sales)                     AS total_sales,
        (SELECT SUM(quantity) FROM gold.fact_sales)                         AS total_qty,
        (SELECT MIN(order_date) FROM gold.fact_sales)                       AS first_date,
        (SELECT MAX(order_date) FROM gold.fact_sales)                       AS last_date,
        (SELECT COUNT(*) FROM gold.fact_sales WHERE order_date IS NULL)     AS empty_dates
)
SELECT 'recon: customers = 18484'           AS check_name, (customers   <> 18484)::INT             AS violations FROM ours
UNION ALL SELECT 'recon: products = 295',                  (products    <> 295)::INT                              FROM ours
UNION ALL SELECT 'recon: sales rows = 60398',              (sales_rows  <> 60398)::INT                            FROM ours
UNION ALL SELECT 'recon: distinct orders = 27659',         (orders      <> 27659)::INT                            FROM ours
UNION ALL SELECT 'recon: total sales = 29356250',          (total_sales IS DISTINCT FROM 29356250)::INT           FROM ours
UNION ALL SELECT 'recon: total quantity = 60423',          (total_qty   IS DISTINCT FROM 60423)::INT              FROM ours
UNION ALL SELECT 'recon: first order date = 2010-12-29',   (first_date  IS DISTINCT FROM DATE '2010-12-29')::INT  FROM ours
UNION ALL SELECT 'recon: last order date = 2014-01-28',    (last_date   IS DISTINCT FROM DATE '2014-01-28')::INT  FROM ours
UNION ALL SELECT 'recon: empty order dates = 19',          (empty_dates <> 19)::INT                               FROM ours

-- ============ Silver ============
UNION ALL
SELECT 'silver: customer id unique and not NULL',
       (SELECT COUNT(*) FROM (SELECT cst_id FROM silver.crm_cust_info
                              GROUP BY cst_id HAVING COUNT(*) > 1 OR cst_id IS NULL) x)
UNION ALL
SELECT 'silver: sales = quantity * price, all positive',
       (SELECT COUNT(*) FROM silver.crm_sales_details
        WHERE sls_sales IS DISTINCT FROM sls_quantity * sls_price
           OR sls_sales <= 0 OR sls_quantity <= 0 OR sls_price <= 0)
UNION ALL
SELECT 'silver: order date not after ship/due date',
       (SELECT COUNT(*) FROM silver.crm_sales_details
        WHERE sls_order_dt > sls_ship_dt OR sls_order_dt > sls_due_dt)
UNION ALL
SELECT 'silver: no birthdates in the future',
       (SELECT COUNT(*) FROM silver.erp_cust_az12 WHERE bdate > CURRENT_DATE)
UNION ALL
SELECT 'silver: bronze = silver + rejected (DQ journal)',
       (SELECT COUNT(*) FROM (
            SELECT t.src, t.b - t.s - COALESCE(r.n, 0) AS diff
            FROM (
                SELECT 'bronze.crm_cust_info' AS src, (SELECT COUNT(*) FROM bronze.crm_cust_info) AS b, (SELECT COUNT(*) FROM silver.crm_cust_info) AS s
                UNION ALL SELECT 'bronze.crm_prd_info',      (SELECT COUNT(*) FROM bronze.crm_prd_info),      (SELECT COUNT(*) FROM silver.crm_prd_info)
                UNION ALL SELECT 'bronze.crm_sales_details', (SELECT COUNT(*) FROM bronze.crm_sales_details), (SELECT COUNT(*) FROM silver.crm_sales_details)
                UNION ALL SELECT 'bronze.erp_cust_az12',     (SELECT COUNT(*) FROM bronze.erp_cust_az12),     (SELECT COUNT(*) FROM silver.erp_cust_az12)
                UNION ALL SELECT 'bronze.erp_loc_a101',      (SELECT COUNT(*) FROM bronze.erp_loc_a101),      (SELECT COUNT(*) FROM silver.erp_loc_a101)
                UNION ALL SELECT 'bronze.erp_px_cat_g1v2',   (SELECT COUNT(*) FROM bronze.erp_px_cat_g1v2),   (SELECT COUNT(*) FROM silver.erp_px_cat_g1v2)
            ) t
            LEFT JOIN (SELECT source_table, COUNT(*) AS n
                       FROM silver.dq_issues
                       WHERE action = 'REJECTED'
                         AND load_ts = (SELECT MAX(load_ts) FROM silver.dq_issues)
                       GROUP BY source_table) r ON r.source_table = t.src
        ) d WHERE diff <> 0)

-- ============ Gold: dim_customers (hybrid SCD) ============
UNION ALL
SELECT 'gold: one current real version per silver customer',
       ABS((SELECT COUNT(*) FROM silver.crm_cust_info)
         - (SELECT COUNT(*) FROM gold.dim_customers WHERE is_current AND NOT is_inferred))
UNION ALL
SELECT 'gold: exactly one current version per customer',
       (SELECT COUNT(*) FROM (SELECT customer_id FROM gold.dim_customers GROUP BY customer_id
                              HAVING COUNT(*) FILTER (WHERE is_current) <> 1) x)
UNION ALL
SELECT 'gold: customer versions do not overlap',
       (SELECT COUNT(*) FROM (
            SELECT valid_to,
                   LEAD(valid_from) OVER (PARTITION BY customer_id ORDER BY valid_from) AS next_from
            FROM gold.dim_customers) v
        WHERE next_from <= valid_to)
UNION ALL
SELECT 'gold: current version is open-ended',
       (SELECT COUNT(*) FROM gold.dim_customers WHERE is_current AND valid_to <> DATE '9999-12-31')
UNION ALL
SELECT 'gold: gender values standardized',
       (SELECT COUNT(*) FROM gold.dim_customers WHERE gender IS NULL OR gender NOT IN ('Female', 'Male', 'n/a'))

-- ============ Gold: dim_products ============
UNION ALL
SELECT 'gold: products = current products in silver',
       ABS((SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_end_dt IS NULL)
         - (SELECT COUNT(*) FROM gold.dim_products))
UNION ALL
SELECT 'gold: category values standardized',
       (SELECT COUNT(*) FROM gold.dim_products
        WHERE category IS NULL OR category NOT IN ('Accessories', 'Bikes', 'Clothing', 'Components', 'n/a'))

-- ============ Gold: fact_sales ============
UNION ALL
SELECT 'gold: fact rows = silver rows',
       ABS((SELECT COUNT(*) FROM silver.crm_sales_details) - (SELECT COUNT(*) FROM gold.fact_sales))
UNION ALL
SELECT 'gold: no missing keys in fact',
       (SELECT COUNT(*) FROM gold.fact_sales WHERE customer_key IS NULL OR product_key IS NULL)
UNION ALL
SELECT 'gold: fact points to the customer version valid on the order date',
       (SELECT COUNT(*) FROM gold.fact_sales f
        JOIN gold.dim_customers c ON f.customer_key = c.customer_key
        WHERE COALESCE(f.order_date, CURRENT_DATE) NOT BETWEEN c.valid_from AND c.valid_to)
UNION ALL
SELECT 'gold: totals equal silver (sales and quantity)',
       ((SELECT SUM(sls_sales) FROM silver.crm_sales_details)
            IS DISTINCT FROM (SELECT SUM(sales_amount) FROM gold.fact_sales))::INT
     + ((SELECT SUM(sls_quantity) FROM silver.crm_sales_details)
            IS DISTINCT FROM (SELECT SUM(quantity) FROM gold.fact_sales))::INT
UNION ALL
SELECT 'gold: no negative sales amounts',
       (SELECT COUNT(*) FROM gold.fact_sales WHERE sales_amount < 0);

-- Show every check in the log
SELECT check_name, violations FROM ci_checks;

-- Fail the run if any check has violations
DO $$
DECLARE
    failed TEXT;
    total  INT;
BEGIN
    -- a NULL result counts as a failure (IS DISTINCT FROM 0), shown as "(NULL)"
    SELECT string_agg(check_name || ' (' || COALESCE(violations::TEXT, 'NULL') || ')', '; '),
           (SELECT COUNT(*) FROM ci_checks)
    INTO failed, total
    FROM ci_checks
    WHERE violations IS DISTINCT FROM 0;

    IF failed IS NOT NULL THEN
        RAISE EXCEPTION 'CI checks failed: %', failed;
    END IF;

    RAISE NOTICE 'All % CI checks passed', total;
END $$;
