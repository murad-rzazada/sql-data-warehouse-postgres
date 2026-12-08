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