/*
===============================================================================
Load Gold Layer (Silver -> Gold)
===============================================================================
Purpose:
    Integrates silver tables into the star schema.
        - Dimensions: MERGE on the business key (SCD1) -> surrogate keys stay stable.
        - Facts: TRUNCATE + INSERT with surrogate key lookup from dimensions.
    Load order: dimensions first, then facts.

STATUS:
    Draft - plain SQL blocks, built object by object.
    Will be wrapped into the PL/pgSQL procedure gold.load_gold()
    once all 3 objects are done.
===============================================================================
*/

-- ============ gold.dim_customers ============
MERGE INTO gold.dim_customers AS tgt
USING (
    SELECT
        ci.cst_id              AS customer_id,
        ci.cst_key             AS customer_number,
        ci.cst_firstname       AS first_name,
        ci.cst_lastname        AS last_name,
        la.cntry               AS country,
        ci.cst_marital_status  AS marital_status,
        CASE WHEN ci.cst_gndr != 'n/a' THEN ci.cst_gndr      -- CRM is the master for gender
             ELSE COALESCE(ca.gen, 'n/a')                    -- fallback to ERP
        END                    AS gender,
        ca.bdate               AS birthdate,
        ci.cst_create_date     AS create_date
    FROM silver.crm_cust_info ci
    LEFT JOIN silver.erp_cust_az12 ca ON ci.cst_key = ca.cid
    LEFT JOIN silver.erp_loc_a101  la ON ci.cst_key = la.cid
) AS src
ON tgt.customer_id = src.customer_id
WHEN MATCHED AND (tgt.customer_number, tgt.first_name, tgt.last_name, tgt.country,
                  tgt.marital_status, tgt.gender, tgt.birthdate, tgt.create_date)
      IS DISTINCT FROM
                 (src.customer_number, src.first_name, src.last_name, src.country,
                  src.marital_status, src.gender, src.birthdate, src.create_date)
THEN UPDATE SET
    customer_number = src.customer_number,
    first_name      = src.first_name,
    last_name       = src.last_name,
    country         = src.country,
    marital_status  = src.marital_status,
    gender          = src.gender,
    birthdate       = src.birthdate,
    create_date     = src.create_date,
    dwh_update_date = now()
WHEN NOT MATCHED THEN INSERT (
    customer_id, customer_number, first_name, last_name, country,
    marital_status, gender, birthdate, create_date
) VALUES (
    src.customer_id, src.customer_number, src.first_name, src.last_name, src.country,
    src.marital_status, src.gender, src.birthdate, src.create_date
);

-- ============ gold.dim_products ============
MERGE INTO gold.dim_products AS tgt
USING (
    SELECT
        pn.prd_id                  AS product_id,
        pn.prd_key                 AS product_number,
        pn.prd_nm                  AS product_name,
        pn.cat_id                  AS category_id,
        COALESCE(pc.cat, 'n/a')         AS category,      -- no match in ERP -> 'n/a'
        COALESCE(pc.subcat, 'n/a')      AS subcategory,
        COALESCE(pc.maintenance, 'n/a') AS maintenance,
        pn.prd_cost                AS cost,
        pn.prd_line                AS product_line,
        pn.prd_start_dt            AS start_date
    FROM silver.crm_prd_info pn
    LEFT JOIN silver.erp_px_cat_g1v2 pc ON pn.cat_id = pc.id
    WHERE pn.prd_end_dt IS NULL                    -- current products only
) AS src
ON tgt.product_number = src.product_number         -- business key, NOT product_id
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

-- ============ gold.fact_sales ============
-- Full load: dimension-lar MERGE ilə yükləndikdən SONRA işləməlidir
TRUNCATE TABLE gold.fact_sales;

INSERT INTO gold.fact_sales (
    order_number, product_key, customer_key,
    order_date, shipping_date, due_date,
    sales_amount, quantity, price
)
SELECT
    sd.sls_ord_num,
    pr.product_key,        -- lookup: sls_prd_key → product_key
    cu.customer_key,       -- lookup: sls_cust_id → customer_key
    sd.sls_order_dt,
    sd.sls_ship_dt,
    sd.sls_due_dt,
    sd.sls_sales,
    sd.sls_quantity,
    sd.sls_price
FROM silver.crm_sales_details sd
LEFT JOIN gold.dim_products  pr ON sd.sls_prd_key = pr.product_number
LEFT JOIN gold.dim_customers cu ON sd.sls_cust_id = cu.customer_id;