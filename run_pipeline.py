"""
Run the full pipeline: bronze -> silver -> gold.

Usage:
    .venv/Scripts/python.exe run_pipeline.py
"""
import logging
import os
import time
from pathlib import Path

import psycopg
from dotenv import load_dotenv

from scripts.bronze.load_bronze import main as load_bronze

PROJECT_ROOT = Path(__file__).resolve().parent
logger = logging.getLogger("pipeline")


def call_procedure(layer: str, procedure: str) -> None:
    """Call a layer's stored procedure and forward its RAISE NOTICE messages to the log."""
    load_dotenv(PROJECT_ROOT / ".env")
    start = time.time()
    logger.info("%s yüklənməsi başladı", layer.capitalize())
    with psycopg.connect(os.environ["NEON_DWH_DSN"]) as conn:
        conn.add_notice_handler(
            lambda diag: logger.info("[%s] %s", layer, diag.message_primary)
        )
        conn.execute(f"CALL {procedure}()")
    logger.info("%s yüklənməsi bitdi: %.1f saniyə", layer.capitalize(), time.time() - start)


def main() -> None:
    start = time.time()
    logger.info("=========== Pipeline başladı ===========")
    try:
        load_bronze()                                   # CSV -> bronze (Python + COPY)
        call_procedure("silver", "silver.load_silver")  # bronze -> silver (cleansing)
        call_procedure("gold", "gold.load_gold")        # silver -> gold (star schema)
    except Exception:
        logger.error("Pipeline dayandı: xəta yuxarıdadır")
        raise
    logger.info("=========== Pipeline bitdi: %.1f saniyə ===========", time.time() - start)


if __name__ == "__main__":
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s | %(levelname)-8s | %(message)s",
    )
    main()