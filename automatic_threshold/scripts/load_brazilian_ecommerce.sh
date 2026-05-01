#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_BIN="$PROJECT_ROOT/pg-install/bin"
SQL_FILE="$SCRIPT_DIR/load_brazilian_ecommerce.sql"
DATASET_DIR="$PROJECT_ROOT/brazilian-ecommerce"
PG_HOST="${PGHOST:-127.0.0.1}"
PG_PORT="${PG_PORT:-55432}"
DB_NAME="${1:-auto_index_demo}"
TMP_SQL_FILE=$(mktemp)

cleanup() {
    rm -f "$TMP_SQL_FILE"
}

trap cleanup EXIT

if [[ ! -x "$PG_BIN/psql" ]]; then
    echo "psql not found. Run ./scripts/setup_local_postgres.sh first." >&2
    exit 1
fi

if ! "$PG_BIN/pg_isready" -h "$PG_HOST" -p "$PG_PORT" >/dev/null 2>&1; then
    echo "PostgreSQL does not appear to be running on $PG_HOST:$PG_PORT" >&2
    echo "Run ./scripts/start_local_cluster.sh first." >&2
    exit 1
fi

required_files=(
    "$DATASET_DIR/olist_customers_dataset.csv"
    "$DATASET_DIR/olist_geolocation_dataset.csv"
    "$DATASET_DIR/olist_order_items_dataset.csv"
    "$DATASET_DIR/olist_order_payments_dataset.csv"
    "$DATASET_DIR/olist_order_reviews_dataset.csv"
    "$DATASET_DIR/olist_orders_dataset.csv"
    "$DATASET_DIR/olist_products_dataset.csv"
    "$DATASET_DIR/olist_sellers_dataset.csv"
    "$DATASET_DIR/product_category_name_translation.csv"
)

for file in "${required_files[@]}"; do
    if [[ ! -f "$file" ]]; then
        echo "Missing dataset file: $file" >&2
        exit 1
    fi
done

sed \
    -e "s|__CUSTOMERS_FILE__|$DATASET_DIR/olist_customers_dataset.csv|g" \
    -e "s|__GEOLOCATION_FILE__|$DATASET_DIR/olist_geolocation_dataset.csv|g" \
    -e "s|__ORDER_ITEMS_FILE__|$DATASET_DIR/olist_order_items_dataset.csv|g" \
    -e "s|__ORDER_PAYMENTS_FILE__|$DATASET_DIR/olist_order_payments_dataset.csv|g" \
    -e "s|__ORDER_REVIEWS_FILE__|$DATASET_DIR/olist_order_reviews_dataset.csv|g" \
    -e "s|__ORDERS_FILE__|$DATASET_DIR/olist_orders_dataset.csv|g" \
    -e "s|__PRODUCTS_FILE__|$DATASET_DIR/olist_products_dataset.csv|g" \
    -e "s|__SELLERS_FILE__|$DATASET_DIR/olist_sellers_dataset.csv|g" \
    -e "s|__TRANSLATION_FILE__|$DATASET_DIR/product_category_name_translation.csv|g" \
    "$SQL_FILE" >"$TMP_SQL_FILE"

if ! "$PG_BIN/psql" -h "$PG_HOST" -p "$PG_PORT" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '$DB_NAME'" | grep -q 1; then
    "$PG_BIN/createdb" -h "$PG_HOST" -p "$PG_PORT" "$DB_NAME"
fi

"$PG_BIN/psql" \
    -h "$PG_HOST" \
    -p "$PG_PORT" \
    -d "$DB_NAME" \
    -f "$TMP_SQL_FILE"

echo
echo "Dataset loaded into database: $DB_NAME"
echo "To verify:"
echo "./pg-install/bin/psql -h $PG_HOST -p $PG_PORT -d $DB_NAME -c \"SELECT table_name, row_count FROM olist_load_summary ORDER BY table_name;\""
