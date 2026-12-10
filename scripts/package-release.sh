#!/usr/bin/env bash
# Create a universal preview, or a signed and notarized release.
set -euo pipefail

cd "$(dirname "$0")/.."
export APP_VERSION="${APP_VERSION:-1.0}"
# Public packages use the snapshot-only Claude integration. The local build
# keeps the optional live integration documented for builds from source.
export APP_PUBLIC_PREVIEW=1
app=build/AIPacebar.app
out=build/release
preview_suffix=-preview
case "${1:-}" in
    "") ;;
    --notarize)
        [[ "${APP_SIGN_IDENTITY:-}" == "Developer ID Application: "* ]] ||
            { echo "Set APP_SIGN_IDENTITY to your Developer ID Application certificate name." >&2; exit 2; }
        : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a stored notarytool Keychain profile.}"
        preview_suffix=""
        ;;
    *) echo "Usage: $0 [--notarize]" >&2; exit 2 ;;
esac

./scripts/build-app.sh --universal
dump="$(mktemp)"
trap 'rm -f "$dump"' EXIT
strings "$app/Contents/MacOS/AIPacebar" > "$dump"
if grep -Eq 'api/oauth/usage|Claude Code-credentials' "$dump"; then
    echo "The bundle still includes a legacy Claude credentials path." >&2
    exit 1
fi

mkdir -p "$out"
filename="AIPacebar-${APP_VERSION}-macOS-universal${preview_suffix}.zip"
dest="$out/$filename"
tempdir="$(mktemp -d "$out/.package.XXXXXX")"
trap 'rm -f "$dump"; rm -rf "$tempdir"' EXIT
zip="$tempdir/$filename"
if [[ -z "$preview_suffix" ]]; then
    ditto -c -k --keepParent "$app" "$tempdir/notary.zip"
    xcrun notarytool submit "$tempdir/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
fi
ditto -c -k --keepParent "$app" "$zip"
unzip -tq "$zip"
(cd "$tempdir" && shasum -a 256 "$filename" > "$filename.sha256")
mv -f "$zip" "$dest"
mv -f "$tempdir/$filename.sha256" "$dest.sha256"
echo "Packaged $dest"
