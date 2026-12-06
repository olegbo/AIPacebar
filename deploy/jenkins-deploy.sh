#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
revision=$(git rev-parse --verify HEAD)
[[ "$revision" =~ ^[0-9a-f]{40}$ ]]
as_app() { sudo -n -u aipacebar -H -- "$@"; }
restart() { sudo -n /usr/bin/supervisorctl restart aipacebar:aipacebar-web; }
base=/var/www/aipacebar
release=$base/releases/$revision
previous=$(readlink "$base/current" || true)
if [[ "$previous" != "$release" ]]; then
    as_app mkdir -p "$release"
    git archive "$revision" service | as_app tar -x --strip-components=1 -C "$release"
    as_app /usr/local/bin/uv sync --directory "$release" --locked --no-dev --python 3.12
fi
switch_release() {
    as_app ln -sfn "$1" "$base/current.next"
    as_app mv -Tf "$base/current.next" "$base/current"
}
verify() {
    local i
    for i in $(seq 1 15); do
        if curl -fsS --max-time 3 http://127.0.0.1:8874/healthz |
                python3 -c 'import json,sys; q=json.load(sys.stdin); assert q["status"]=="ok" and q["mode"]=="cloud" and q["apns"]' 2>/dev/null &&
           curl -fsS --max-time 5 https://aipacebar.olegb.dev/healthz >/dev/null; then
            return 0
        fi
        sleep 2
    done
    return 1
}
switch_release "$release"
if ! restart || ! verify; then
    if [[ -n "$previous" && "$previous" != "$release" ]]; then
        switch_release "$previous"
        restart || true
    elif [[ -z "$previous" ]]; then
        sudo -n /usr/bin/supervisorctl stop aipacebar:aipacebar-web || true
        as_app rm -f "$base/current"
    fi
    echo 'Production health check failed' >&2
    exit 1
fi
echo "Production revision: $revision"
