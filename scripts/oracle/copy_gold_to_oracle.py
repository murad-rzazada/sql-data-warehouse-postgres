"""
Copy the gold layer from PostgreSQL to Oracle (full refresh).

Steps:
    1. Recreate the Oracle gold tables (scripts/oracle/ddl_gold_oracle.sql);
       fact_sales gets one partition per month found in the data.
    2. Copy dim_products, dim_customers, fact_sales in batches; surrogate keys
       are kept, so the fact keys still point to the same dimension rows.
       Fill stg_customers from silver: the source of the SCD2 procedure
       load_dim_customers (scripts/oracle/load_dim_customers.sql).
    3. Move the identity columns past the copied keys.
    4. Gather optimizer statistics (DBMS_STATS).

Settings (.env or environment):
    DWH_DSN              PostgreSQL connection string (source)
    ORACLE_DSN           host:port/service, e.g. localhost:1521/FREEPDB1
    ORACLE_APP_PASSWORD  password of the Oracle user "dwh"

Usage:
    pip install -r requirements-oracle.txt
    python -m scripts.oracle.copy_gold_to_oracle
"""
import logging
import os
import time
from datetime import date
from pathlib import Path

import oracledb
import psycopg

from scripts.config import get_dsn

DDL_FILE = Path(__file__).with_name("ddl_gold_oracle.sql")
BATCH_SIZE = 5000
ORACLE_USER = "dwh"

# Copy order matters: dimensions before the fact (foreign keys).
TABLES = {
    "dim_products": [
        "product_key", "product_id", "product_number", "product_name", "category_id",
        "category", "subcategory", "maintenance", "cost", "product_line", "start_date",
    ],
    "dim_customers": [
        "customer_key", "customer_id", "customer_number", "first_name", "last_name",
        "country", "marital_status", "gender", "birthdate", "create_date",
        "valid_from", "valid_to", "is_current", "is_inferred",
    ],
    "fact_sales": [
        "order_number", "product_key", "customer_key", "order_date", "shipping_date",
        "due_date", "sales_amount", "quantity", "price",
    ],
    "stg_customers": [
        "customer_id", "customer_number", "first_name", "last_name", "country",
        "marital_status", "gender", "birthdate", "create_date",
    ],
}

# Tables that are not copied from gold: read from this query instead.
# stg_customers = the integrated customers from silver (same as the temp
# table in gold.load_gold() on PostgreSQL).
SOURCES = {
    "stg_customers": """(
        SELECT ci.cst_id             AS customer_id,
               ci.cst_key            AS customer_number,
               ci.cst_firstname      AS first_name,
               ci.cst_lastname       AS last_name,
               la.cntry              AS country,
               ci.cst_marital_status AS marital_status,
               CASE WHEN ci.cst_gndr != 'n/a' THEN ci.cst_gndr
                    ELSE COALESCE(ca.gen, 'n/a')
               END                   AS gender,
               ca.bdate              AS birthdate,
               ci.cst_create_date    AS create_date
        FROM silver.crm_cust_info ci
        LEFT JOIN silver.erp_cust_az12 ca ON ci.cst_key = ca.cid
        LEFT JOIN silver.erp_loc_a101  la ON ci.cst_key = la.cid
    ) AS src""",
}
IDENTITY_COLUMNS = {"dim_products": "product_key", "dim_customers": "customer_key"}

# PostgreSQL type OIDs -> Oracle bind types (other types: let the driver decide)
PG_TO_ORACLE_TYPES = {
    1082: oracledb.DB_TYPE_DATE,      # date
    16: oracledb.DB_TYPE_BOOLEAN,     # boolean
}

logger = logging.getLogger("oracle_copy")


