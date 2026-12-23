# SQL Data Warehouse on PostgreSQL

[![CI](https://github.com/murad-rzazada/sql-data-warehouse-postgres/actions/workflows/ci.yml/badge.svg)](https://github.com/murad-rzazada/sql-data-warehouse-postgres/actions/workflows/ci.yml)

Modern data warehouse built with the **Medallion architecture** (bronze → silver → gold) on **PostgreSQL 17**. Runs locally in **Docker** with one command; also runs on any PostgreSQL (e.g. Neon).

Adapted from the [Data with Baraa SQL Data Warehouse Project](https://github.com/DataWithBaraa/sql-data-warehouse-project), originally built on SQL Server. All scripts are rewritten for PostgreSQL.

## Prerequisites
- Docker Engine with the Compose plugin (`docker compose version`)
- Git
- Optional: Python 3.11+ to run the pipeline without Docker
- Windows: [WSL2 + Docker Engine setup](docs/setup_wsl_docker.md)

## Quick start (Docker)
```bash
cp .env.example .env                 # set your own password in .env
docker compose up -d                 # PostgreSQL 17; on first start it creates schemas, tables and procedures
docker compose run --rm pipeline     # builds the pipeline image on first run, then bronze -> silver -> gold
```
Without Docker for the pipeline (local Python):
`python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt && python run_pipeline.py`

Run the automated checks against the container (fails if any check fails):
```bash
docker exec -i dwh-postgres psql -U dwh -d datawarehouse -v ON_ERROR_STOP=1 < tests/ci_checks.sql
```
Full run in one command (database → pipeline → checks), with a log file in `logs/`:
```bash
scripts/run.sh
```

### Scheduled run (cron)
Run every day at 06:30 (`crontab -e`, one line; use the absolute path):
```
30 6 * * * /home/<user>/projects/sql-data-warehouse-postgres/scripts/run.sh >/dev/null 2>&1
```
The script finds the project by itself, keeps only one run at a time (`flock`),
writes `logs/pipeline_<date>_<time>.log` and deletes logs older than 14 days.
On WSL, cron runs only while WSL is running.

### Oracle copy of the gold layer (optional)
The gold layer can be copied to **Oracle Database Free** (23ai/26ai) for comparison and tuning work.
Oracle runs only with the `oracle` Compose profile, so the normal stack, `run.sh` and CI do not start it.
```bash
docker compose --profile oracle up -d oracle        # first start: ~1 min (DATABASE IS READY TO USE!)
pip install -r requirements-oracle.txt              # python-oracledb (thin mode, no Oracle Client needed)
python -m scripts.oracle.copy_gold_to_oracle        # PostgreSQL gold -> Oracle (full refresh)
docker exec -i dwh-oracle bash -c 'sqlplus -s "$APP_USER/$APP_USER_PASSWORD@FREEPDB1"' < tests/reconciliation_oracle.sql
```
- Connection: `localhost:1521`, service `FREEPDB1`, user `dwh` (password: `ORACLE_APP_PASSWORD` in `.env`).
- Tuning lab: seven experiments on a 3-million-row partitioned copy of the fact table (statistics, index design, pruning, star transformation, partition maintenance). Scripts in `scripts/oracle/lab/`, results in [docs/oracle_tuning_lab.md](docs/oracle_tuning_lab.md).
- `fact_sales` is range-partitioned by month; the copy script creates one partition per month in the data.
  Interval partitioning is not used because it cannot store a `NULL` partition key (19 orders have no date);
  they go to the `p_unknown` (`MAXVALUE`) partition, which the reconciliation checks.
- Reconciliation: the same 10 metrics as the original project plus 2 partition checks (`all 12 checks match`).
- SCD2 in PL/SQL: `scripts/oracle/load_dim_customers.sql` creates the procedure `load_dim_customers`
  (staging table `stg_customers` -> `dim_customers`: SCD1 `MERGE`, SCD2 `MERGE`, `INSERT` of new versions).
  `tests/test_scd2_oracle.sql` checks every branch (change, same-day change, new customer, inferred member, rerun) and rolls back.

Rebuild the database from scratch: `docker compose down -v && docker compose up -d`
(the volume is deleted; schemas and tables are recreated by `docker/initdb/01_init.sh`).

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
- `docker/initdb/` – database initialization on first container start
- `docker-compose.yml` – local PostgreSQL 17 with a named volume and a healthcheck
- `Dockerfile` – pipeline image (Python 3.14-slim, non-root user)
- `docs/` – architecture and data model diagrams, data catalog
- `scripts/` – SQL scripts (bronze, silver, gold) and `config.py` (connection settings)
- `tests/` – data quality checks, SCD2 test, reconciliation
- `run_pipeline.py` – runs the full pipeline (bronze → silver → gold)

## Manual setup (without Docker, e.g. Neon)
0. Python 3.11+: `python -m venv .venv`, activate it, then `pip install -r requirements.txt`
1. Create the database and schemas: `scripts/init_database.sql`
2. Create tables: `scripts/bronze/ddl_bronze.sql`, `scripts/silver/ddl_silver.sql`, `scripts/gold/ddl_gold.sql`
3. Create procedures: `scripts/silver/proc_load_silver.sql`, `scripts/gold/proc_load_gold.sql`
4. Add `DWH_DSN` to `.env`, then run the full pipeline:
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
- ✅ Docker: PostgreSQL in a container with automatic initialization; the pipeline runs in its own image (`docker compose run --rm pipeline`).
- ✅ CI with GitHub Actions: every pull request builds the warehouse from scratch, runs the pipeline twice and fails on any of 25 automated checks (`tests/ci_checks.sql`).
- 🟡 GitLab CI (`.gitlab-ci.yml`): the same checks on a self-hosted runner (gitlab-runner in Docker, docker executor, Docker-in-Docker; CI-only compose override in `docker-compose.ci.yml`). The runner is registered and online; pipelines on GitLab.com wait for account identity verification.
- ✅ Scheduling: `scripts/run.sh` runs database → pipeline → checks with logs; scheduled with cron.
- ✅ Oracle: gold layer copied to Oracle Database Free with monthly range partitions; reconciled 1:1 (`tests/reconciliation_oracle.sql`).
- ✅ Oracle tuning lab: 7 experiments with execution plans and measured results ([docs/oracle_tuning_lab.md](docs/oracle_tuning_lab.md)).
- ✅ Oracle SCD2: the hybrid SCD load of `dim_customers` rewritten as a PL/SQL procedure, with a self-checking test.
- 🔜 Planned: Guest member (`-1`) + `NOT NULL` on `fact_sales.customer_key`; `dim_date`.

## About me
**Murad Rzazada** – BI developer (SQL, Oracle) moving into data engineering.
Building end-to-end data pipelines with Python, PostgreSQL and Docker.

[LinkedIn](https://www.linkedin.com/in/murad-rzazada-694422225/) · [GitHub](https://github.com/murad-rzazada)

## License & credits
Released under the [MIT License](LICENSE).
Based on the [SQL Data Warehouse Project](https://github.com/DataWithBaraa/sql-data-warehouse-project) by Baraa Khatib Salkini (MIT); the source datasets are from that project.