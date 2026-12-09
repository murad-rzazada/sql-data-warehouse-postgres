/*
===============================================================================
Quality Checks: Gold Layer
===============================================================================
Purpose:
    Validates the star schema after loading: grain, completeness,
    standardized values and referential integrity between facts and dimensions.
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

-- ============ gold.dim_customers ============

-- Completeness: silver ilə eyni sayda müştəri
SELECT (SELECT COUNT(*) FROM silver.crm_cust_info) AS silver_rows,
       (SELECT COUNT(*) FROM gold.dim_customers)    AS gold_rows;

-- Cins dəyərləri (nəticə: Female, Male, n/a)
SELECT DISTINCT gender FROM gold.dim_customers;

-- Inteqrasiya statistikası (məlumat üçün): CRM və ERP neçə müştəridə fərqlidir?
SELECT COUNT(*) AS conflicts
FROM silver.crm_cust_info ci
JOIN silver.erp_cust_az12 ca ON ci.cst_key = ca.cid
WHERE ci.cst_gndr != 'n/a' AND ca.gen != 'n/a' AND ci.cst_gndr != ca.gen;

-- ============ gold.dim_products ============

-- Completeness: silver-dəki cari məhsulların sayı ilə eyni olmalıdır
SELECT (SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_end_dt IS NULL) AS silver_current,
       (SELECT COUNT(*) FROM gold.dim_products)                             AS gold_rows;

-- Kateqoriyalar (nəticə: Accessories, Bikes, Clothing, Components, n/a)
SELECT DISTINCT category FROM gold.dim_products ORDER BY category;

-- Kateqoriyasız məhsullar (məlumat üçün: gözlənti 7, hamısı pedal)
SELECT product_number, product_name FROM gold.dim_products WHERE category = 'n/a';