#!/usr/bin/env bash
# Build both the standalone ICNS and the Xcode AppIcon asset catalog.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
catalog_only=false
if [[ "${1:-}" == --catalog-only ]]; then
    catalog_only=true
    shift
fi
OUT="${1:-$ROOT/build/icons}"
ICONSET="$OUT/AIPacebar.iconset"
CATALOG="$OUT/Assets.xcassets"
APPICON="$CATALOG/AppIcon.appiconset"
SOURCE="$ROOT/Assets/AIPacebar.png"
mkdir -p "$ICONSET" "$APPICON"
printf '{"info":{"author":"xcode","version":1}}\n' > "$CATALOG/Contents.json"
{
    printf '{"images":[\n'
    separator=""
    for size in 16 32 128 256 512; do
        for scale in 1 2; do
            pixels=$((size * scale))
            name="icon_${size}x${size}"
            if [[ "$scale" == 2 ]]; then name="${name}@2x"; fi
            filename="$name.png"
            if [[ "$pixels" == 1024 ]]; then
                cp "$SOURCE" "$ICONSET/$filename"
            else
                sips -z "$pixels" "$pixels" "$SOURCE" --out "$ICONSET/$filename" >/dev/null
            fi
            cp "$ICONSET/$filename" "$APPICON/$filename"
            printf '%s{"idiom":"mac","size":"%sx%s","scale":"%sx","filename":"%s"}' \
                "$separator" "$size" "$size" "$scale" "$filename"
            separator=$',\n'
        done
    done
    printf '\n],"info":{"author":"xcode","version":1}}\n'
} > "$APPICON/Contents.json"
if ! $catalog_only; then
    iconutil -c icns "$ICONSET" -o "$OUT/AIPacebar.icns"
fi
