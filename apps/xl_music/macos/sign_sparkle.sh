#!/bin/bash
# "Code Sign on Copy" covers the framework only. Flutter's direct macOS
# builds do not go through Xcode archive + export, so sign inside out.
# https://sparkle-project.org/documentation/sandboxing/#code-signing
set -euo pipefail

[[ "${CODE_SIGNING_ALLOWED:-YES}" == YES ]] || exit 0
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Sparkle.framework"
base="$framework/Versions/B"
[[ -f "$base/Sparkle" && ! -L "$framework" && ! -L "$base" ]] || {
  echo 'error: Sparkle.framework is missing from the application' >&2
  exit 1
}

flags=(--force --sign "$identity" --options runtime)
if [[ "$identity" == - || " ${OTHER_CODE_SIGN_FLAGS:-} " == *" --timestamp=none "* ]]; then
  flags+=(--timestamp=none)
fi
codesign "${flags[@]}" "$base/XPCServices/Installer.xpc"
codesign "${flags[@]}" --preserve-metadata=entitlements "$base/XPCServices/Downloader.xpc"
codesign "${flags[@]}" "$base/Autoupdate"
codesign "${flags[@]}" "$base/Updater.app"
codesign "${flags[@]}" "$framework"
