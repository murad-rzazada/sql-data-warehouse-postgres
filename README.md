# SQL Data Warehouse on PostgreSQL

Modern data warehouse built with the **Medallion architecture** (bronze → silver → gold) on **PostgreSQL (Neon)**.

Adapted from the [Data with Baraa SQL Data Warehouse Project](https://github.com/DataWithBaraa/sql-data-warehouse-project), originally built on SQL Server. All scripts are rewritten for PostgreSQL.

## Architecture
![Data Architecture](docs/data_architecture.png)

## Data model (gold)
Star schema: `fact_sales` + `dim_customers`, `dim_products` (1:N, physical FK constraints); hybrid SCD2 on `dim_customers`.
![Data Model](docs/data_model.png)

Column descriptions: [Data Catalog](docs/data_catalog.md)

## Data Flow
![Data Flow](docs/data_flow.png)

## Data Integration
![Data Integration](docs/data_integration.png)

## Sources
| System | Files |
|---|---|
| CRM | `cust_info`, `prd_info`, `sales_details` |
| ERP | `CUST_AZ12`, `LOC_A101`, `PX_CAT_G1V2` |

## Project structure
- `datasets/` – source CSV files (CRM, ERP)
- `docs/` – architecture and data model diagrams, data catalog
- `scripts/` – SQL scripts (bronze, silver, gold)
- `tests/` – data quality checks, SCD2 test, reconciliation
- `run_pipeline.py` – runs the full pipeline (bronze → silver → gold)

## How to run
0. Python 3.11+: `python -m venv .venv`, activate it, then `pip install -r requirements.txt`
1. Create the database and schemas: `scripts/init_database.sql`
2. Create tables: `scripts/bronze/ddl_bronze.sql`, `scripts/silver/ddl_silver.sql`, `scripts/gold/ddl_gold.sql`
3. Create procedures: `scripts/silver/proc_load_silver.sql`, `scripts/gold/proc_load_gold.sql`
4. Add `NEON_DWH_DSN` to `.env`, then run the full pipeline:
   `python run_pipeline.py` (bronze → silver → gold)
5. Validate: `tests/quality_checks_silver.sql`, `tests/quality_checks_gold.sql`, `tests/reconciliation_baraa.sql`
6. Scenario tests (run inside `BEGIN … ROLLBACK`, data stays unchanged): `tests/test_scd2.sql`, `tests/test_late_arriving.sql`

`scripts/*/migrate_*.sql` are one-time upgrades for an existing installation; a fresh install via the DDL scripts already includes them.

## Status
- ✅ Bronze, silver and gold layers complete.
- ✅ Validated against the original SQL Server output: row counts, totals and date ranges match 1:1 (`tests/reconciliation_baraa.sql`).
- ✅ Hybrid SCD on `dim_customers`: SCD2 for `country`, `marital_status`, SCD1 for the rest (`tests/test_scd2.sql`).
- ✅ Late-arriving customers: inferred members, filled in place when the customer arrives (`tests/test_late_arriving.sql`).
- ✅ Data quality journal `silver.dq_issues`: rejected (quarantine) and repaired rows with the original bronze row as JSON; reconciliation bronze = silver + rejected.
- 🔜 Planned: Guest member (`-1`) for anonymous sales + `NOT NULL` on `fact_sales.customer_key`; `dim_date`.

## Run locally with Docker
```bash
cp .env.example .env          # set your own password in .env
docker compose up -d          # PostgreSQL 17 in a container
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

# create schemas, tables and procedures
docker exec -i dwh-postgres psql -U dwh -d datawarehouse -c "CREATE SCHEMA IF NOT EXISTS bronze; CREATE SCHEMA IF NOT EXISTS silver; CREATE SCHEMA IF NOT EXISTS gold;"
for f in scripts/bronze/ddl_bronze.sql scripts/silver/ddl_silver.sql scripts/silver/proc_load_silver.sql scripts/gold/ddl_gold.sql scripts/gold/proc_load_gold.sql; do
  docker exec -i dwh-postgres psql -U dwh -d datawarehouse -v ON_ERROR_STOP=1 < "$f"
done

python run_pipeline.py        # bronze -> silver -> gold
```

## About me
**Murad Rzazada** – BI developer (SQL, Oracle) moving into data engineering.
Building end-to-end data pipelines with Python, PostgreSQL and cloud tools.

[LinkedIn](https://www.linkedin.com/in/murad-rzazada-694422225/) · [GitHub](https://github.com/murad-rzazada)

## License & credits
Released under the [MIT License](LICENSE).
Based on the [SQL Data Warehouse Project](https://github.com/DataWithBaraa/sql-data-warehouse-project) by Baraa Khatib Salkini (MIT); the source datasets are from that project.