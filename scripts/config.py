"""Shared settings for the pipeline."""
import os
from pathlib import Path

from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parents[1]  # dwh-baraa/


def get_dsn() -> str:
    """Return the warehouse connection string.

    An environment variable wins over .env, so the same code works on a laptop
    (.env) and in a container (docker-compose environment).
    """
    load_dotenv(PROJECT_ROOT / ".env")
    dsn = os.getenv("DWH_DSN")
    if not dsn:
        raise RuntimeError("DWH_DSN not set: add it to .env or the environment")
    return dsn