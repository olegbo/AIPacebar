#!/bin/sh
# Generate flat APT metadata. Sign Release before publishing this directory.
set -eu

directory=${1:?Usage: index-collector-apt.sh REPOSITORY_DIRECTORY}
cd "$directory"
test -d pool
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
apt-ftparchive packages pool > "$scratch/Packages"
sed '${/^$/d;}' "$scratch/Packages" > Packages
gzip -n -c Packages > Packages.gz
rm -f Release Release.gpg InRelease
apt-ftparchive \
    -o APT::FTPArchive::Release::Origin=AIPacebar \
    -o APT::FTPArchive::Release::Label=AIPacebar \
    -o APT::FTPArchive::Release::Description='AIPacebar collector for Ubuntu and Debian' \
    release . > "$scratch/Release"
install -m 0644 "$scratch/Release" Release
