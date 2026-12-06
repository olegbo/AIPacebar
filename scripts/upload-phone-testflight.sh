#!/usr/bin/env bash
set -euo pipefail

internal_only=true
if [[ "${1:-}" == --app-store ]]; then internal_only=false; shift; fi
if [[ $# -ne 1 || ! -d "$1" ]]; then
    echo "Usage: $0 [--app-store] path/to/AIPacebarPhone.xcarchive" >&2
    exit 2
fi
archive="$(cd "$1" && pwd -P)"
: "${ASC_KEY_PATH:?Set the path to the App Store Connect API key}"
: "${ASC_KEY_ID:?Set the App Store Connect API key ID}"
: "${ASC_ISSUER_ID:?Set the App Store Connect API issuer ID}"
key_directory="$(cd "$(dirname "$ASC_KEY_PATH")" && pwd -P)"
export ASC_KEY_PATH="$key_directory/$(basename "$ASC_KEY_PATH")"

export FASTLANE_SKIP_UPDATE_CHECK=1
export FASTLANE_OPT_OUT_USAGE=1
command -v fastlane >/dev/null || { echo "Install Fastlane before uploading" >&2; exit 2; }

cd "$(dirname "$0")/.."
app="$archive/Products/Applications/AIPacebarPhone.app"
plist="$app/Info.plist"
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")"
if [[ "$bundle" != "dev.oleg.aipacebar.phone" ]]; then
    echo "Not the AIPacebar iPhone archive" >&2
    exit 2
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
codesign --verify --strict --deep "$app"
options="$(mktemp)"
trap 'rm -f "$options"' EXIT
cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>destination</key><string>export</string>
    <key>manageAppVersionAndBuildNumber</key><false/>
    <key>method</key><string>app-store-connect</string>
    <key>provisioningProfiles</key><dict>
        <key>dev.oleg.aipacebar.phone</key><string>AIPacebar Phone App Store</string>
        <key>dev.oleg.aipacebar.phone.widget</key><string>AIPacebar Widget App Store</string>
    </dict>
    <key>signingCertificate</key><string>Apple Distribution</string>
    <key>signingStyle</key><string>manual</string>
    <key>teamID</key><string>XCM3V46RCT</string>
    <key>testFlightInternalTestingOnly</key><${internal_only}/>
</dict></plist>
PLIST
export_path="$PWD/build/phone-testflight-export-$build"
mkdir -p build
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
    -exportPath "$export_path" -allowProvisioningUpdates \
    -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"

ipa="$export_path/AIPacebarPhone.ipa"
[[ -s "$ipa" ]] || { echo "IPA not found: $ipa" >&2; exit 1; }
fastlane ios iphone_testflight "ipa:$ipa"

uv run --project service --locked python scripts/testflight-internal.py \
    --version "$version" --build "$build" --wait-seconds "${AIPACEBAR_TESTFLIGHT_WAIT_SECONDS:-600}" --apply
