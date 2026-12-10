/*
===============================================================================
Test: SCD2 on gold.dim_customers
===============================================================================
Purpose:
    Proves the hybrid SCD logic of gold.load_gold() on real data:
      1. country change      -> old version closed, new version with a new key (SCD2)
      2. last_name change    -> overwritten in place, no new version (SCD1)
      3. old sales keep the old key, a sale dated today gets the new key
      4. second run without changes -> 0 changed rows (idempotent)

    Everything runs inside BEGIN ... ROLLBACK: silver and gold stay unchanged.
    Run the whole script at once (F5) and read the result grids one by one.
===============================================================================
*/

BEGIN;

-- Test customer: 11000 (Jon Yang, Australia, Married)

-- 1) Change one SCD2 attribute and one SCD1 attribute in silver
UPDATE silver.erp_loc_a101  SET cntry        = 'Germany' WHERE cid    = 'AW00011000';
UPDATE silver.crm_cust_info SET cst_lastname = 'Yang-Test' WHERE cst_id = 11000;

-- 2) A new sale dated today for the same customer
INSERT INTO silver.crm_sales_details
    (sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_sales, sls_quantity, sls_price)
SELECT 'SO_TEST_1', sls_prd_key, 11000, CURRENT_DATE, 100, 1, 100
FROM silver.crm_sales_details
WHERE sls_cust_id = 11000
LIMIT 1;

-- 3) Load
CALL gold.load_gold();

-- Expected: 2 rows
--   old: Australia, 1900-01-01 .. yesterday, is_current = false
--   new: Germany,   today .. 9999-12-31,     is_current = true
--   both: last_name = 'Yang-Test' (SCD1 overwrites all versions)
SELECT customer_key, customer_id, last_name, country, valid_from, valid_to, is_current
FROM gold.dim_customers
WHERE customer_id = 11000
ORDER BY valid_from;

-- Expected: old orders -> old key (Australia), SO_TEST_1 -> new key (Germany)
SELECT f.order_number, f.order_date, f.customer_key, c.country
FROM gold.fact_sales f
JOIN gold.dim_customers c ON f.customer_key = c.customer_key
WHERE c.customer_id = 11000
ORDER BY f.order_date NULLS LAST;

-- 4) Second run without changes: the NOTICE output should show
--    'Updated Rows: 0' and 'Changed Rows (insert + update): 0' for dim_customers
CALL gold.load_gold();

ROLLBACK;

-- After ROLLBACK: customer 11000 has one version again
SELECT customer_id, last_name, country, valid_from, valid_to, is_current
FROM gold.dim_customers
WHERE customer_id = 11000;