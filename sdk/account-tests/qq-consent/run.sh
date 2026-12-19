#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
runner="$root/apps/xl_music/macos/Runner"
frameworks=${1:-"$root/apps/xl_music/build/macos/Build/Products/Debug"}
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-qq-consent.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT

if [ ! -d "$frameworks/FlutterMacOS.framework" ]; then
  printf '%s\n' 'Pass the directory of a local FlutterMacOS.framework as the first argument.' >&2
  exit 1
fi

xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  -F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" \
  "$runner/QqConsent.swift" "$runner/AccountPanel.swift" \
  "$root/sdk/account-tests/qq-consent/QqConsentTests.swift" -o "$build_dir/qq-consent-tests"

"$build_dir/qq-consent-tests"
