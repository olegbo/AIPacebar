#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
directory="$(mktemp -d)"
trap 'rm -rf "$directory"' EXIT
snapshot="$directory/claude-weekly.json"
exporter=Assets/claude-statusline-export

printf '%s' '{}' | "$exporter" "$directory"
test ! -e "$snapshot"
printf '%s' '{"rate_limits":{"seven_day":{"used_percentage":37.5,"resets_at":4000000000}},"transcript_path":"ignored","session_id":"ignored"}' |
    "$exporter" "$directory"
test "$(cat "$snapshot")" = '{"used_percentage":37.5,"resets_at":4000000000}'
printf '%s' '{"rate_limits":{"seven_day":{"used_percentage":0,"resets_at":1}}}' | "$exporter" "$directory"
test "$(cat "$snapshot")" = '{"used_percentage":37.5,"resets_at":4000000000}'
