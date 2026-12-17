#!/bin/bash
# Runs once, when the database volume is empty (docker-entrypoint-initdb.d).
# Creates schemas, tables and procedures in the right order.
set -euo pipefail

run_sql() {
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" "$@"
}

echo "init: schemas"
run_sql -c "CREATE SCHEMA IF NOT EXISTS bronze; CREATE SCHEMA IF NOT EXISTS silver; CREATE SCHEMA IF NOT EXISTS gold;"

for f in \
  /scripts/bronze/ddl_bronze.sql \
  /scripts/silver/ddl_silver.sql \
  /scripts/silver/proc_load_silver.sql \
  /scripts/gold/ddl_gold.sql \
  /scripts/gold/proc_load_gold.sql
do
  echo "init: $f"
  run_sql -f "$f"
done

echo "init: done"