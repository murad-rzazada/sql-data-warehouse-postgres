/*
===============================================================================
Migration: add is_inferred to gold.dim_customers (run ONCE on an existing database)
===============================================================================
Purpose:
    Adds the inferred-member flag without dropping the table:
    existing rows, surrogate keys and SCD2 history stay as they are.
    ddl_gold.sql already contains the column for fresh installs.
===============================================================================
*/

ALTER TABLE gold.dim_customers
    ADD COLUMN IF NOT EXISTS is_inferred BOOLEAN NOT NULL DEFAULT false;

-- Check: all existing rows are real customers (expected: false | 18484)
SELECT is_inferred, COUNT(*) FROM gold.dim_customers GROUP BY is_inferred;