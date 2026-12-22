/*
===============================================================================
Lab setup (run once, as SYSDBA): let the DWH user read execution plans
===============================================================================
DBMS_XPLAN.DISPLAY_CURSOR reads V$SQL, V$SQL_PLAN and
V$SQL_PLAN_STATISTICS_ALL. The app user created by the container cannot read
them, so the PDB administrator grants the read-only catalog role.

Usage (OS authentication inside the container, no password):
    docker exec -i dwh-oracle sqlplus -s / as sysdba < scripts/oracle/lab/00_grants_sysdba.sql
===============================================================================
*/
WHENEVER SQLERROR EXIT FAILURE
ALTER SESSION SET CONTAINER = FREEPDB1;
GRANT SELECT_CATALOG_ROLE TO dwh;
EXIT
