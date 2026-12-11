/*
===============================================================================
Quality Checks: Gold Layer
===============================================================================
Purpose:
    Validates the star schema after loading: grain, completeness,
    standardized values, SCD2 versions and referential integrity
    between facts and dimensions.
    Surrogate key uniqueness is guaranteed by PRIMARY KEY / UNIQUE constraints.

Usage:
    Run after loading the gold layer.
    Expectation: every query returns NO rows
    (except SELECT DISTINCT and statistics queries, marked below).
===============================================================================
*/

-- ============ Grain: fact_sales ============
-- One row = one product in one order (order line). Expectation: no rows.
SELECT sls_ord_num, sls_prd_key, COUNT(*)
FROM silver.crm_sales_details
GROUP BY sls_ord_num, sls_prd_key
HAVING COUNT(*) > 1;

-- ============ gold.dim_customers (hybrid SCD, inferred members) ============

-- Completeness: one CURRENT real (not inferred) version per silver customer
-- (expected: first two equal)
SELECT (SELECT COUNT(*) FROM silver.crm_cust_info)                                   AS silver_customers,
       (SELECT COUNT(*) FROM gold.dim_customers WHERE is_current AND NOT is_inferred) AS current_versions,
       (SELECT COUNT(*) FROM gold.dim_customers WHERE is_inferred)                    AS inferred_members,
       (SELECT COUNT(*) FROM gold.dim_customers)                                      AS all_versions;

-- Monitoring: inferred members still waiting for their CRM record (informational).
-- Old ones point to a source problem (wrong customer ID in sales, missing CRM record).
SELECT customer_key, customer_id,
       dwh_create_date::DATE                    AS created_on,
       CURRENT_DATE - dwh_create_date::DATE     AS days_waiting
FROM gold.dim_customers
WHERE is_inferred
ORDER BY days_waiting DESC;

-- Exactly one current version per customer (expected: no rows)
SELECT customer_id, COUNT(*) AS current_versions
FROM gold.dim_customers
GROUP BY customer_id
HAVING COUNT(*) FILTER (WHERE is_current) <> 1;

-- Versions of a customer must not overlap (expected: no rows)
SELECT customer_id, valid_from, valid_to, next_valid_from
FROM (
    SELECT customer_id, valid_from, valid_to,
           LEAD(valid_from) OVER (PARTITION BY customer_id ORDER BY valid_from) AS next_valid_from
    FROM gold.dim_customers
) v
WHERE next_valid_from <= valid_to;

-- Current version is always open-ended (expected: no rows)
SELECT customer_key, customer_id, valid_to
FROM gold.dim_customers
WHERE is_current AND valid_to <> DATE '9999-12-31';

-- Gender values (expected: Female, Male, n/a)
SELECT DISTINCT gender FROM gold.dim_customers;

-- Integration statistics (informational): for how many customers do CRM and ERP gender differ?
SELECT COUNT(*) AS conflicts
FROM silver.crm_cust_info ci
JOIN silver.erp_cust_az12 ca ON ci.cst_key = ca.cid
WHERE ci.cst_gndr != 'n/a' AND ca.gen != 'n/a' AND ci.cst_gndr != ca.gen;

-- ============ gold.dim_products ============

-- Completeness: must equal the number of current products in silver
SELECT (SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_end_dt IS NULL) AS silver_current,
       (SELECT COUNT(*) FROM gold.dim_products)                             AS gold_rows;

-- Categories (expected: Accessories, Bikes, Clothing, Components, n/a)
SELECT DISTINCT category FROM gold.dim_products ORDER BY category;

-- Products without a category (informational: expected 7, all pedals)
SELECT product_number, product_name FROM gold.dim_products WHERE category = 'n/a';

-- ============ gold.fact_sales ============

-- Completeness: same number of rows as silver (expected: 60398 = 60398)
SELECT (SELECT COUNT(*) FROM silver.crm_sales_details) AS silver_rows,
       (SELECT COUNT(*) FROM gold.fact_sales)          AS gold_rows;

-- Failed key lookups (expected: 0, 0)
SELECT COUNT(*) FILTER (WHERE product_key  IS NULL) AS missing_product,
       COUNT(*) FILTER (WHERE customer_key IS NULL) AS missing_customer
FROM gold.fact_sales;

-- SCD2 lookup: every sale points to the customer version valid on its order date
-- (orders without a date -> current version). Expected: no rows.
SELECT f.order_number, f.order_date, c.valid_from, c.valid_to
FROM gold.fact_sales f
JOIN gold.dim_customers c ON f.customer_key = c.customer_key
WHERE COALESCE(f.order_date, CURRENT_DATE) NOT BETWEEN c.valid_from AND c.valid_to;

-- Model connectivity: every fact row joins its dimensions (expected: no rows)
SELECT f.*
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c ON f.customer_key = c.customer_key
LEFT JOIN gold.dim_products  p ON f.product_key  = p.product_key
WHERE c.customer_key IS NULL OR p.product_key IS NULL;

-- Reconciliation: totals must equal silver
SELECT (SELECT SUM(sls_sales)    FROM silver.crm_sales_details) AS silver_sales,
       (SELECT SUM(sales_amount) FROM gold.fact_sales)          AS gold_sales,
       (SELECT SUM(sls_quantity) FROM silver.crm_sales_details) AS silver_qty,
       (SELECT SUM(quantity)     FROM gold.fact_sales)          AS gold_qty;

-- Smoke test: the star schema answers a business question
SELECT c.country, p.category, SUM(f.sales_amount) AS total_sales
FROM gold.fact_sales f
JOIN gold.dim_customers c ON f.customer_key = c.customer_key
JOIN gold.dim_products  p ON f.product_key  = p.product_key
GROUP BY c.country, p.category
ORDER BY total_sales DESC;
