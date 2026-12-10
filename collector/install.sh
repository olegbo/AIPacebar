#!/bin/sh
# Install AIPacebar for the current Linux user.
set -eu

source_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
bin_dir="$HOME/.local/bin"
unit_dir="$HOME/.config/systemd/user"
collector="$bin_dir/aipacebar-collector"

if [ "$(id -u)" -eq 0 ]; then
    echo "Run this installer as the user who runs Claude Code or Codex, without sudo." >&2
    exit 2
fi
if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))'; then
    echo "Python 3.10 or later is required." >&2
    exit 2
fi
if ! systemctl --user show-environment >/dev/null 2>&1; then
    echo "The user systemd manager is not available. Run the installer from your Linux login session." >&2
    exit 2
fi

install -d "$bin_dir" "$unit_dir"
temporary=$(mktemp "$bin_dir/.aipacebar-collector.XXXXXX")
trap 'rm -f "$temporary"' EXIT
install -m 0755 "$source_dir/pace-collector.py" "$temporary"
mv -f "$temporary" "$collector"
install -m 0644 "$source_dir/aipacebar-collector.service" "$source_dir/aipacebar-collector.timer" "$unit_dir/"
"$collector" init
systemctl --user daemon-reload
systemctl --user enable --now aipacebar-collector.timer
systemctl --user start aipacebar-collector.service
printf '%s\n' 'Collector installed. To pair your iPhone, run:' '  ~/.local/bin/aipacebar-collector pair'
