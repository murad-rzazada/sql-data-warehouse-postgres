/*
===============================================================================
Procedure: load_dim_customers (stg_customers -> dim_customers, hybrid SCD)
===============================================================================
Oracle version of the dim_customers part of gold.load_gold() (PostgreSQL):
    SCD2 (history kept):  country, marital_status
    SCD1 (overwritten in all versions): customer_number, first_name, last_name,
                                        gender, birthdate, create_date
    Inferred members (is_inferred): filled in place, no new version
    Second change on the same day: today's version is updated, no new version

Three statements, in this order:
    1. MERGE  SCD1: overwrite corrections in all versions of the customer
    2. MERGE  SCD2: close the current version (or fill it in place)
    3. INSERT new customers and new versions of changed customers
       (closing before inserting keeps "one current version" valid)

PostgreSQL -> Oracle differences:
    IS DISTINCT FROM          -> DECODE(a, b, 0, 1) = 1 (DECODE treats two NULLs as equal)
    several WHEN MATCHED      -> one WHEN MATCHED, the branches become CASE expressions
    ON ... AND tgt.is_current -> ON the surrogate key: a column used in ON
                                 cannot be updated (ORA-38104)
    CURRENT_DATE              -> TRUNC(SYSDATE) (Oracle CURRENT_DATE has a time part)
    GET DIAGNOSTICS           -> SQL%ROWCOUNT

The procedure does not COMMIT: the caller owns the transaction
(an ETL job commits, the test rolls back).

Usage:
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < scripts/oracle/load_dim_customers.sql
    then:  EXEC load_dim_customers;  COMMIT;
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE

CREATE OR REPLACE PROCEDURE load_dim_customers AS
    v_today CONSTANT DATE := TRUNC(SYSDATE);
    v_start TIMESTAMP WITH TIME ZONE := SYSTIMESTAMP;
BEGIN
    -- 1) SCD1: corrections are applied to ALL versions of the customer.
    --    One source row may match several target rows (one per version): allowed.
    MERGE INTO dim_customers tgt
    USING stg_customers src
    ON (tgt.customer_id = src.customer_id)
    WHEN MATCHED THEN UPDATE SET
        tgt.customer_number = src.customer_number,
        tgt.first_name      = src.first_name,
        tgt.last_name       = src.last_name,
        tgt.gender          = src.gender,
        tgt.birthdate       = src.birthdate,
        tgt.create_date     = src.create_date,
        tgt.dwh_update_date = SYSTIMESTAMP
    WHERE DECODE(tgt.customer_number, src.customer_number, 0, 1)
        + DECODE(tgt.first_name,      src.first_name,      0, 1)
        + DECODE(tgt.last_name,       src.last_name,       0, 1)
        + DECODE(tgt.gender,          src.gender,          0, 1)
        + DECODE(tgt.birthdate,       src.birthdate,       0, 1)
        + DECODE(tgt.create_date,     src.create_date,     0, 1) > 0;
    DBMS_OUTPUT.PUT_LINE('>> SCD1 updated rows:          ' || SQL%ROWCOUNT);

    -- 2) SCD2: current versions whose country or marital status changed,
    --    and every inferred placeholder (even if both values are unchanged,
    --    e.g. 'n/a' in the placeholder and 'n/a' in the CRM).
    --    The source already holds the current version's surrogate key, so ON
    --    does not need is_current (which is updated here: ORA-38104).
    --      inferred placeholder     -> fill in place, stays current
    --      version opened today     -> update in place, stays current
    --      otherwise                -> close it (valid_to = yesterday)
    MERGE INTO dim_customers tgt
    USING (
        SELECT cur.customer_key, src.country, src.marital_status
        FROM   stg_customers src
        JOIN   dim_customers cur
               ON cur.customer_id = src.customer_id AND cur.is_current
        WHERE  cur.is_inferred
           OR  DECODE(cur.country,        src.country,        0, 1)
             + DECODE(cur.marital_status, src.marital_status, 0, 1) > 0
    ) src
    ON (tgt.customer_key = src.customer_key)
    WHEN MATCHED THEN UPDATE SET
        tgt.country         = CASE WHEN tgt.is_inferred OR tgt.valid_from = v_today
                                   THEN src.country ELSE tgt.country END,
        tgt.marital_status  = CASE WHEN tgt.is_inferred OR tgt.valid_from = v_today
                                   THEN src.marital_status ELSE tgt.marital_status END,
        tgt.valid_to        = CASE WHEN tgt.is_inferred OR tgt.valid_from = v_today
                                   THEN tgt.valid_to ELSE v_today - 1 END,
        tgt.is_current      = CASE WHEN tgt.is_inferred OR tgt.valid_from = v_today
                                   THEN TRUE ELSE FALSE END,
        tgt.is_inferred     = FALSE,
        tgt.dwh_update_date = SYSTIMESTAMP;
    DBMS_OUTPUT.PUT_LINE('>> SCD2 closed / filled rows:  ' || SQL%ROWCOUNT);

    -- 3) Customers without a current version: brand-new customers and the
    --    customers closed in step 2. The first version covers all history
    --    (1900-01-01), a later version starts today.
    INSERT INTO dim_customers (
        customer_id, customer_number, first_name, last_name, country,
        marital_status, gender, birthdate, create_date,
        valid_from, valid_to, is_current, is_inferred)
    SELECT src.customer_id, src.customer_number, src.first_name, src.last_name, src.country,
           src.marital_status, src.gender, src.birthdate, src.create_date,
           CASE WHEN EXISTS (SELECT 1 FROM dim_customers h WHERE h.customer_id = src.customer_id)
                THEN v_today
                ELSE DATE '1900-01-01'
           END,
           DATE '9999-12-31', TRUE, FALSE
    FROM   stg_customers src
    WHERE  NOT EXISTS (SELECT 1 FROM dim_customers cur
                       WHERE  cur.customer_id = src.customer_id AND cur.is_current);
    DBMS_OUTPUT.PUT_LINE('>> New versions inserted:      ' || SQL%ROWCOUNT);

    DBMS_OUTPUT.PUT_LINE('>> load_dim_customers: '
        || ROUND(EXTRACT(SECOND FROM SYSTIMESTAMP - v_start), 2) || ' s (not committed)');
END load_dim_customers;
/

SHOW ERRORS
EXIT
