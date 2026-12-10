/*
===============================================================================
Stored Procedure: Load Silver Layer (Bronze -> Silver)
===============================================================================
Script Purpose:
    This stored procedure performs the ETL process to populate the 'silver'
    schema tables from the 'bronze' schema.
    Actions performed for each table:
        - TRUNCATE the silver table.
        - INSERT cleansed and standardized data from bronze.
    Logs every step with RAISE NOTICE: rows loaded and load duration.
    Data quality: before each load, rows that are REJECTED (not loaded) or
    REPAIRED (loaded with a corrected value) are written to silver.dq_issues
    with the original bronze row as JSON. The journal is append-only
    (one load = one load_ts) and keeps 90 days.
    Missing optional attributes standardized to 'n/a' (gender, marital status,
    product line) are business-normal and are not logged.

Parameters:
    None. This stored procedure does not accept any parameters
    or return any values.

Transaction behaviour:
    The whole procedure runs in ONE transaction. If any step fails,
    the error is re-raised and ALL changes (including TRUNCATEs) are
    rolled back, so the silver layer keeps its previous data.

Usage Example:
    CALL silver.load_silver();
===============================================================================
*/

CREATE OR REPLACE PROCEDURE silver.load_silver()
LANGUAGE plpgsql
AS $$
DECLARE
    start_time        TIMESTAMPTZ;
    batch_start_time  TIMESTAMPTZ;
    rows_loaded       BIGINT;
    dq_rejected       BIGINT;
    dq_repaired       BIGINT;
