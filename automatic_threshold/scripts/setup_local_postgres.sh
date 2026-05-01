#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
PG_SRC="$PROJECT_ROOT/postgresql-16.0"
PG_PREFIX="$PROJECT_ROOT/pg-install"

if [[ ! -f "$PG_SRC/configure" ]]; then
    echo "PostgreSQL source tree not found at: $PG_SRC" >&2
    exit 1
fi

if command -v nproc >/dev/null 2>&1; then
    JOBS=$(nproc)
else
    JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
fi

mkdir -p "$PG_PREFIX"

if [[ -f "$PG_SRC/src/Makefile.global" ]]; then
    echo "Cleaning previous PostgreSQL build artifacts..."
    make -C "$PG_SRC" distclean >/dev/null || true
fi

echo "Configuring PostgreSQL with prefix: $PG_PREFIX"
(cd "$PG_SRC" && sh ./configure --prefix="$PG_PREFIX" --with-readline)

echo "Building PostgreSQL using $JOBS job(s)..."
make -C "$PG_SRC" -j"$JOBS"

echo "Installing PostgreSQL into $PG_PREFIX"
make -C "$PG_SRC" install

echo
echo "Build complete."
echo "Binaries are in: $PG_PREFIX/bin"
