/*
===============================================================================
Test: late-arriving data on gold.dim_customers / gold.fact_sales
===============================================================================
Purpose:
    A) Late-arriving DIMENSION
       Day 1: a sale arrives for customer 99999, who is not in the CRM yet
              -> inferred member is created, the sale gets its key (not NULL)
       Day 2: customer 99999 arrives in the CRM
              -> the inferred row is filled IN PLACE: same key, no new version
    B) Late-arriving FACT
       Customer 11000 moves (Australia -> Germany) and, in the same load,
       an OLD sale (2012) arrives -> it goes to the OLD version (Australia)

    Everything runs inside BEGIN ... ROLLBACK: silver and gold stay unchanged.
    Run the whole script at once (F5) and read the result grids one by one.
===============================================================================
*/

BEGIN;

-- ===========================================================================
-- A) Late-arriving dimension — Day 1: sale without a customer
-- ===========================================================================
INSERT INTO silver.crm_sales_details
    (sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_sales, sls_quantity, sls_price)
SELECT 'SO_LATE_1', sls_prd_key, 99999, DATE '2013-06-01', 100, 1, 100
FROM silver.crm_sales_details
LIMIT 1;

CALL gold.load_gold();

-- Expected: 1 row, is_inferred = true, attributes 'n/a'
SELECT customer_key, customer_id, first_name, country, valid_from, valid_to,
       is_current, is_inferred
FROM gold.dim_customers
WHERE customer_id = 99999;

-- Expected: SO_LATE_1 has a customer_key (not NULL) = the inferred row's key
SELECT order_number, customer_key
FROM gold.fact_sales
WHERE order_number = 'SO_LATE_1';

-- ===========================================================================
-- A) Day 2: the customer arrives in the CRM and ERP
-- ===========================================================================
INSERT INTO silver.crm_cust_info
    (cst_id, cst_key, cst_firstname, cst_lastname, cst_marital_status, cst_gndr, cst_create_date)
VALUES (99999, 'AW00099999', 'Anna', 'Late', 'Single', 'Female', DATE '2013-05-30');
INSERT INTO silver.erp_loc_a101  (cid, cntry)      VALUES ('AW00099999', 'Germany');
INSERT INTO silver.erp_cust_az12 (cid, bdate, gen) VALUES ('AW00099999', DATE '1990-01-01', 'Female');

CALL gold.load_gold();

-- Expected: STILL 1 row, SAME customer_key as on day 1,
--           filled (Anna, Germany), is_inferred = false, valid_from still 1900-01-01
SELECT customer_key, customer_id, first_name, last_name, country, valid_from, valid_to,
       is_current, is_inferred
FROM gold.dim_customers
WHERE customer_id = 99999;

-- Expected: the day-1 sale keeps its key and now shows the real country
SELECT f.order_number, f.customer_key, c.first_name, c.country
FROM gold.fact_sales f
JOIN gold.dim_customers c ON f.customer_key = c.customer_key
WHERE f.order_number = 'SO_LATE_1';

-- ===========================================================================
-- B) Late-arriving fact: old sale arrives after an SCD2 change
-- ===========================================================================
UPDATE silver.erp_loc_a101 SET cntry = 'Germany' WHERE cid = 'AW00011000';

INSERT INTO silver.crm_sales_details
    (sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_sales, sls_quantity, sls_price)
SELECT 'SO_OLD_1', sls_prd_key, 11000, DATE '2012-03-15', 50, 1, 50
FROM silver.crm_sales_details
WHERE sls_cust_id = 11000
LIMIT 1;

CALL gold.load_gold();

-- Expected: SO_OLD_1 (2012) -> old version, Australia
SELECT f.order_number, f.order_date, f.customer_key, c.country, c.valid_from, c.valid_to
FROM gold.fact_sales f
JOIN gold.dim_customers c ON f.customer_key = c.customer_key
WHERE f.order_number = 'SO_OLD_1';

ROLLBACK;

-- After ROLLBACK: customer 99999 does not exist, 11000 has one version
SELECT customer_id, COUNT(*) AS versions
FROM gold.dim_customers
WHERE customer_id IN (11000, 99999)
GROUP BY customer_id;