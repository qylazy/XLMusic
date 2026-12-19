#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
runner="$root/apps/xl_music/macos/Runner"

xcrun swiftc -j 2 -typecheck -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  "$runner/AccountPolicy.swift" \
  "$runner/AccountKeychain.swift" \
  "$root/sdk/account-tests/keychain/AccountKeychainTests.swift"
