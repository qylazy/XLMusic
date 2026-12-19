#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
runner="$root/apps/xl_music/macos/Runner"
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-apple-library.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  "$runner/AccountPolicy.swift" "$runner/AccountMusic.swift" \
  "$root/sdk/account-tests/apple-library/AccountMusicTests.swift" -o "$build_dir/apple-library-tests"

"$build_dir/apple-library-tests"
