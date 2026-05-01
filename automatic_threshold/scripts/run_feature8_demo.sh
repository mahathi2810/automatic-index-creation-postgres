#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_BIN="$PROJECT_ROOT/pg-install/bin"
RUN_DIR="$PROJECT_ROOT/pg-run"
LOG_FILE="$PROJECT_ROOT/pg-log/postgresql.log"
DB_NAME="${1:-auto_index_demo}"

if ! "$PG_BIN/pg_ctl" -D "$PROJECT_ROOT/pg-data" status >/dev/null 2>&1; then
    echo "Local PostgreSQL server is not running. Start it with ./scripts/start_local_cluster.sh" >&2
    exit 1
fi

demo_city=$("$PG_BIN/psql" -h "$RUN_DIR" -p 55432 -d "$DB_NAME" -At -c \
    "SELECT customer_city
     FROM olist_customers
     GROUP BY customer_city
     HAVING count(*) BETWEEN 20 AND 300
     ORDER BY count(*) DESC
     LIMIT 1;")

if [[ -z "$demo_city" ]]; then
    echo "Could not find a low-frequency demo city for the Feature 8 decay test." >&2
    exit 1
fi

decay_seconds=$("$PG_BIN/psql" -h "$RUN_DIR" -p 55432 -d "$DB_NAME" -At -c \
    "SELECT setting::int FROM pg_settings WHERE name = 'checkpoint_timeout';")
wait_seconds=$((decay_seconds + 5))
start_line=$(wc -l < "$LOG_FILE")

"$PG_BIN/psql" -h "$RUN_DIR" -p 55432 -d "$DB_NAME" \
    -v ON_ERROR_STOP=1 \
    -v demo_city="$demo_city" \
    -v wait_seconds="$wait_seconds" <<'SQL'
DROP INDEX IF EXISTS auto_idx_olist_customers_customer_city;
DROP INDEX IF EXISTS manual_city_idx;
ANALYZE olist_customers;

SET enable_bitmapscan = off;
SET enable_indexscan = off;
SET enable_indexonlyscan = off;

EXPLAIN ANALYZE
SELECT customer_id
FROM olist_customers
WHERE customer_city = :'demo_city';

SELECT pg_sleep(:'wait_seconds');

EXPLAIN ANALYZE
SELECT customer_id
FROM olist_customers
WHERE customer_city = :'demo_city';

RESET enable_bitmapscan;
RESET enable_indexscan;
RESET enable_indexonlyscan;
SQL

echo
echo "Feature 8 demo city: $demo_city"
echo "Decay wait used: ${wait_seconds}s"
echo "Relevant Feature 8 log lines:"
sed -n "$((start_line + 1)),\$p" "$LOG_FILE" | \
    rg "customer_city|applied [0-9]+ decay|auto_index: table OID .* col 4" || true
