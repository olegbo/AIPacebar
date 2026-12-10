#!/bin/sh
# Build the architecture-independent collector package on Debian or Ubuntu.
set -eu
cd "$(dirname "$0")/.."

version=${1:?Usage: package-collector-deb.sh VERSION [OUTPUT_DIRECTORY]}
out=${2:-build/release}
dpkg --validate-version "$version"
mkdir -p "$out"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

install -d "$stage/DEBIAN" "$stage/usr/bin" "$stage/usr/lib/systemd/user" \
    "$stage/usr/share/doc/aipacebar-collector"
install -m 0755 collector/pace-collector.py "$stage/usr/bin/aipacebar-collector"
sed "s|^#!/usr/bin/env python3$|#!/usr/bin/python3|" collector/pace-collector.py > "$stage/usr/bin/aipacebar-collector"
sed 's|^ExecStart=%h/\.local/bin/aipacebar-collector run$|ExecStart=/usr/bin/aipacebar-collector run|' \
    collector/aipacebar-collector.service > "$stage/usr/lib/systemd/user/aipacebar-collector.service"
install -m 0644 collector/aipacebar-collector.timer "$stage/usr/lib/systemd/user/"
install -m 0644 collector/README.md "$stage/usr/share/doc/aipacebar-collector/README.md"
install -m 0644 LICENSE "$stage/usr/share/doc/aipacebar-collector/copyright"

cat > "$stage/DEBIAN/control" <<CONTROL
Package: aipacebar-collector
Version: $version
Section: utils
Priority: optional
Architecture: all
Depends: python3 (>= 3.10), ca-certificates
Recommends: systemd
Maintainer: AIPacebar <apt@aipacebar.olegb.dev>
Homepage: https://github.com/olegbo/AIPacebar
Description: Background Claude Code and Codex limit collector for AIPacebar
 Polls weekly usage and syncs limit readings to the AIPacebar iPhone app.
 Each user explicitly sets up their own credentials and systemd user timer.
CONTROL

file="aipacebar-collector_${version}_all.deb"
dpkg-deb --root-owner-group --build "$stage" "$out/$file"
(cd "$out" && sha256sum "$file" > "$file.sha256")
