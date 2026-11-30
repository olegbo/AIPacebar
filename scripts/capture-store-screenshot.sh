#!/usr/bin/env bash
# Capture the actual onboarding view with sample data and no provider credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
language="${1:-en}"
out="${2:-build/AppStore-onboarding-$language.jpg}"
[[ "$language" =~ ^(en|ru)$ ]] || { echo "Usage: $0 [en|ru] [output.jpg]" >&2; exit 2; }
cache=build/store-screenshot
mkdir -p "$cache" "$(dirname "$out")"
swiftc -emit-library -static -emit-module -module-name UsageCore Sources/UsageCore/AppLanguage.swift \
    -emit-module-path "$cache/UsageCore.swiftmodule" -o "$cache/libUsageCore.a"
swiftc -DAIPACEBAR_APP_STORE -module-cache-path "$cache/module-cache" -I "$cache" -L "$cache" -lUsageCore \
    -parse-as-library Sources/AIPacebar/StoreWelcomeView.swift \
    scripts/capture-store-screenshot.swift -o "$cache/capture"
"$cache/capture" Assets/AIPacebar.png "$out" "$language"
printf '%s\n' "$out"
