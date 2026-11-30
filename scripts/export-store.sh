#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APPLE_TEAM_ID:?Specify the Apple Developer Team that signed the archive.}"
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid Apple team ID" >&2; exit 2; }
mkdir -p build
options="$(mktemp)"
trap 'rm -f "$options"' EXIT
cp Store/ExportOptions.plist "$options"
plutil -insert teamID -string "$APPLE_TEAM_ID" "$options"
xcodebuild -exportArchive -archivePath "${STORE_ARCHIVE_PATH:-build/AIPacebar.xcarchive}" \
    -exportOptionsPlist "$options" -exportPath build/store-export -allowProvisioningUpdates
pkgutil --check-signature build/store-export/AIPacebar.pkg
