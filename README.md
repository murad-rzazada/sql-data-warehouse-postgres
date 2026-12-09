# SQL Data Warehouse on PostgreSQL

Modern data warehouse built with the **Medallion architecture** (bronze → silver → gold) on **PostgreSQL (Neon)**.

Adapted from the [Data with Baraa SQL Data Warehouse Project](https://github.com/DataWithBaraa/sql-data-warehouse-project), originally built on SQL Server. All scripts are rewritten for PostgreSQL.

## Architecture
![Data Architecture](docs/data_architecture.png)

## Data model (gold)
Star schema: `fact_sales` + `dim_customers`, `dim_products` (1:N, physical FK constraints).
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
- `docs/` – architecture and data model diagrams
- `scripts/` – SQL scripts (bronze, silver, gold)
- `tests/` – data quality checks


## Status
- [x] Requirements analysis
- [x] Data architecture design
- [x] Project initialization: Git repo, structure, datasets
- [x] Naming conventions
- [x] Bronze layer
- [x] Silver layer
- [ ] Gold layer
- [ ] Documentation: data catalog, data flow