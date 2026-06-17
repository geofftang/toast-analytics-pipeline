#!/bin/bash
# Load env and run duckdb query
set -euo pipefail

ENV_FILE="$(cd "$(dirname "$0")/.." && pwd)/.env"
if [[ ! -f "$ENV_FILE" ]]; then
    echo "md-query: .env not found at $ENV_FILE" >&2
    exit 1
fi

# `set -a` auto-exports anything sourced; safer than `export $(cat | xargs)`,
# which becomes a bare `export` (printing every env var, including secrets) if
# the cat fails.
set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

duckdb -c "ATTACH 'md:restaurant_analytics'; USE restaurant_analytics; $1"
