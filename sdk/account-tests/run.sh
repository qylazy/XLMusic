#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-account-tests.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  "$root/apps/xl_music/macos/Runner/AccountPolicy.swift" \
  "$root/apps/xl_music/macos/Runner/AccountSiteReader.swift" \
  "$root/sdk/account-tests/AccountSiteReaderTests.swift" -o "$build_dir/account-site-reader-tests"

"$build_dir/account-site-reader-tests"

xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  "$root/apps/xl_music/macos/Runner/AccountPolicy.swift" \
  "$root/apps/xl_music/macos/Runner/NeteaseVerification.swift" \
  "$root/sdk/account-tests/NeteaseVerificationTests.swift" -o "$build_dir/netease-verification-tests"

"$build_dir/netease-verification-tests"

runner="$root/apps/xl_music/macos/Runner"
xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  "$runner/AccountPolicy.swift" "$runner/AccountDesktop.swift" \
  "$root/sdk/account-tests/AccountDesktopTests.swift" -o "$build_dir/account-desktop-tests"

"$build_dir/account-desktop-tests" "$runner"
