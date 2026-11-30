# Project Requirements

## Objective
Develop a modern data warehouse on PostgreSQL to consolidate sales data,
enabling analytical reporting and informed decision-making.

## Specifications
- **Data sources:** two source systems (ERP, CRM) provided as CSV files.
- **Data quality:** cleanse and resolve data quality issues prior to analysis.
- **Integration:** combine both sources into a single, user-friendly data model designed for analytical queries.
- **Scope:** latest dataset only; historization is not required (SCD1).
- **Documentation:** clear documentation of the data model for business stakeholders and analytics teams.

## Adaptations from the original project
| Original | This project | Reason |
|---|---|---|
| SQL Server | PostgreSQL (Neon) | Target stack |
| `BULK INSERT` | Python + `COPY` | Cloud database cannot read local files |
| No historization | SCD1, plus SCD2 as an extension | Learning goal |

## Analytics (part 2)
Customer behavior, product performance, sales trends.