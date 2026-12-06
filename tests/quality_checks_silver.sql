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

-- ============ crm_sales_details ============

-- Tarixlərin ardıcıllığı
SELECT * FROM silver.crm_sales_details
WHERE sls_order_dt > sls_ship_dt OR sls_order_dt > sls_due_dt;

-- Biznes qaydası: sales = quantity * price, hamısı müsbət
SELECT DISTINCT sls_sales, sls_quantity, sls_price
FROM silver.crm_sales_details
WHERE sls_sales != sls_quantity * sls_price
   OR sls_sales IS NULL OR sls_quantity IS NULL OR sls_price IS NULL
   OR sls_sales <= 0    OR sls_quantity <= 0    OR sls_price <= 0;

-- Referans bütövlüyü: məhsul və müştəri tapılmalıdır
SELECT * FROM silver.crm_sales_details s
WHERE NOT EXISTS (SELECT 1 FROM silver.crm_prd_info p  WHERE p.prd_key = s.sls_prd_key);

SELECT * FROM silver.crm_sales_details s
WHERE NOT EXISTS (SELECT 1 FROM silver.crm_cust_info c WHERE c.cst_id = s.sls_cust_id);

-- Completeness: sətir sayı bronze ilə eyni olmalıdır (filtr yoxdur)
SELECT (SELECT COUNT(*) FROM bronze.crm_sales_details) AS bronze_rows,
       (SELECT COUNT(*) FROM silver.crm_sales_details) AS silver_rows;

-- ============ erp_cust_az12 ============

-- Gələcək doğum tarixləri (nəticə boş olmalıdır)
SELECT bdate FROM silver.erp_cust_az12 WHERE bdate > CURRENT_DATE;

-- Cins dəyərləri (nəticə: Female, Male, n/a)
SELECT DISTINCT gen FROM silver.erp_cust_az12;

-- CRM-də tapılmayan müştərilər (nəticə boş olmalıdır)
SELECT cid FROM silver.erp_cust_az12 e
WHERE NOT EXISTS (SELECT 1 FROM silver.crm_cust_info c WHERE c.cst_key = e.cid);

-- ============ erp_loc_a101 ============

-- Ölkə dəyərləri (yalnız tam adlar və n/a, kod olmamalıdır)
SELECT DISTINCT cntry FROM silver.erp_loc_a101 ORDER BY cntry;

-- CRM-də tapılmayan müştərilər (nəticə boş olmalıdır)
SELECT cid FROM silver.erp_loc_a101 l
WHERE NOT EXISTS (SELECT 1 FROM silver.crm_cust_info c WHERE c.cst_key = l.cid);

-- ============ erp_px_cat_g1v2 ============

-- Artıq boşluqlar (nəticə boş olmalıdır)
SELECT * FROM silver.erp_px_cat_g1v2
WHERE cat != TRIM(cat) OR subcat != TRIM(subcat) OR maintenance != TRIM(maintenance);

-- Standart dəyərlər
SELECT DISTINCT cat         FROM silver.erp_px_cat_g1v2;
SELECT DISTINCT maintenance FROM silver.erp_px_cat_g1v2;

-- ============ Completeness: bütün ERP cədvəlləri ============
SELECT 'erp_cust_az12' AS table_name,
       (SELECT COUNT(*) FROM bronze.erp_cust_az12) AS bronze_rows,
       (SELECT COUNT(*) FROM silver.erp_cust_az12) AS silver_rows
UNION ALL
SELECT 'erp_loc_a101',
       (SELECT COUNT(*) FROM bronze.erp_loc_a101),
       (SELECT COUNT(*) FROM silver.erp_loc_a101)
UNION ALL
SELECT 'erp_px_cat_g1v2',
       (SELECT COUNT(*) FROM bronze.erp_px_cat_g1v2),
       (SELECT COUNT(*) FROM silver.erp_px_cat_g1v2);