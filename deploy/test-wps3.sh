#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
pg_bin=${PACE_PG_BIN:-/usr/lib/postgresql/14/bin}
tmp=$(mktemp -d /tmp/aipacebar-ci.XXXXXXXX)
cleanup() {
    "$pg_bin/pg_ctl" -D "$tmp/db" -m fast stop >/dev/null 2>&1 || true
    if [ -s "$tmp/redis.pid" ]; then kill "$(cat "$tmp/redis.pid")" 2>/dev/null || true; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
"$pg_bin/initdb" --no-locale -E UTF8 -A trust -D "$tmp/db" >/dev/null
"$pg_bin/pg_ctl" -D "$tmp/db" -l "$tmp/postgres.log" \
    -o "-c listen_addresses='' -c unix_socket_directories=$tmp" -w start
redis-server --port 0 --unixsocket "$tmp/redis.sock" --unixsocketperm 700 \
    --save '' --appendonly no --pidfile "$tmp/redis.pid" --logfile "$tmp/redis.log" --daemonize yes
mkdir -p "$root/build"
rm -f "$root/build/cloud-tests.xml"
export PACE_TEST_DATABASE_URL="postgresql:///postgres?host=$tmp"
export PACE_TEST_REDIS_URL="unix://$tmp/redis.sock?db=0"
cd "$root/service"
uv sync --locked --python 3.12
uv run --no-sync python -m pytest -q --junitxml="$root/build/cloud-tests.xml"
