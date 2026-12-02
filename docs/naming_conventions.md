# Naming Conventions

## General principles
- **snake_case**: lowercase letters, words separated by underscores.
- **Language**: English.
- **No reserved words** as object names (`table`, `user`, `order`, ...).

## Schemas
`bronze`, `silver`, `gold`

## Table names
| Layer | Pattern | Example |
|---|---|---|
| Bronze | `<sourcesystem>_<entity>` (source table name unchanged) | `bronze.crm_cust_info` |
| Silver | Same as bronze | `silver.crm_cust_info` |
| Gold | `<category>_<entity>` (business-aligned names) | `gold.fact_sales` |

### Gold categories
| Prefix | Meaning | Example |
|---|---|---|
| `dim_` | Dimension table | `dim_customers` |
| `fact_` | Fact table | `fact_sales` |
| `agg_` | Aggregated table | `agg_sales_monthly` |
| `report_` | Report table | `report_customers` |

## Column names
| Type | Pattern | Example |
|---|---|---|
| Surrogate key | `<table>_key` | `customer_key` |
| Technical / metadata | `dwh_<column_name>` | `dwh_create_date` |

## Procedures
| Type | Pattern | Example |
|---|---|---|
| ETL load | `load_<layer>` | `bronze.load_bronze`, `silver.load_silver` |