def month_partitions(pg: psycopg.Connection) -> str:
    """One range partition per month of order_date, plus p_unknown for NULL dates.

    Range partitioning puts a row into the first partition whose upper bound
    (VALUES LESS THAN) is greater than the key. NULL sorts above every date,
    so it falls into the MAXVALUE partition.
    """
    first, last = pg.execute(
        "SELECT date_trunc('month', MIN(order_date))::date,"
        "       date_trunc('month', MAX(order_date))::date FROM gold.fact_sales"
    ).fetchone()
    parts = []
    month = first
    while month <= last:
        upper = date(month.year + month.month // 12, month.month % 12 + 1, 1)
        parts.append(f"    PARTITION p_{month:%Y_%m} VALUES LESS THAN (DATE '{upper:%Y-%m-%d}')")
        month = upper
    parts.append("    PARTITION p_unknown VALUES LESS THAN (MAXVALUE)")
    return ",\n".join(parts)


def ddl_statements(ddl: str) -> list[str]:
    """Split the DDL text into statements: drop comments, split on ';'."""
    lines = []
    in_block_comment = False
    for line in ddl.splitlines():
        stripped = line.strip()
        if in_block_comment:
            in_block_comment = "*/" not in stripped
            continue
        if stripped.startswith("/*"):
            in_block_comment = "*/" not in stripped
            continue
        if stripped.startswith("--"):
            continue
        lines.append(line.split("--")[0])
    return [stmt.strip() for stmt in "\n".join(lines).split(";") if stmt.strip()]


def oracle_connect() -> oracledb.Connection:
    dsn = os.getenv("ORACLE_DSN")
    password = os.getenv("ORACLE_APP_PASSWORD")
    if not dsn or not password:
        raise RuntimeError("ORACLE_DSN / ORACLE_APP_PASSWORD not set: add them to .env")
    return oracledb.connect(user=ORACLE_USER, password=password, dsn=dsn)


def copy_table(pg: psycopg.Connection, ora: oracledb.Connection, table: str, columns: list[str]) -> int:
    """Stream one table (gold, or a SOURCES query) from PostgreSQL into Oracle in batches."""
    col_list = ", ".join(columns)
    binds = ", ".join(f":{i}" for i in range(1, len(columns) + 1))
    insert_sql = f"INSERT INTO {table} ({col_list}) VALUES ({binds})"

    rows = 0
    with pg.cursor(name=f"read_{table}") as src, ora.cursor() as dst:   # server-side cursor
        src.execute(f"SELECT {col_list} FROM {SOURCES.get(table, f'gold.{table}')}")
        while batch := src.fetchmany(BATCH_SIZE):
            if rows == 0:
                # Declare bind types from the PostgreSQL column types instead of
                # letting the driver guess them from the values (a NULL in the
                # first row makes it guess VARCHAR for a DATE column).
                dst.setinputsizes(*[PG_TO_ORACLE_TYPES.get(col.type_code) for col in src.description])
            dst.executemany(insert_sql, batch)
            rows += len(batch)
    ora.commit()
    return rows


def main() -> None:
    get_dsn()                                   # loads .env and checks DWH_DSN
    start = time.time()
    logger.info("Oracle copy started")

    with psycopg.connect(get_dsn()) as pg, oracle_connect() as ora:
        partitions = month_partitions(pg)
        ddl = DDL_FILE.read_text(encoding="utf-8").replace("{partitions}", partitions)
        with ora.cursor() as cur:
            for stmt in ddl_statements(ddl):
                cur.execute(stmt)
        logger.info("Oracle gold tables recreated (fact_sales: %d partitions)", partitions.count("PARTITION"))

        for table, columns in TABLES.items():
            t0 = time.time()
            rows = copy_table(pg, ora, table, columns)
            logger.info("%-15s %7d rows  %.1f s", table, rows, time.time() - t0)

        with ora.cursor() as cur:
            for table, column in IDENTITY_COLUMNS.items():
                # next generated key = max(copied key) + 1
                cur.execute(
                    f"ALTER TABLE {table} MODIFY {column} "
                    "GENERATED BY DEFAULT ON NULL AS IDENTITY (START WITH LIMIT VALUE)"
                )
            cur.callproc("DBMS_STATS.GATHER_SCHEMA_STATS", [ORACLE_USER.upper()])
        logger.info("Identity columns moved, statistics gathered")

    logger.info("Oracle copy finished: %.1f s", time.time() - start)


if __name__ == "__main__":
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s | %(levelname)-8s | %(message)s",
    )
    main()
