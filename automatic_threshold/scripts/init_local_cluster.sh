#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_BIN="$PROJECT_ROOT/pg-install/bin"
DATA_DIR="$PROJECT_ROOT/pg-data"
RUN_DIR="$PROJECT_ROOT/pg-run"
LOG_DIR="$PROJECT_ROOT/pg-log"
CONF_FILE="$DATA_DIR/postgresql.conf"
PG_PORT="${PG_PORT:-55432}"

if [[ ! -x "$PG_BIN/initdb" ]]; then
    echo "initdb not found. Run ./scripts/setup_local_postgres.sh first." >&2
    exit 1
fi

mkdir -p "$RUN_DIR" "$LOG_DIR"

if [[ ! -f "$DATA_DIR/PG_VERSION" ]]; then
    echo "Initializing new PostgreSQL cluster in $DATA_DIR"
    "$PG_BIN/initdb" -D "$DATA_DIR"
else
    echo "Existing cluster detected in $DATA_DIR"
fi

if ! grep -q "automatic_threshold local settings" "$CONF_FILE"; then
    cat >>"$CONF_FILE" <<EOF

# automatic_threshold local settings
listen_addresses = 'localhost'
port = $PG_PORT
unix_socket_directories = '$RUN_DIR'
log_min_messages = debug1
checkpoint_timeout = '300s'
EOF
fi

echo "Cluster initialized."
echo "Data directory: $DATA_DIR"
echo "Socket directory: $RUN_DIR"
echo "Port: $PG_PORT"
