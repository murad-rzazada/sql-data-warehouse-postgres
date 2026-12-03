/*
===============================================================================
Quality Checks: Silver Layer
===============================================================================
Purpose:
    Checks data quality in the 'silver' schema after loading:
    NULL or duplicate primary keys, unwanted spaces, standardized values,
    invalid date ranges and history consistency.

Usage:
    Run after loading the silver layer.
    Expectation: every query returns NO rows
    (except SELECT DISTINCT checks, which show the allowed values).
===============================================================================
*/

-- ============ crm_cust_info ============

-- Dublikat və ya NULL primary key
SELECT cst_id, COUNT(*) FROM silver.crm_cust_info
GROUP BY cst_id HAVING COUNT(*) > 1 OR cst_id IS NULL;

-- Artıq boşluqlar
SELECT cst_firstname FROM silver.crm_cust_info WHERE cst_firstname != TRIM(cst_firstname);
SELECT cst_lastname  FROM silver.crm_cust_info WHERE cst_lastname  != TRIM(cst_lastname);

-- Standartlaşdırılmış dəyərlər (Female / Male / n/a və Single / Married / n/a)
SELECT DISTINCT cst_gndr           FROM silver.crm_cust_info;
SELECT DISTINCT cst_marital_status FROM silver.crm_cust_info;

-- Completeness: iki rəqəm bərabər olmalıdır
SELECT (SELECT COUNT(*) FROM silver.crm_cust_info)          AS silver_rows,
       (SELECT COUNT(DISTINCT cst_id) FROM bronze.crm_cust_info) AS distinct_ids;

-- ============ crm_prd_info ============

-- Dublikat və ya NULL primary key
SELECT prd_id, COUNT(*) FROM silver.crm_prd_info
GROUP BY prd_id HAVING COUNT(*) > 1 OR prd_id IS NULL;

-- Artıq boşluqlar
SELECT prd_nm FROM silver.crm_prd_info WHERE prd_nm != TRIM(prd_nm);

-- Mənfi və ya NULL xərc
SELECT prd_cost FROM silver.crm_prd_info WHERE prd_cost < 0 OR prd_cost IS NULL;

-- Standartlaşdırılmış dəyərlər (nəticə: Mountain, Road, Other Sales, Touring, n/a)
SELECT DISTINCT prd_line FROM silver.crm_prd_info;

-- Son tarix başlanğıcdan əvvəl
SELECT * FROM silver.crm_prd_info WHERE prd_end_dt < prd_start_dt;

-- Üst-üstə düşən dövrlər (Baraa-da yoxdur: 3-cü qaydanı yoxlayır)
SELECT * FROM (
    SELECT prd_key, prd_start_dt, prd_end_dt,
           LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt) AS next_start
    FROM silver.crm_prd_info
) t
WHERE prd_end_dt >= next_start;

-- Bir məhsulun birdən çox "cari" qeydi
SELECT prd_key, COUNT(*) FROM silver.crm_prd_info
WHERE prd_end_dt IS NULL
GROUP BY prd_key HAVING COUNT(*) > 1;