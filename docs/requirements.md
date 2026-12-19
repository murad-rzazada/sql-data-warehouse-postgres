# Project Requirements

## Objective
Develop a modern data warehouse on PostgreSQL to consolidate sales data,
enabling analytical reporting and informed decision-making.

## Specifications
- **Data sources:** two source systems (ERP, CRM) provided as CSV files.
- **Data quality:** cleanse and resolve data quality issues prior to analysis.
- **Integration:** combine both sources into a single, user-friendly data model designed for analytical queries.
- **Scope:** the original project requires the latest dataset only (SCD1). This project adds history where it matters: hybrid SCD2 on customers.
- **Documentation:** clear documentation of the data model for business stakeholders and analytics teams.

## Adaptations from the original project
| Original | This project | Reason |
|---|---|---|
| SQL Server | PostgreSQL 17 (Docker; also runs on Neon) | Target stack |
| `BULK INSERT` | Python + `COPY ... FROM STDIN` | The database (container or cloud) cannot read files from this machine |
| No historization | Hybrid SCD: SCD2 for `country`, `marital_status`, SCD1 for the rest | Correct historical reporting |
| Gold as views | Gold as tables (IDENTITY surrogate keys, FK + grain constraints) | Stable keys, enforced integrity |
| Silent cleansing | DQ journal `silver.dq_issues` (rejected / repaired rows) | Traceability, reconciliation |
| — | Inferred members for late-arriving customers | No sale without a customer key |

## Out of scope
The exploratory / advanced analytics part of the original course (EDA, reports) is not included in this repository.