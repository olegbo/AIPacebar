#!/usr/bin/env bash
# Builds build/AIPacebar.app. Options: --universal, --install.
set -euo pipefail

cd "$(dirname "$0")/.."
APP=build/AIPacebar.app
VERSION="${APP_VERSION:-1.0}"
BUILD_NUMBER="${APP_BUILD_NUMBER:-1}"
BUNDLE_ID="${APP_BUNDLE_ID:-dev.oleg.aipacebar}"
SIGN_IDENTITY="${APP_SIGN_IDENTITY:--}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "Invalid APP_VERSION" >&2; exit 2; }
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid APP_BUILD_NUMBER" >&2; exit 2; }
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo "Invalid APP_BUNDLE_ID" >&2; exit 2; }

install=false
universal=false
for arg in "$@"; do
    case "$arg" in
        --install) install=true ;;
        --universal) universal=true ;;
        *) echo "Usage: $0 [--universal] [--install]" >&2; exit 2 ;;
    esac
done

swift_args=(-c release)
if [[ "${APP_PUBLIC_PREVIEW:-0}" == "1" ]]; then
    swift_args+=(-Xswiftc -DAIPACEBAR_PUBLIC_PREVIEW)
fi
if "$universal"; then
    swift_args+=(--arch arm64 --arch x86_64)
fi
swift build "${swift_args[@]}"
BIN="$(swift build "${swift_args[@]}" --show-bin-path)/AIPacebar"
if "$universal"; then lipo "$BIN" -verify_arch arm64 x86_64; fi
./scripts/build-icons.sh

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AIPacebar"
cp build/icons/AIPacebar.icns Assets/PrivacyInfo.xcprivacy Assets/claude-statusline-export "$APP/Contents/Resources/"
cp -R Assets/Localization/*.lproj "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>AIPacebar</string>
    <key>CFBundleDisplayName</key><string>AIPacebar</string>
    <key>CFBundleExecutable</key><string>AIPacebar</string>
    <key>CFBundleIconFile</key><string>AIPacebar.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Resources/PrivacyInfo.xcprivacy"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --sign - "$APP"
else
    # Inspect the signing team before adding a team-scoped entitlement.
    codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
    sign_entitlements=()
    signing_details="$(codesign --display --verbose=4 "$APP" 2>&1)"
    if grep -qx 'TeamIdentifier=XCM3V46RCT' <<< "$signing_details"; then
        sign_entitlements=(--entitlements Store/StandaloneSharedSettings.entitlements)
    fi
    codesign --force --options runtime --timestamp "${sign_entitlements[@]+"${sign_entitlements[@]}"}" --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP"

if "$install"; then
    rm -rf /Applications/AIPacebar.app
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/AIPacebar.app"
fi
