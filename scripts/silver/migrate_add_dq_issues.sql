/*
===============================================================================
Migration: create silver.dq_issues (run ONCE on an existing database)
===============================================================================
Purpose:
    Creates the DQ journal without touching the existing silver tables.
    After this, re-create the procedure (proc_load_silver.sql) and run the pipeline.
===============================================================================
*/

CREATE TABLE IF NOT EXISTS silver.dq_issues (
    issue_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    load_ts       TIMESTAMPTZ  NOT NULL,
    source_table  VARCHAR(100) NOT NULL,
    rule_name     VARCHAR(100) NOT NULL,
    action        VARCHAR(10)  NOT NULL CHECK (action   IN ('REJECTED', 'REPAIRED')),
    severity      VARCHAR(10)  NOT NULL CHECK (severity IN ('ERROR', 'WARNING', 'INFO')),
    record_key    VARCHAR(200),
    record_data   JSONB,
    details       TEXT
);

CREATE INDEX IF NOT EXISTS idx_dq_issues_load_ts ON silver.dq_issues (load_ts);

-- Check: the table exists and is empty (expected: 0)
SELECT COUNT(*) FROM silver.dq_issues;