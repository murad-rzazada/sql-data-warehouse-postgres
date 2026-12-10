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

-- ============ DQ journal (silver.dq_issues) ============
-- (append this block to tests/quality_checks_silver.sql)

-- Summary of the LAST load by rule (informational)
SELECT source_table, rule_name, action, severity, COUNT(*) AS rows_affected
FROM silver.dq_issues
WHERE load_ts = (SELECT MAX(load_ts) FROM silver.dq_issues)
GROUP BY source_table, rule_name, action, severity
ORDER BY source_table, action, rule_name;

-- Reconciliation: bronze = silver + rejected (expected: difference = 0 on every row)
WITH last AS (SELECT MAX(load_ts) AS ts FROM silver.dq_issues),
rejected AS (
    SELECT source_table, COUNT(*) AS n
    FROM silver.dq_issues, last
    WHERE load_ts = last.ts AND action = 'REJECTED'
    GROUP BY source_table
)
SELECT t.source_table, t.bronze_rows, t.silver_rows,
       COALESCE(r.n, 0)                                 AS rejected_rows,
       t.bronze_rows - t.silver_rows - COALESCE(r.n, 0) AS difference
FROM (
    SELECT 'bronze.crm_cust_info' AS source_table,
           (SELECT COUNT(*) FROM bronze.crm_cust_info)     AS bronze_rows,
           (SELECT COUNT(*) FROM silver.crm_cust_info)     AS silver_rows
    UNION ALL
    SELECT 'bronze.crm_prd_info',
           (SELECT COUNT(*) FROM bronze.crm_prd_info),
           (SELECT COUNT(*) FROM silver.crm_prd_info)
    UNION ALL
    SELECT 'bronze.crm_sales_details',
           (SELECT COUNT(*) FROM bronze.crm_sales_details),
           (SELECT COUNT(*) FROM silver.crm_sales_details)
    UNION ALL
    SELECT 'bronze.erp_cust_az12',
           (SELECT COUNT(*) FROM bronze.erp_cust_az12),
           (SELECT COUNT(*) FROM silver.erp_cust_az12)
    UNION ALL
    SELECT 'bronze.erp_loc_a101',
           (SELECT COUNT(*) FROM bronze.erp_loc_a101),
           (SELECT COUNT(*) FROM silver.erp_loc_a101)
    UNION ALL
    SELECT 'bronze.erp_px_cat_g1v2',
           (SELECT COUNT(*) FROM bronze.erp_px_cat_g1v2),
           (SELECT COUNT(*) FROM silver.erp_px_cat_g1v2)
) t
LEFT JOIN rejected r ON r.source_table = t.source_table
ORDER BY t.source_table;

-- Trend: issues per load (informational; a sudden jump = source problem)
SELECT load_ts, action, COUNT(*) AS issues
FROM silver.dq_issues
GROUP BY load_ts, action
ORDER BY load_ts DESC, action
LIMIT 20;

-- Example: why is a customer missing from silver? (replace the key)
-- SELECT rule_name, action, details, record_data
-- FROM silver.dq_issues
-- WHERE source_table = 'bronze.crm_cust_info' AND record_key = '29466'
-- ORDER BY load_ts DESC;