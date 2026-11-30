#!/usr/bin/env bash
# Capture the actual onboarding view with sample data and no provider credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/AppStore-onboarding.jpg}"
mkdir -p build/store-screenshot "$(dirname "$out")"
swiftc -DAIPACEBAR_APP_STORE -module-cache-path build/store-screenshot/module-cache \
    -parse-as-library Sources/AIPacebar/StoreWelcomeView.swift \
    scripts/capture-store-screenshot.swift -o build/store-screenshot/capture
build/store-screenshot/capture Assets/AIPacebar.png "$out"
printf '%s\n' "$out"
