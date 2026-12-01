#!/usr/bin/env bash
# Upload and verify the dSYMs for the archive used for Mac App Store distribution.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${SENTRY_URL:?Set the Sentry server URL.}"
: "${SENTRY_ORG:?Set the Sentry organization slug.}"
: "${SENTRY_PROJECT:?Set the Sentry project slug.}"
: "${SENTRY_AUTH_TOKEN:?Set a Sentry token with access to upload debug files.}"
export SENTRY_URL SENTRY_ORG SENTRY_PROJECT SENTRY_AUTH_TOKEN

archive="${STORE_ARCHIVE_PATH:-build/AIPacebar.xcarchive}"
app="$archive/Products/Applications/AIPacebar.app"
dsn="$(plutil -extract AIPacebarSentryDSN raw -o - "$app/Contents/Info.plist")"
[[ -n "$dsn" ]] || { echo "The archive has no Sentry DSN." >&2; exit 2; }
app_host="${dsn#*@}"
server_host="${SENTRY_URL#*://}"
[[ "${app_host%%/*}" == "${server_host%/}" ]] || {
    echo "The archive DSN and SENTRY_URL point to different hosts." >&2; exit 2;
}

uuid_list() {
    xcrun dwarfdump --uuid "$1" | awk '/^UUID: / { print $2, $3 }' | sort
}
exe="$app/Contents/MacOS/AIPacebar"
symbols="$archive/dSYMs/AIPacebar.app.dSYM"
uuids="$(uuid_list "$exe")"
[[ -n "$uuids" && "$uuids" == "$(uuid_list "$symbols")" ]] || {
    echo "The app and dSYM UUIDs do not match." >&2; exit 2;
}

ids=()
while read -r uuid arch; do
    ids+=(--id "$uuid")
done <<< "$uuids"

sentry-cli debug-files upload --type dsym --require-all --wait "${ids[@]}" "$symbols"
