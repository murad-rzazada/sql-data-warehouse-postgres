"""
===============================================================================
Load Bronze Layer (Source CSV -> Bronze)
===============================================================================
Purpose:
    Loads the 6 source CSV files into the 'bronze' schema (full load).
    For each table: TRUNCATE + COPY in ONE transaction, so a failed load
    leaves the previous data in place.

    PostgreSQL equivalent of Baraa's 'bronze.load_bronze' stored procedure.
    BULK INSERT cannot be used: Neon runs in the cloud and cannot read local
    files, so Python streams each file with COPY ... FROM STDIN.

Usage:
    .venv/Scripts/python.exe scripts/bronze/load_bronze.py
===============================================================================
"""
import logging
import os
import time
from pathlib import Path

import psycopg
from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parents[2]      # dwh-baraa/
DATASETS = PROJECT_ROOT / "datasets"

# (bronze cədvəli, CSV faylı)
SOURCES = [
    ("bronze.crm_cust_info",     DATASETS / "source_crm" / "cust_info.csv"),
    ("bronze.crm_prd_info",      DATASETS / "source_crm" / "prd_info.csv"),
    ("bronze.crm_sales_details", DATASETS / "source_crm" / "sales_details.csv"),
    ("bronze.erp_cust_az12",     DATASETS / "source_erp" / "CUST_AZ12.csv"),
    ("bronze.erp_loc_a101",      DATASETS / "source_erp" / "LOC_A101.csv"),
    ("bronze.erp_px_cat_g1v2",   DATASETS / "source_erp" / "PX_CAT_G1V2.csv"),
]

logging.basicConfig(level=logging.INFO,
                    format="%(asctime)s | %(levelname)-8s | %(message)s")
logger = logging.getLogger(__name__)


def count_file_rows(path):
    """Fayldakı data sətirləri (başlıqsız)."""
    with open(path, encoding="utf-8") as f:
        return sum(1 for line in f if line.strip()) - 1


def load_table(conn, table, path):
    t0 = time.time()
    with conn.transaction():                              # TRUNCATE + COPY birlikdə
        with conn.cursor() as cur:
            cur.execute(f"TRUNCATE TABLE {table}")
            with cur.copy(f"COPY {table} FROM STDIN WITH (FORMAT csv, HEADER true)") as copy:
                with open(path, "rb") as f:
                    while chunk := f.read(1024 * 1024):  # 1 MB hissələrlə
                        copy.write(chunk)
            cur.execute(f"SELECT COUNT(*) FROM {table}")
            db_rows = cur.fetchone()[0]

    file_rows = count_file_rows(path)
    status = "OK" if db_rows == file_rows else "MISMATCH"
    logger.info("%-26s %7s sətir (faylda %7s) %-8s %.1f san",
                table, db_rows, file_rows, status, time.time() - t0)
    if status == "MISMATCH":
        logger.warning("%s: cədvəl ilə fayl arasında fərq var", table)


def main():
    load_dotenv(PROJECT_ROOT / ".env")
    dsn = os.getenv("NEON_DWH_DSN")
    if not dsn:
        raise RuntimeError("NEON_DWH_DSN .env-də tapılmadı")

    start = time.time()
    logger.info("Bronze yüklənməsi başladı")
    try:
        with psycopg.connect(dsn) as conn:
            current_source = None
            for table, path in SOURCES:
                source = table.split(".")[1].split("_")[0].upper()  # bronze.crm_cust_info → CRM
                if source != current_source:
                    logger.info("------ Loading %s tables ------", source)
                    current_source = source
                load_table(conn, table, path)
    except Exception:
        logger.exception("Bronze yüklənməsi uğursuz oldu")
        raise
    logger.info("Bronze yüklənməsi bitdi: %.1f saniyə", time.time() - start)


if __name__ == "__main__":
    main()