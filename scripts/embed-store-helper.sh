#!/usr/bin/env bash
set -euo pipefail
helper="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/codex-app-server"
install -m 755 "$SRCROOT/build/store-helper/codex-app-server" "$helper"
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
timestamp=()
if [[ "$identity" == "-" ]]; then
    timestamp=(--timestamp=none)
fi
/usr/bin/codesign --force --sign "$identity" ${timestamp[@]+"${timestamp[@]}"} --options runtime \
    --entitlements "$SRCROOT/Store/CodexHelper.entitlements" "$helper"
