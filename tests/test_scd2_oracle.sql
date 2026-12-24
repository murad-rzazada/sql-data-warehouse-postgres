/*
===============================================================================
Test: SCD2 procedure load_dim_customers on Oracle
===============================================================================
Oracle version of tests/test_scd2.sql. Each step changes stg_customers (the
source), runs the procedure and checks the result; a failed check raises
ORA-20001 and stops the script.

    0. staging = copy of gold          -> 0 changed rows
    1. country + last_name change      -> old version closed, new version (SCD2),
                                          last_name overwritten in both (SCD1)
    2. second change on the same day   -> today's version updated, no 3rd version
    3. new customer                    -> one version from 1900-01-01
    4. inferred placeholder arrives    -> filled in place, same key, no new version
    5. inferred placeholder, CRM values -> placeholder no longer inferred
       equal to the placeholder ('n/a')    (regression test for the audit finding)
    6. run again without changes       -> 0 changed rows (idempotent)
    7. every staged customer has exactly one current version

Only DML, no COMMIT: everything is rolled back at the end
(DDL would commit implicitly in Oracle, so the test contains none).

Usage (after copy_gold_to_oracle and load_dim_customers.sql):
    docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' \
        < tests/test_scd2_oracle.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE ROLLBACK
SET SERVEROUTPUT ON
SET FEEDBACK OFF
SET LINESIZE 200
SET PAGESIZE 100
ALTER SESSION SET NLS_DATE_FORMAT = 'YYYY-MM-DD';
COLUMN last_name      FORMAT A10
COLUMN country        FORMAT A10
COLUMN marital_status FORMAT A8
COLUMN is_current     FORMAT A7
COLUMN is_inferred    FORMAT A8

PROMPT ===================== before: customer 11000 =====================
SELECT customer_key, customer_id, last_name, country, marital_status, valid_from, valid_to, is_current
FROM   dim_customers
WHERE  customer_id = 11000;

PROMPT ===================== 0) staging = copy: no changes expected =====================
DECLARE
    t0 TIMESTAMP WITH TIME ZONE := SYSTIMESTAMP;
    n  NUMBER;
BEGIN
    load_dim_customers;
    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  dwh_create_date >= t0 OR dwh_update_date >= t0;
    IF n <> 0 THEN
        RAISE_APPLICATION_ERROR(-20001, 'step 0: expected 0 changed rows, got ' || n);
    END IF;
    DBMS_OUTPUT.PUT_LINE('OK   step 0: 0 changed rows');
END;
/

PROMPT ===================== 1) country Australia -> Germany, last_name -> Yang-Test =====================
UPDATE stg_customers
SET    country = 'Germany', last_name = 'Yang-Test'
WHERE  customer_id = 11000;

EXEC load_dim_customers

SELECT customer_key, customer_id, last_name, country, marital_status, valid_from, valid_to, is_current
FROM   dim_customers
WHERE  customer_id = 11000
ORDER  BY valid_from;

DECLARE
    n NUMBER;
BEGIN
    SELECT COUNT(*) INTO n FROM dim_customers WHERE customer_id = 11000;
    IF n <> 2 THEN RAISE_APPLICATION_ERROR(-20001, 'step 1: expected 2 versions, got ' || n); END IF;

    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 11000 AND NOT is_current AND country = 'Australia'
    AND    valid_from = DATE '1900-01-01' AND valid_to = TRUNC(SYSDATE) - 1;
    IF n <> 1 THEN RAISE_APPLICATION_ERROR(-20001, 'step 1: old version not closed correctly'); END IF;

    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 11000 AND is_current AND country = 'Germany'
    AND    valid_from = TRUNC(SYSDATE) AND valid_to = DATE '9999-12-31';
    IF n <> 1 THEN RAISE_APPLICATION_ERROR(-20001, 'step 1: new version not opened correctly'); END IF;

    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 11000 AND last_name = 'Yang-Test';
    IF n <> 2 THEN RAISE_APPLICATION_ERROR(-20001, 'step 1: SCD1 last_name not in both versions'); END IF;

    DBMS_OUTPUT.PUT_LINE('OK   step 1: old version closed, new version opened, last_name in both');
END;
/

PROMPT ===================== 2) same day: Germany -> France =====================
UPDATE stg_customers SET country = 'France' WHERE customer_id = 11000;

EXEC load_dim_customers

SELECT customer_key, customer_id, last_name, country, marital_status, valid_from, valid_to, is_current
FROM   dim_customers
WHERE  customer_id = 11000
ORDER  BY valid_from;

DECLARE
    n NUMBER;
BEGIN
    SELECT COUNT(*) INTO n FROM dim_customers WHERE customer_id = 11000;
    IF n <> 2 THEN RAISE_APPLICATION_ERROR(-20001, 'step 2: expected still 2 versions, got ' || n); END IF;

    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 11000 AND is_current AND country = 'France' AND valid_from = TRUNC(SYSDATE);
    IF n <> 1 THEN RAISE_APPLICATION_ERROR(-20001, 'step 2: today''s version not updated'); END IF;

    DBMS_OUTPUT.PUT_LINE('OK   step 2: today''s version updated in place, no 3rd version');
END;
/

PROMPT ===================== 3) new customer 99999 =====================
INSERT INTO stg_customers (customer_id, customer_number, first_name, last_name, country,
                           marital_status, gender, birthdate, create_date)
VALUES (99999, 'AW00099999', 'Test', 'New', 'Spain', 'Single', 'Female',
        DATE '1990-05-01', DATE '2026-01-01');

EXEC load_dim_customers

DECLARE
    n NUMBER;
BEGIN
    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 99999 AND is_current AND NOT is_inferred
    AND    valid_from = DATE '1900-01-01' AND country = 'Spain';
    IF n <> 1 THEN RAISE_APPLICATION_ERROR(-20001, 'step 3: new customer not inserted correctly'); END IF;
    DBMS_OUTPUT.PUT_LINE('OK   step 3: new customer, one version from 1900-01-01');
END;
/

PROMPT ===================== 4) inferred customer 99998 arrives in the CRM =====================
DECLARE
    k_before NUMBER;
    n        NUMBER;
    k_after  NUMBER;
BEGIN
    -- placeholder created by a fact load before the customer existed in the CRM
    INSERT INTO dim_customers (customer_id, customer_number, first_name, last_name, country,
                               marital_status, gender, valid_from, is_inferred)
    VALUES (99998, 'n/a', 'n/a', 'n/a', 'n/a', 'n/a', 'n/a', DATE '1900-01-01', TRUE)
    RETURNING customer_key INTO k_before;

    INSERT INTO stg_customers (customer_id, customer_number, first_name, last_name, country,
                               marital_status, gender, birthdate, create_date)
    VALUES (99998, 'AW00099998', 'Late', 'Arrival', 'Canada', 'Married', 'Male',
            DATE '1985-03-10', DATE '2026-01-01');

    load_dim_customers;

    SELECT COUNT(*), MAX(customer_key) INTO n, k_after FROM dim_customers WHERE customer_id = 99998;
    IF n <> 1 OR k_after <> k_before THEN
        RAISE_APPLICATION_ERROR(-20001, 'step 4: expected 1 version with the same key');
    END IF;

    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 99998 AND is_current AND NOT is_inferred
    AND    country = 'Canada' AND last_name = 'Arrival';
    IF n <> 1 THEN RAISE_APPLICATION_ERROR(-20001, 'step 4: placeholder not filled'); END IF;

    DBMS_OUTPUT.PUT_LINE('OK   step 4: placeholder filled in place, key ' || k_after || ' kept');
END;
/

PROMPT ===================== 5) inferred customer 99997, country and marital status unknown in the CRM too =====================
DECLARE
    k_before NUMBER;
    n        NUMBER;
    k_after  NUMBER;
BEGIN
    -- placeholder: country and marital_status are 'n/a' ...
    INSERT INTO dim_customers (customer_id, customer_number, first_name, last_name, country,
                               marital_status, gender, valid_from, is_inferred)
    VALUES (99997, 'n/a', 'n/a', 'n/a', 'n/a', 'n/a', 'n/a', DATE '1900-01-01', TRUE)
    RETURNING customer_key INTO k_before;

    -- ... and the CRM does not know them either: the SCD2 columns do not change
    INSERT INTO stg_customers (customer_id, customer_number, first_name, last_name, country,
                               marital_status, gender, birthdate, create_date)
    VALUES (99997, 'AW00099997', 'Unknown', 'Origin', 'n/a', 'n/a', 'Female',
            DATE '1990-07-01', DATE '2026-01-01');

    load_dim_customers;

    SELECT COUNT(*), MAX(customer_key) INTO n, k_after FROM dim_customers WHERE customer_id = 99997;
    IF n <> 1 OR k_after <> k_before THEN
        RAISE_APPLICATION_ERROR(-20001, 'step 5: expected 1 version with the same key');
    END IF;

    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  customer_id = 99997 AND is_current AND NOT is_inferred AND last_name = 'Origin';
    IF n <> 1 THEN RAISE_APPLICATION_ERROR(-20001, 'step 5: placeholder still marked as inferred'); END IF;

    DBMS_OUTPUT.PUT_LINE('OK   step 5: placeholder with unchanged values is no longer inferred');
END;
/

PROMPT ===================== 6) run again without changes =====================
DECLARE
    t0 TIMESTAMP WITH TIME ZONE := SYSTIMESTAMP;
    n  NUMBER;
BEGIN
    load_dim_customers;
    SELECT COUNT(*) INTO n FROM dim_customers
    WHERE  dwh_create_date >= t0 OR dwh_update_date >= t0;
    IF n <> 0 THEN
        RAISE_APPLICATION_ERROR(-20001, 'step 6: expected 0 changed rows, got ' || n);
    END IF;
    DBMS_OUTPUT.PUT_LINE('OK   step 6: 0 changed rows (idempotent)');
END;
/

PROMPT ===================== 7) exactly one current version per staged customer =====================
DECLARE
    n NUMBER;
BEGIN
    SELECT COUNT(*) INTO n
    FROM   stg_customers s
    WHERE  (SELECT COUNT(*) FROM dim_customers d
            WHERE d.customer_id = s.customer_id AND d.is_current) <> 1;
    IF n <> 0 THEN
        RAISE_APPLICATION_ERROR(-20001, 'step 7: ' || n || ' customers without exactly one current version');
    END IF;
    DBMS_OUTPUT.PUT_LINE('OK   step 7: every staged customer has exactly one current version');
    DBMS_OUTPUT.PUT_LINE('All SCD2 checks passed');
END;
/

ROLLBACK;

PROMPT ===================== after ROLLBACK: customer 11000 =====================
SELECT customer_key, customer_id, last_name, country, marital_status, valid_from, valid_to, is_current
FROM   dim_customers
WHERE  customer_id = 11000;
EXIT