BEGIN
    batch_start_time := clock_timestamp();   -- clock_timestamp(): real time, NOT now()

    RAISE NOTICE '================================================';
    RAISE NOTICE 'Loading Silver Layer';
    RAISE NOTICE '================================================';

    RAISE NOTICE '------------------------------------------------';
    RAISE NOTICE 'Loading CRM Tables';
    RAISE NOTICE '------------------------------------------------';

    -- ============ crm_cust_info ============
    start_time := clock_timestamp();
    -- DQ: log rejected / repaired rows of bronze.crm_cust_info (append-only journal)
    INSERT INTO silver.dq_issues
        (load_ts, source_table, rule_name, action, severity, record_key, record_data, details)
    -- rule 1: no business key -> row cannot be loaded
    SELECT batch_start_time, 'bronze.crm_cust_info', 'cst_id_is_null',
           'REJECTED', 'ERROR', b.cst_key, to_jsonb(b),
           'customer without cst_id'
    FROM bronze.crm_cust_info b
    WHERE b.cst_id IS NULL
    UNION ALL
    -- rule 2: older duplicates of the same customer (expected CRM behaviour)
    SELECT batch_start_time, 'bronze.crm_cust_info', 'duplicate_older_version',
           'REJECTED', 'INFO', d.cst_id::TEXT, d.row_data,
           'older duplicate; kept the row created on ' || d.kept_create_date
    FROM (
        SELECT b.cst_id, to_jsonb(b) AS row_data,
               ROW_NUMBER() OVER (PARTITION BY b.cst_id ORDER BY b.cst_create_date DESC) AS flag_last,
               MAX(b.cst_create_date) OVER (PARTITION BY b.cst_id)                      AS kept_create_date
        FROM bronze.crm_cust_info b
        WHERE b.cst_id IS NOT NULL
    ) d
    WHERE d.flag_last > 1;

    SELECT COUNT(*) FILTER (WHERE action = 'REJECTED'),
           COUNT(*) FILTER (WHERE action = 'REPAIRED')
    INTO dq_rejected, dq_repaired
    FROM silver.dq_issues
    WHERE load_ts = batch_start_time AND source_table = 'bronze.crm_cust_info';
    RAISE NOTICE '>> DQ: rejected %, repaired %', dq_rejected, dq_repaired;

    RAISE NOTICE '>> Truncating Table: silver.crm_cust_info';
    TRUNCATE TABLE silver.crm_cust_info;

    RAISE NOTICE '>> Inserting Data Into: silver.crm_cust_info';
    INSERT INTO silver.crm_cust_info (
        cst_id, cst_key, cst_firstname, cst_lastname,
        cst_marital_status, cst_gndr, cst_create_date
    )
    SELECT
        cst_id,
        cst_key,
        TRIM(cst_firstname) AS cst_firstname,
        TRIM(cst_lastname)  AS cst_lastname,
        CASE WHEN UPPER(TRIM(cst_marital_status)) = 'S' THEN 'Single'
             WHEN UPPER(TRIM(cst_marital_status)) = 'M' THEN 'Married'
             ELSE 'n/a'
        END AS cst_marital_status,
        CASE WHEN UPPER(TRIM(cst_gndr)) = 'F' THEN 'Female'
             WHEN UPPER(TRIM(cst_gndr)) = 'M' THEN 'Male'
             ELSE 'n/a'
        END AS cst_gndr,
        cst_create_date
    FROM (
        SELECT *,
               ROW_NUMBER() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS flag_last
        FROM bronze.crm_cust_info
        WHERE cst_id IS NOT NULL
    ) t
    WHERE flag_last = 1;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds', rows_loaded,
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ crm_prd_info ============
    start_time := clock_timestamp();
    -- DQ: log rejected / repaired rows of bronze.crm_prd_info (append-only journal)
    INSERT INTO silver.dq_issues
        (load_ts, source_table, rule_name, action, severity, record_key, record_data, details)
    SELECT batch_start_time, 'bronze.crm_prd_info', 'prd_cost_is_null',
           'REPAIRED', 'WARNING', b.prd_key, to_jsonb(b),
           'cost missing -> 0'
    FROM bronze.crm_prd_info b
    WHERE b.prd_cost IS NULL;

    SELECT COUNT(*) FILTER (WHERE action = 'REJECTED'),
           COUNT(*) FILTER (WHERE action = 'REPAIRED')
    INTO dq_rejected, dq_repaired
    FROM silver.dq_issues
    WHERE load_ts = batch_start_time AND source_table = 'bronze.crm_prd_info';
    RAISE NOTICE '>> DQ: rejected %, repaired %', dq_rejected, dq_repaired;

    RAISE NOTICE '>> Truncating Table: silver.crm_prd_info';
    TRUNCATE TABLE silver.crm_prd_info;

    RAISE NOTICE '>> Inserting Data Into: silver.crm_prd_info';
    INSERT INTO silver.crm_prd_info (
        prd_id, cat_id, prd_key, prd_nm, prd_cost,
        prd_line, prd_start_dt, prd_end_dt
    )
    SELECT
        prd_id,
        REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_') AS cat_id,
        SUBSTRING(prd_key, 7)                       AS prd_key,
        prd_nm,
        COALESCE(prd_cost, 0)                       AS prd_cost,
        CASE UPPER(TRIM(prd_line))
            WHEN 'M' THEN 'Mountain'
            WHEN 'R' THEN 'Road'
            WHEN 'S' THEN 'Other Sales'
            WHEN 'T' THEN 'Touring'
            ELSE 'n/a'
        END                                         AS prd_line,
        prd_start_dt,
        LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt) - 1 AS prd_end_dt
    FROM bronze.crm_prd_info;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds', rows_loaded,
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ crm_sales_details ============
    start_time := clock_timestamp();
    -- DQ: log rejected / repaired rows of bronze.crm_sales_details (append-only journal)
    INSERT INTO silver.dq_issues
        (load_ts, source_table, rule_name, action, severity, record_key, record_data, details)
    SELECT batch_start_time, 'bronze.crm_sales_details', 'order_date_invalid',
           'REPAIRED', 'WARNING', b.sls_ord_num || '/' || b.sls_prd_key, to_jsonb(b),
           'order date ' || COALESCE(b.sls_order_dt::TEXT, 'NULL') || ' is not YYYYMMDD -> NULL'
    FROM bronze.crm_sales_details b
    WHERE b.sls_order_dt = 0 OR LENGTH(b.sls_order_dt::TEXT) != 8
    UNION ALL
    SELECT batch_start_time, 'bronze.crm_sales_details', 'ship_date_invalid',
           'REPAIRED', 'WARNING', b.sls_ord_num || '/' || b.sls_prd_key, to_jsonb(b),
           'ship date ' || COALESCE(b.sls_ship_dt::TEXT, 'NULL') || ' is not YYYYMMDD -> NULL'
    FROM bronze.crm_sales_details b
    WHERE b.sls_ship_dt = 0 OR LENGTH(b.sls_ship_dt::TEXT) != 8
    UNION ALL
    SELECT batch_start_time, 'bronze.crm_sales_details', 'due_date_invalid',
           'REPAIRED', 'WARNING', b.sls_ord_num || '/' || b.sls_prd_key, to_jsonb(b),
           'due date ' || COALESCE(b.sls_due_dt::TEXT, 'NULL') || ' is not YYYYMMDD -> NULL'
    FROM bronze.crm_sales_details b
    WHERE b.sls_due_dt = 0 OR LENGTH(b.sls_due_dt::TEXT) != 8
    UNION ALL
    SELECT batch_start_time, 'bronze.crm_sales_details', 'sales_inconsistent',
           'REPAIRED', 'WARNING', b.sls_ord_num || '/' || b.sls_prd_key, to_jsonb(b),
           'sales ' || COALESCE(b.sls_sales::TEXT, 'NULL')
               || ' -> quantity x |price| = ' || COALESCE((b.sls_quantity * ABS(b.sls_price))::TEXT, 'NULL')
    FROM bronze.crm_sales_details b
    WHERE b.sls_sales IS NULL OR b.sls_sales <= 0
       OR b.sls_sales != b.sls_quantity * ABS(b.sls_price)
    UNION ALL
    SELECT batch_start_time, 'bronze.crm_sales_details', 'price_invalid',
           'REPAIRED', 'WARNING', b.sls_ord_num || '/' || b.sls_prd_key, to_jsonb(b),
           'price ' || COALESCE(b.sls_price::TEXT, 'NULL') || ' -> sales / quantity'
    FROM bronze.crm_sales_details b
    WHERE b.sls_price IS NULL OR b.sls_price <= 0;

    SELECT COUNT(*) FILTER (WHERE action = 'REJECTED'),
           COUNT(*) FILTER (WHERE action = 'REPAIRED')
    INTO dq_rejected, dq_repaired
    FROM silver.dq_issues
    WHERE load_ts = batch_start_time AND source_table = 'bronze.crm_sales_details';
    RAISE NOTICE '>> DQ: rejected %, repaired %', dq_rejected, dq_repaired;

    RAISE NOTICE '>> Truncating Table: silver.crm_sales_details';
    TRUNCATE TABLE silver.crm_sales_details;

    RAISE NOTICE '>> Inserting Data Into: silver.crm_sales_details';
    INSERT INTO silver.crm_sales_details (
        sls_ord_num, sls_prd_key, sls_cust_id,
        sls_order_dt, sls_ship_dt, sls_due_dt,
        sls_sales, sls_quantity, sls_price
    )
    SELECT
        sls_ord_num,
        sls_prd_key,
        sls_cust_id,
        CASE WHEN sls_order_dt = 0 OR LENGTH(sls_order_dt::TEXT) != 8 THEN NULL
             ELSE TO_DATE(sls_order_dt::TEXT, 'YYYYMMDD')
        END AS sls_order_dt,
        CASE WHEN sls_ship_dt = 0 OR LENGTH(sls_ship_dt::TEXT) != 8 THEN NULL
             ELSE TO_DATE(sls_ship_dt::TEXT, 'YYYYMMDD')
        END AS sls_ship_dt,
        CASE WHEN sls_due_dt = 0 OR LENGTH(sls_due_dt::TEXT) != 8 THEN NULL
             ELSE TO_DATE(sls_due_dt::TEXT, 'YYYYMMDD')
        END AS sls_due_dt,
        CASE WHEN sls_sales IS NULL OR sls_sales <= 0
                  OR sls_sales != sls_quantity * ABS(sls_price)
             THEN sls_quantity * ABS(sls_price)
             ELSE sls_sales
        END AS sls_sales,
        sls_quantity,
        CASE WHEN sls_price IS NULL OR sls_price <= 0
             THEN sls_sales / NULLIF(sls_quantity, 0)
             ELSE sls_price
        END AS sls_price
    FROM bronze.crm_sales_details;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds', rows_loaded,
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    RAISE NOTICE '------------------------------------------------';
    RAISE NOTICE 'Loading ERP Tables';
    RAISE NOTICE '------------------------------------------------';

    -- ============ erp_cust_az12 ============
    start_time := clock_timestamp();
    -- DQ: log rejected / repaired rows of bronze.erp_cust_az12 (append-only journal)
    INSERT INTO silver.dq_issues
        (load_ts, source_table, rule_name, action, severity, record_key, record_data, details)
    SELECT batch_start_time, 'bronze.erp_cust_az12', 'birthdate_in_future',
           'REPAIRED', 'WARNING', b.cid, to_jsonb(b),
           'birthdate ' || b.bdate || ' is in the future -> NULL'
    FROM bronze.erp_cust_az12 b
    WHERE b.bdate > CURRENT_DATE;

    SELECT COUNT(*) FILTER (WHERE action = 'REJECTED'),
           COUNT(*) FILTER (WHERE action = 'REPAIRED')
    INTO dq_rejected, dq_repaired
    FROM silver.dq_issues
    WHERE load_ts = batch_start_time AND source_table = 'bronze.erp_cust_az12';
    RAISE NOTICE '>> DQ: rejected %, repaired %', dq_rejected, dq_repaired;

    RAISE NOTICE '>> Truncating Table: silver.erp_cust_az12';
    TRUNCATE TABLE silver.erp_cust_az12;

    RAISE NOTICE '>> Inserting Data Into: silver.erp_cust_az12';
    INSERT INTO silver.erp_cust_az12 (cid, bdate, gen)
    SELECT
        CASE WHEN cid LIKE 'NAS%' THEN SUBSTRING(cid, 4, LENGTH(cid))
             ELSE cid
        END AS cid,
        CASE WHEN bdate > CURRENT_DATE THEN NULL
             ELSE bdate
        END AS bdate,
        CASE WHEN UPPER(TRIM(gen)) IN ('F', 'FEMALE') THEN 'Female'
             WHEN UPPER(TRIM(gen)) IN ('M', 'MALE')   THEN 'Male'
             ELSE 'n/a'
        END AS gen
    FROM bronze.erp_cust_az12;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds', rows_loaded,
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ erp_loc_a101 ============
    start_time := clock_timestamp();
    RAISE NOTICE '>> Truncating Table: silver.erp_loc_a101';
    TRUNCATE TABLE silver.erp_loc_a101;

    RAISE NOTICE '>> Inserting Data Into: silver.erp_loc_a101';
    INSERT INTO silver.erp_loc_a101 (cid, cntry)
    SELECT
        REPLACE(cid, '-', '') AS cid,
        CASE WHEN UPPER(TRIM(cntry)) = 'DE'           THEN 'Germany'
             WHEN UPPER(TRIM(cntry)) IN ('US', 'USA') THEN 'United States'
             WHEN TRIM(cntry) = '' OR cntry IS NULL   THEN 'n/a'
             ELSE TRIM(cntry)
        END AS cntry
    FROM bronze.erp_loc_a101;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds', rows_loaded,
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ erp_px_cat_g1v2 ============
    start_time := clock_timestamp();
    RAISE NOTICE '>> Truncating Table: silver.erp_px_cat_g1v2';
    TRUNCATE TABLE silver.erp_px_cat_g1v2;

    RAISE NOTICE '>> Inserting Data Into: silver.erp_px_cat_g1v2';
    INSERT INTO silver.erp_px_cat_g1v2 (id, cat, subcat, maintenance)
    SELECT id, cat, subcat, maintenance
    FROM bronze.erp_px_cat_g1v2;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds', rows_loaded,
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ DQ journal retention ============
    DELETE FROM silver.dq_issues
    WHERE load_ts < now() - INTERVAL '90 days';

    SELECT COUNT(*) FILTER (WHERE action = 'REJECTED'),
           COUNT(*) FILTER (WHERE action = 'REPAIRED')
    INTO dq_rejected, dq_repaired
    FROM silver.dq_issues
    WHERE load_ts = batch_start_time;
    RAISE NOTICE '>> DQ total: rejected %, repaired % (see silver.dq_issues)', dq_rejected, dq_repaired;

    RAISE NOTICE '================================================';
    RAISE NOTICE 'Loading Silver Layer is Completed';
    RAISE NOTICE '   - Total Load Duration: % seconds',
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - batch_start_time)::NUMERIC, 2);
    RAISE NOTICE '================================================';

EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE '================================================';
        RAISE NOTICE 'ERROR OCCURRED DURING LOADING SILVER LAYER';
        RAISE NOTICE 'Error Message: %', SQLERRM;
        RAISE NOTICE 'Error Code: %', SQLSTATE;
        RAISE NOTICE '================================================';
        RAISE;   -- re-raise: the caller (pgAdmin, Python, Airflow) sees the failure
END;
$$;