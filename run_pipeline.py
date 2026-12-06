"""
===============================================================================
Run Pipeline: Bronze -> Silver
===============================================================================
Purpose:
    Runs the full load in the correct order and stops at the first failure:
        1. bronze: CSV files -> bronze tables (Python + COPY)
        2. silver: CALL silver.load_silver() (PL/pgSQL)
    The procedure's RAISE NOTICE messages are forwarded to Python logging,
    so both layers log in the same format and place.

Usage:
    python run_pipeline.py
===============================================================================
"""
import logging
import os
import time
from pathlib import Path

import psycopg
from dotenv import load_dotenv

from scripts.bronze.load_bronze import main as load_bronze   # logging.basicConfig da buradan gəlir

PROJECT_ROOT = Path(__file__).resolve().parent
logger = logging.getLogger("pipeline")


def load_silver():
    load_dotenv(PROJECT_ROOT / ".env")
    start = time.time()
    logger.info("Silver yüklənməsi başladı")
    with psycopg.connect(os.environ["NEON_DWH_DSN"]) as conn:
        # Procedure-un RAISE NOTICE mesajlarını logger-ə ötür
        conn.add_notice_handler(lambda diag: logger.info("[silver] %s", diag.message_primary))
        conn.execute("CALL silver.load_silver()")
    logger.info("Silver yüklənməsi bitdi: %.1f saniyə", time.time() - start)


def main():
    start = time.time()
    logger.info("=========== Pipeline başladı ===========")
    try:
        load_bronze()
        load_silver()
    except Exception:
        logger.error("Pipeline dayandı: yuxarıdakı xətaya baxın")
        raise                                    # exit code 1
    logger.info("=========== Pipeline bitdi: %.1f saniyə ===========", time.time() - start)


if __name__ == "__main__":
    main()