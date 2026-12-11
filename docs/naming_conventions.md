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
| ETL load | `load_<layer>` | `silver.load_silver`, `gold.load_gold` (bronze: Python `load_bronze.py`) |

## Technical columns (SCD2)
| Column | Meaning |
|---|---|
| `valid_from`, `valid_to` | Validity period of a dimension version (`9999-12-31` = open) |
| `is_current` | Latest version of the business key |
| `is_inferred` | Placeholder for a late-arriving member |

## Files
| Type | Pattern | Example |
|---|---|---|
| DDL | `ddl_<layer>.sql` | `ddl_gold.sql` |
| Load procedure | `proc_load_<layer>.sql` | `proc_load_silver.sql` |
| One-time migration | `migrate_<change>.sql` | `migrate_add_is_inferred.sql` |
| Quality checks | `quality_checks_<layer>.sql` | `quality_checks_gold.sql` |
| Scenario test | `test_<scenario>.sql` | `test_scd2.sql` |