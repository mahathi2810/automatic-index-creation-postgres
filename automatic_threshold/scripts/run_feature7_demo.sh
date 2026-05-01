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

start_line=$(wc -l < "$LOG_FILE")

"$PG_BIN/psql" -h "$RUN_DIR" -p 55432 -d "$DB_NAME" -v ON_ERROR_STOP=1 <<'SQL'
DROP INDEX IF EXISTS auto_idx_olist_order_reviews_review_score;
ANALYZE olist_order_reviews;

EXPLAIN ANALYZE
SELECT review_id
FROM olist_order_reviews
WHERE review_score = 5;

SELECT pg_sleep(12);

SELECT indexname
FROM pg_indexes
WHERE indexname = 'auto_idx_olist_order_reviews_review_score';
SQL

echo
echo "Relevant Feature 7 log lines:"
sed -n "$((start_line + 1)),\$p" "$LOG_FILE" | \
    rg "review_score|auto_index: creating index|auto_index: successfully created|auto_idx_olist_order_reviews_review_score" || true
