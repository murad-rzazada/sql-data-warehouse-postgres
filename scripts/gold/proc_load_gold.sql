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