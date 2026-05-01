#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_BIN="$PROJECT_ROOT/pg-install/bin"
DATA_DIR="$PROJECT_ROOT/pg-data"

if [[ ! -x "$PG_BIN/pg_ctl" ]]; then
    echo "pg_ctl not found. Run ./scripts/setup_local_postgres.sh first." >&2
    exit 1
fi

if [[ ! -f "$DATA_DIR/PG_VERSION" ]]; then
    echo "Nothing to stop. Data directory does not exist yet." >&2
    exit 1
fi

"$PG_BIN/pg_ctl" -D "$DATA_DIR" stop
