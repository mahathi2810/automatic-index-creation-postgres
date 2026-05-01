#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_BIN="$PROJECT_ROOT/pg-install/bin"
RUN_DIR="$PROJECT_ROOT/pg-run"
LOG_FILE="$PROJECT_ROOT/pg-log/postgresql.log"
DB_NAME="${1:-auto_index_demo}"

if [[ ! -x "$PG_BIN/psql" ]]; then
    echo "psql not found. Run ./scripts/setup_local_postgres.sh first." >&2
    exit 1
fi

if [[ ! -f "$LOG_FILE" ]]; then
    echo "PostgreSQL log file not found at $LOG_FILE" >&2
    exit 1
fi

if ! "$PG_BIN/pg_ctl" -D "$PROJECT_ROOT/pg-data" status >/dev/null 2>&1; then
    echo "Local PostgreSQL server is not running. Start it with ./scripts/start_local_cluster.sh" >&2
    exit 1
fi

start_line=$(wc -l < "$LOG_FILE")

"$PG_BIN/psql" -h "$RUN_DIR" -p 55432 -d "$DB_NAME" -v ON_ERROR_STOP=1 <<'SQL'
DROP INDEX IF EXISTS auto_idx_olist_customers_customer_city;
DROP INDEX IF EXISTS manual_city_idx;
CREATE INDEX IF NOT EXISTS manual_city_idx ON olist_customers (customer_city);

SET enable_bitmapscan = off;
SET enable_indexscan = off;
SET enable_indexonlyscan = off;

EXPLAIN ANALYZE
SELECT customer_id FROM olist_customers WHERE customer_city = 'sao paulo';

SELECT customer_id
FROM olist_customers
WHERE customer_city = 'rio de janeiro'
LIMIT 5;

RESET enable_bitmapscan;
RESET enable_indexscan;
RESET enable_indexonlyscan;

SELECT pg_sleep(12);

SELECT indexname
FROM pg_indexes
WHERE tablename = 'olist_customers'
  AND indexname IN ('manual_city_idx', 'auto_idx_olist_customers_customer_city')
ORDER BY indexname;
SQL

echo
echo "Relevant Feature 6 log lines:"
sed -n "$((start_line + 1)),\$p" "$LOG_FILE" | \
    rg "customer_city|auto_index: index already exists on olist_customers\\(customer_city\\)|auto_index: table OID .* col 4|manual_city_idx" || true
