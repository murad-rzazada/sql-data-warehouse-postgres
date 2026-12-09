/*
===============================================================================
DDL Script: Create Gold Tables
===============================================================================
Script Purpose:
    Creates the star schema tables in the 'gold' schema.
    Dimensions use an IDENTITY surrogate key (assigned once, never changes)
    and a UNIQUE business key used by MERGE.

WARNING:
    DROP TABLE deletes the table and all its data, including surrogate keys.
    Facts referencing the dimension must be reloaded afterwards.
===============================================================================
*/

-- Fact dimension-lara istinad edir (FK), ona görə ilk o silinir
DROP TABLE IF EXISTS gold.fact_sales;

-- ============ gold.dim_customers ============
DROP TABLE IF EXISTS gold.dim_customers;

CREATE TABLE gold.dim_customers (
    customer_key      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,   -- surrogate key
    customer_id       INT NOT NULL UNIQUE,                            -- business key
    customer_number   VARCHAR(50),
    first_name        VARCHAR(50),
    last_name         VARCHAR(50),
    country           VARCHAR(50),
    marital_status    VARCHAR(50),
    gender            VARCHAR(50),
    birthdate         DATE,
    create_date       DATE,
    dwh_create_date   TIMESTAMPTZ DEFAULT now(),   -- sətir ilk dəfə nə vaxt əlavə olunub
    dwh_update_date   TIMESTAMPTZ                  -- sonuncu dəfə nə vaxt yenilənib
);

-- ============ gold.dim_products ============
DROP TABLE IF EXISTS gold.dim_products;

CREATE TABLE gold.dim_products (
    product_key       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,   -- surrogate key
    product_id        INT,                                            -- version id (changes)
    product_number    VARCHAR(50) NOT NULL UNIQUE,                    -- business key
    product_name      VARCHAR(50),
    category_id       VARCHAR(50),
    category          VARCHAR(50),
    subcategory       VARCHAR(50),
    maintenance       VARCHAR(50),
    cost              INT,
    product_line      VARCHAR(50),
    start_date        DATE,
    dwh_create_date   TIMESTAMPTZ DEFAULT now(),
    dwh_update_date   TIMESTAMPTZ
);

-- ============ gold.fact_sales ============
-- Grain: bir sifarişdə bir məhsul (order_number + product_key)
CREATE TABLE gold.fact_sales (
    order_number     VARCHAR(50) NOT NULL,
    product_key      INT REFERENCES gold.dim_products  (product_key),
    customer_key     INT REFERENCES gold.dim_customers (customer_key),
    order_date       DATE,
    shipping_date    DATE,
    due_date         DATE,
    sales_amount     INT,
    quantity         INT,
    price            INT,
    dwh_create_date  TIMESTAMPTZ DEFAULT now(),
    CONSTRAINT uq_fact_sales_grain UNIQUE (order_number, product_key)
);

-- PostgreSQL FK sütunlarına avtomatik indeks yaratmır (Oracle da yaratmır)
CREATE INDEX idx_fact_sales_product_key  ON gold.fact_sales (product_key);
CREATE INDEX idx_fact_sales_customer_key ON gold.fact_sales (customer_key);