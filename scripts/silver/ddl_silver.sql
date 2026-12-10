/*
===============================================================================
DDL Script: Create Silver Tables
===============================================================================
Script Purpose:
    Creates tables in the 'silver' schema, dropping existing tables
    if they already exist. Structure mirrors the bronze layer (no new
    data model), plus the technical column 'dwh_create_date'.
    Run this script to re-define the DDL structure of silver tables.

WARNING:
    DROP TABLE deletes the table and all its data.
===============================================================================
*/

-- ============ CRM ============
DROP TABLE IF EXISTS silver.crm_cust_info;
CREATE TABLE silver.crm_cust_info (
    cst_id              INT,
    cst_key             VARCHAR(50),
    cst_firstname       VARCHAR(50),
    cst_lastname        VARCHAR(50),
    cst_marital_status  VARCHAR(50),
    cst_gndr            VARCHAR(50),
    cst_create_date     DATE,
    dwh_create_date     TIMESTAMPTZ DEFAULT now()
);

DROP TABLE IF EXISTS silver.crm_prd_info;
CREATE TABLE silver.crm_prd_info (
    prd_id              INT,
    cat_id              VARCHAR(50),
    prd_key             VARCHAR(50),
    prd_nm              VARCHAR(50),
    prd_cost            INT,
    prd_line            VARCHAR(50),
    prd_start_dt        DATE,
    prd_end_dt          DATE,
    dwh_create_date     TIMESTAMPTZ DEFAULT now()
);

DROP TABLE IF EXISTS silver.crm_sales_details;
CREATE TABLE silver.crm_sales_details (
    sls_ord_num         VARCHAR(50),
    sls_prd_key         VARCHAR(50),
    sls_cust_id         INT,
    sls_order_dt        DATE,
    sls_ship_dt         DATE,
    sls_due_dt          DATE,
    sls_sales           INT,
    sls_quantity        INT,
    sls_price           INT,
    dwh_create_date     TIMESTAMPTZ DEFAULT now()
);

-- ============ ERP ============
DROP TABLE IF EXISTS silver.erp_cust_az12;
CREATE TABLE silver.erp_cust_az12 (
    cid                 VARCHAR(50),
    bdate               DATE,
    gen                 VARCHAR(50),
    dwh_create_date     TIMESTAMPTZ DEFAULT now()
);

DROP TABLE IF EXISTS silver.erp_loc_a101;
CREATE TABLE silver.erp_loc_a101 (
    cid                 VARCHAR(50),
    cntry               VARCHAR(50),
    dwh_create_date     TIMESTAMPTZ DEFAULT now()
);

DROP TABLE IF EXISTS silver.erp_px_cat_g1v2;
CREATE TABLE silver.erp_px_cat_g1v2 (
    id                  VARCHAR(50),
    cat                 VARCHAR(50),
    subcat              VARCHAR(50),
    maintenance         VARCHAR(50),
    dwh_create_date     TIMESTAMPTZ DEFAULT now()
);

-- ============ silver.dq_issues (DQ journal / quarantine) ============
-- Append-only journal of data quality decisions made by silver.load_silver():
--   REJECTED -> the bronze row is NOT in silver (quarantine)
--   REPAIRED -> the bronze row is in silver, but a value was corrected
-- record_data keeps the ORIGINAL bronze row as JSON.
-- NOT dropped on re-run (CREATE ... IF NOT EXISTS): the history must survive.
CREATE TABLE IF NOT EXISTS silver.dq_issues (
    issue_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    load_ts       TIMESTAMPTZ  NOT NULL,              -- one load = one load_ts
    source_table  VARCHAR(100) NOT NULL,
    rule_name     VARCHAR(100) NOT NULL,
    action        VARCHAR(10)  NOT NULL CHECK (action   IN ('REJECTED', 'REPAIRED')),
    severity      VARCHAR(10)  NOT NULL CHECK (severity IN ('ERROR', 'WARNING', 'INFO')),
    record_key    VARCHAR(200),                       -- business key of the bronze row
    record_data   JSONB,                              -- original bronze row
    details       TEXT
);

CREATE INDEX IF NOT EXISTS idx_dq_issues_load_ts ON silver.dq_issues (load_ts);