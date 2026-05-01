#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_BIN="$PROJECT_ROOT/pg-install/bin"
DATA_DIR="$PROJECT_ROOT/pg-data"
LOG_DIR="$PROJECT_ROOT/pg-log"
LOG_FILE="$LOG_DIR/postgresql.log"

if [[ ! -x "$PG_BIN/pg_ctl" ]]; then
    echo "pg_ctl not found. Run ./scripts/setup_local_postgres.sh first." >&2
    exit 1
fi

if [[ ! -f "$DATA_DIR/PG_VERSION" ]]; then
    echo "Data directory not initialized. Run ./scripts/init_local_cluster.sh first." >&2
    exit 1
fi

mkdir -p "$LOG_DIR"

"$PG_BIN/pg_ctl" -D "$DATA_DIR" -l "$LOG_FILE" start

echo "Server started."
echo "Log file: $LOG_FILE"
