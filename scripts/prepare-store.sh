#!/usr/bin/env bash
# Prepare a universal, pinned Codex helper and the Xcode project for Mac App Store.
set -euo pipefail
cd "$(dirname "$0")/.."

version=rust-v0.172.0
cache=build/store-cache
helper=build/store-helper
mkdir -p "$cache" "$helper"

download() {
    local url="$1" path="$2" hash="$3"
    if [[ ! -f "$path" ]]; then
        curl --fail --location --retry 3 --silent --show-error "$url" --output "$path.partial"
        mv -f "$path.partial" "$path"
    fi
    printf '%s  %s\n' "$hash" "$path" | shasum -a 256 -c -
}

releases="https://github.com/openai/codex/releases/download/$version"
source="https://raw.githubusercontent.com/openai/codex/$version"
arm=codex-app-server-aarch64-apple-darwin
intel=codex-app-server-x86_64-apple-darwin
download "$releases/$arm.tar.gz" "$cache/$arm.tar.gz" b18587f0c0fe957b729aa722adc287c7eaee3aa2bb469c68921ebff1632b07d9
download "$releases/$intel.tar.gz" "$cache/$intel.tar.gz" 0cdfd6b7af04397d0d392d5fc45949c3e8f2bbbb612e13efdc213da286acb787
download "$source/LICENSE" "$cache/LICENSE" d17f227e4df5da1600391338865ce0f3055211760a36688f816941d58232d8dc
download "$source/NOTICE" "$cache/NOTICE" 9d71575ecfd9a843fc1677b0efb08053c6ba9fd686a0de1a6f5382fd3c220915
cp "$cache/LICENSE" "$helper/Codex-LICENSE.txt"
cp "$cache/NOTICE" "$helper/Codex-NOTICE.txt"

if [[ ! -e "$helper/codex-app-server" || "$cache/$arm.tar.gz" -nt "$helper/codex-app-server" ||
      "$cache/$intel.tar.gz" -nt "$helper/codex-app-server" || "$0" -nt "$helper/codex-app-server" ]]; then
    unpack="$(mktemp -d "$helper/.unpack.XXXXXX")"
    trap 'rm -rf "$unpack"' EXIT
    tar -xOf "$cache/$arm.tar.gz" "$arm" > "$unpack/$arm"
    tar -xOf "$cache/$intel.tar.gz" "$intel" > "$unpack/$intel"
    xcrun lipo -create "$unpack/$arm" "$unpack/$intel" -output "$unpack/codex-app-server"
    chmod 755 "$unpack/codex-app-server"
    mv -f "$unpack/codex-app-server" "$helper/"
fi
xcrun lipo "$helper/codex-app-server" -verify_arch arm64 x86_64
./scripts/build-icons.sh --catalog-only
xcodegen generate
