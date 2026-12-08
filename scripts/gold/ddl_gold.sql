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

-- ============ gold.dim_customers ============
DROP VIEW  IF EXISTS gold.dim_customers;   -- əvvəlki dərsdən view yaratmısınızsa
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