#!/usr/bin/env bash
# Archive the signed iPhone app and widget for App Store Connect.
# BUILD_NUMBER is required. APP_VERSION overrides MARKETING_VERSION from iOS/project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

build="${BUILD_NUMBER:?Set BUILD_NUMBER to the next free App Store Connect build number}"
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid BUILD_NUMBER" >&2; exit 2; }
version=()
if [[ -n "${APP_VERSION:-}" ]]; then
    [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "Invalid APP_VERSION" >&2; exit 2; }
    version=("MARKETING_VERSION=$APP_VERSION")
fi
archive="${PHONE_ARCHIVE_PATH:-$PWD/build/AIPacebarPhone.xcarchive}"

xcodegen generate --spec iOS/project.yml
rm -rf "$archive"
xcodebuild -project iOS/AIPacebarPhone.xcodeproj -scheme AIPacebarPhone \
    -configuration Release -destination 'generic/platform=iOS' \
    -archivePath "$archive" "CURRENT_PROJECT_VERSION=$build" ${version[@]+"${version[@]}"} \
    CODE_SIGN_STYLE=Manual 'CODE_SIGN_IDENTITY=Apple Distribution' DEVELOPMENT_TEAM=XCM3V46RCT \
    'PACE_IOS_APP_PROFILE=AIPacebar Phone App Store' \
    'PACE_IOS_WIDGET_PROFILE=AIPacebar Widget App Store' archive

app="$archive/Products/Applications/AIPacebarPhone.app"
codesign --verify --strict --deep "$app"
echo "Archived $archive ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist") build $build)"
