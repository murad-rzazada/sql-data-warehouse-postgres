/*
===============================================================================
Stored Procedure: Load Gold Layer (Silver -> Gold)
===============================================================================
Purpose:
    Builds the star schema in the 'gold' schema:
      - gold.dim_customers : hybrid SCD (customer_id = business key)
                             SCD2 for country, marital_status (history kept);
                             SCD1 for the other attributes (overwritten)
                             inferred members for customers that appear in sales
                             before they appear in the CRM (late-arriving dimension)
      - gold.dim_products  : SCD1 MERGE (product_number = business key, current products only)
      - gold.fact_sales    : full load (TRUNCATE + INSERT), surrogate key lookup
    Dimensions are loaded BEFORE the fact (the fact needs their keys).
    The whole CALL runs in one transaction: on error everything is rolled back.

Usage:
    CALL gold.load_gold();
===============================================================================
*/

CREATE OR REPLACE PROCEDURE gold.load_gold()
LANGUAGE plpgsql
AS $$
DECLARE
    start_time       TIMESTAMPTZ;
    batch_start_time TIMESTAMPTZ;
    rows_loaded      BIGINT;
BEGIN
    batch_start_time := clock_timestamp();
    RAISE NOTICE '================================================';
    RAISE NOTICE 'Loading Gold Layer';
    RAISE NOTICE '================================================';

    RAISE NOTICE '------------------------------------------------';
    RAISE NOTICE 'Loading Dimensions';
    RAISE NOTICE '------------------------------------------------';

    -- ============ gold.dim_customers (hybrid SCD1 + SCD2) ============
    -- SCD2 (history): country, marital_status
    -- SCD1 (overwrite in all versions): customer_number, first_name, last_name,
    --                                   gender, birthdate, create_date
    start_time := clock_timestamp();

    -- Source: integrated customers from silver, read once into a temp table
    DROP TABLE IF EXISTS tmp_customers;
    CREATE TEMP TABLE tmp_customers ON COMMIT DROP AS
    SELECT
        ci.cst_id             AS customer_id,
        ci.cst_key            AS customer_number,
        ci.cst_firstname      AS first_name,
        ci.cst_lastname       AS last_name,
        la.cntry              AS country,
        ci.cst_marital_status AS marital_status,
        CASE WHEN ci.cst_gndr != 'n/a' THEN ci.cst_gndr   -- CRM is the master for gender
             ELSE COALESCE(ca.gen, 'n/a')
        END                   AS gender,
        ca.bdate              AS birthdate,
        ci.cst_create_date    AS create_date
    FROM silver.crm_cust_info ci
    LEFT JOIN silver.erp_cust_az12 ca ON ci.cst_key = ca.cid
    LEFT JOIN silver.erp_loc_a101  la ON ci.cst_key = la.cid;

    -- Step 1 (SCD1): corrections are applied to ALL versions of the customer
    RAISE NOTICE '>> SCD1 Update: gold.dim_customers';
    UPDATE gold.dim_customers AS tgt
    SET customer_number = src.customer_number,
        first_name      = src.first_name,
        last_name       = src.last_name,
        gender          = src.gender,
        birthdate       = src.birthdate,
        create_date     = src.create_date,
        dwh_update_date = now()
    FROM tmp_customers AS src
    WHERE tgt.customer_id = src.customer_id
      AND (tgt.customer_number, tgt.first_name, tgt.last_name,
           tgt.gender, tgt.birthdate, tgt.create_date)
          IS DISTINCT FROM
          (src.customer_number, src.first_name, src.last_name,
           src.gender, src.birthdate, src.create_date);

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Updated Rows: %', rows_loaded;

    -- Step 2 (SCD2): close the old version and open a new one in ONE MERGE.
    -- Changed customers appear twice in the source:
    --   a) with merge_key = customer_id -> matches the current version -> closes it
    --   b) with merge_key = NULL        -> never matches               -> inserted as new version
    RAISE NOTICE '>> SCD2 Merge: gold.dim_customers';
    MERGE INTO gold.dim_customers AS tgt
    USING (
        SELECT src.customer_id AS merge_key, src.*
        FROM tmp_customers AS src
        UNION ALL
        SELECT NULL, src.*
        FROM tmp_customers AS src
        JOIN gold.dim_customers AS cur
          ON cur.customer_id = src.customer_id AND cur.is_current
        WHERE (cur.country, cur.marital_status)
              IS DISTINCT FROM (src.country, src.marital_status)
          AND cur.valid_from < CURRENT_DATE          -- same-day change is handled below
          AND NOT cur.is_inferred                    -- inferred rows are filled in place, no new version
    ) AS src
    ON tgt.customer_id = src.merge_key AND tgt.is_current
    -- late-arriving customer finally arrived: fill the placeholder IN PLACE
    -- (same key, no new version: the customer never lived in country 'n/a')
    WHEN MATCHED AND tgt.is_inferred THEN
        UPDATE SET country         = src.country,
                   marital_status  = src.marital_status,
                   is_inferred     = false,
                   dwh_update_date = now()
    -- second change on the same day: update today's version, no new version
    WHEN MATCHED AND tgt.valid_from = CURRENT_DATE
                 AND (tgt.country, tgt.marital_status)
                     IS DISTINCT FROM (src.country, src.marital_status) THEN
        UPDATE SET country         = src.country,
                   marital_status  = src.marital_status,
                   dwh_update_date = now()
    -- change: close the current version
    WHEN MATCHED AND (tgt.country, tgt.marital_status)
                     IS DISTINCT FROM (src.country, src.marital_status) THEN
        UPDATE SET valid_to        = CURRENT_DATE - 1,
                   is_current      = false,
                   dwh_update_date = now()
    -- new customer (first version) or new version of a changed customer
    WHEN NOT MATCHED THEN
        INSERT (customer_id, customer_number, first_name, last_name, country,
                marital_status, gender, birthdate, create_date,
                valid_from, valid_to, is_current)
        VALUES (src.customer_id, src.customer_number, src.first_name, src.last_name, src.country,
                src.marital_status, src.gender, src.birthdate, src.create_date,
                CASE WHEN src.merge_key IS NULL THEN CURRENT_DATE   -- new version
                     ELSE DATE '1900-01-01'                         -- first version covers all history
                END,
                DATE '9999-12-31', true);

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Changed Rows (insert + update): %, Load Duration: % seconds',
        rows_loaded, ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ gold.dim_products ============
    start_time := clock_timestamp();
    RAISE NOTICE '>> Merging Data Into: gold.dim_products';

    MERGE INTO gold.dim_products AS tgt
    USING (
        SELECT
            pn.prd_id                      AS product_id,
            pn.prd_key                     AS product_number,
            pn.prd_nm                      AS product_name,
            pn.cat_id                      AS category_id,
            COALESCE(pc.cat, 'n/a')        AS category,
            COALESCE(pc.subcat, 'n/a')     AS subcategory,
            COALESCE(pc.maintenance, 'n/a') AS maintenance,
            pn.prd_cost                    AS cost,
            pn.prd_line                    AS product_line,
            pn.prd_start_dt                AS start_date
        FROM silver.crm_prd_info pn
        LEFT JOIN silver.erp_px_cat_g1v2 pc ON pn.cat_id = pc.id
        WHERE pn.prd_end_dt IS NULL            -- current version only
    ) AS src
    ON tgt.product_number = src.product_number
    WHEN MATCHED AND (tgt.product_id, tgt.product_name, tgt.category_id, tgt.category,
                      tgt.subcategory, tgt.maintenance, tgt.cost, tgt.product_line, tgt.start_date)
          IS DISTINCT FROM
                     (src.product_id, src.product_name, src.category_id, src.category,
                      src.subcategory, src.maintenance, src.cost, src.product_line, src.start_date)
    THEN UPDATE SET
        product_id      = src.product_id,
        product_name    = src.product_name,
        category_id     = src.category_id,
        category        = src.category,
        subcategory     = src.subcategory,
        maintenance     = src.maintenance,
        cost            = src.cost,
        product_line    = src.product_line,
        start_date      = src.start_date,
        dwh_update_date = now()
    WHEN NOT MATCHED THEN INSERT (
        product_id, product_number, product_name, category_id, category,
        subcategory, maintenance, cost, product_line, start_date
    ) VALUES (
        src.product_id, src.product_number, src.product_name, src.category_id, src.category,
        src.subcategory, src.maintenance, src.cost, src.product_line, src.start_date
    );

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Changed Rows (insert + update): %, Load Duration: % seconds',
        rows_loaded, ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    -- ============ Inferred members (late-arriving customers) ============
    -- Sales can reference a customer that is not in the CRM yet.
    -- Create a placeholder row so the sale gets a real key instead of NULL.
    -- It is filled in place by the SCD2 MERGE when the customer arrives.
    start_time := clock_timestamp();
    RAISE NOTICE '>> Inserting Inferred Members: gold.dim_customers';
    INSERT INTO gold.dim_customers (
        customer_id, customer_number, first_name, last_name, country,
        marital_status, gender, birthdate, create_date,
        valid_from, valid_to, is_current, is_inferred
    )
    SELECT DISTINCT
        sd.sls_cust_id, 'n/a', 'n/a', 'n/a', 'n/a',
        'n/a', 'n/a', NULL::DATE, NULL::DATE,     -- typed NULLs (DISTINCT needs a type)
        DATE '1900-01-01', DATE '9999-12-31', true, true
    FROM silver.crm_sales_details sd
    WHERE sd.sls_cust_id IS NOT NULL             -- anonymous sales: planned Guest member (-1)
      AND NOT EXISTS (SELECT 1
                      FROM gold.dim_customers c
                      WHERE c.customer_id = sd.sls_cust_id);

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Inferred Members: %, Load Duration: % seconds',
        rows_loaded, ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    RAISE NOTICE '------------------------------------------------';
    RAISE NOTICE 'Loading Facts (full load)';
    RAISE NOTICE '------------------------------------------------';

    -- ============ gold.fact_sales ============
    start_time := clock_timestamp();
    RAISE NOTICE '>> Truncating Table: gold.fact_sales';
    TRUNCATE TABLE gold.fact_sales;

    RAISE NOTICE '>> Inserting Data Into: gold.fact_sales';
    INSERT INTO gold.fact_sales (
        order_number, product_key, customer_key,
        order_date, shipping_date, due_date,
        sales_amount, quantity, price
    )
    SELECT
        sd.sls_ord_num,
        pr.product_key,        -- lookup: sls_prd_key -> product_key
        cu.customer_key,       -- lookup: sls_cust_id + order date -> customer_key (SCD2)
        sd.sls_order_dt,
        sd.sls_ship_dt,
        sd.sls_due_dt,
        sd.sls_sales,
        sd.sls_quantity,
        sd.sls_price
    FROM silver.crm_sales_details sd
    LEFT JOIN gold.dim_products  pr ON sd.sls_prd_key = pr.product_number
    LEFT JOIN gold.dim_customers cu
           ON sd.sls_cust_id = cu.customer_id
          -- SCD2: the version valid on the order date; orders without a date -> current version
          AND COALESCE(sd.sls_order_dt, CURRENT_DATE) BETWEEN cu.valid_from AND cu.valid_to;

    GET DIAGNOSTICS rows_loaded = ROW_COUNT;
    RAISE NOTICE '>> Rows: %, Load Duration: % seconds',
        rows_loaded, ROUND(EXTRACT(EPOCH FROM clock_timestamp() - start_time)::NUMERIC, 2);
    RAISE NOTICE '>> -------------';

    RAISE NOTICE '================================================';
    RAISE NOTICE 'Loading Gold Layer is Completed';
    RAISE NOTICE '   - Total Load Duration: % seconds',
        ROUND(EXTRACT(EPOCH FROM clock_timestamp() - batch_start_time)::NUMERIC, 2);
    RAISE NOTICE '================================================';

EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE '================================================';
        RAISE NOTICE 'ERROR OCCURRED DURING LOADING GOLD LAYER';
        RAISE NOTICE 'Error Message: %', SQLERRM;
        RAISE NOTICE 'Error Code: %', SQLSTATE;
        RAISE NOTICE '================================================';
        RAISE;   -- re-raise: the caller (pgAdmin, Python, Airflow) sees the failure
END;
$$;