#!/usr/bin/env bash
# Create an Xcode archive. APPLE_TEAM_ID enables signing with that team's Xcode account.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/prepare-store.sh

version="${APP_VERSION:-1.0}"
build="${APP_BUILD_NUMBER:-1}"
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ && "$build" =~ ^[1-9][0-9]*$ ]] ||
    { echo "Invalid APP_VERSION or APP_BUILD_NUMBER" >&2; exit 2; }

auth=()
if [[ -n "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ]]; then
    auth=(-authenticationKeyPath "${ASC_KEY_PATH:?}" -authenticationKeyID "${ASC_KEY_ID:?}" \
        -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}")
fi

if [[ -n "${APPLE_TEAM_ID:-}" ]]; then
    [[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid Apple team ID" >&2; exit 2; }
    signing=(-allowProvisioningUpdates CODE_SIGN_STYLE=Automatic "DEVELOPMENT_TEAM=$APPLE_TEAM_ID")
    archive="${STORE_ARCHIVE_PATH:-build/AIPacebar.xcarchive}"
else
    signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGNING_REQUIRED=YES)
    archive="${STORE_ARCHIVE_PATH:-build/AIPacebar-Local.xcarchive}"
fi

xcodebuild -project AIPacebar.xcodeproj -scheme AIPacebar -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath build/store-derived -archivePath "$archive" \
    "${signing[@]}" ${auth[@]+"${auth[@]}"} "MARKETING_VERSION=$version" "CURRENT_PROJECT_VERSION=$build" \
    "SENTRY_DSN=${SENTRY_DSN:-}" archive
app="$archive/Products/Applications/AIPacebar.app"
codesign --verify --deep --strict "$app"
xcrun lipo "$app/Contents/MacOS/AIPacebar" -verify_arch arm64 x86_64
xcrun lipo "$app/Contents/MacOS/codex-app-server" -verify_arch arm64 x86_64
if [[ -n "${SENTRY_DSN:-}" ]]; then
    [[ "$(plutil -extract AIPacebarSentryDSN raw -o - "$app/Contents/Info.plist")" == "$SENTRY_DSN" ]]
fi
echo "Archived $archive"
