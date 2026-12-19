#!/bin/bash
set -euo pipefail

fail() {
  printf 'test-macos-accounts: %s\n' "$*" >&2
  exit 1
}

if [[ $# != 0 ]]; then
  printf 'Usage: %s\n' "$0" >&2
  exit 2
fi
[[ "$(/usr/bin/uname -s)" == Darwin ]] || fail 'This test requires macOS'

root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
runner="$root/apps/xl_music/macos/Runner"
harness="$root/sdk/account-tests/macos-acceptance"
# Reuse the fixed sandbox container ID from test-macos-helpers.sh.
bundle_id=com.xinglanzhenke.xlmusic.acceptance.helpers
work=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-accounts.XXXXXX")
cleanup() {
  local status=$?
  rm -rf -- "$work" || status=1
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

host="$work/XLMusicHelperTest.app"
binary="$host/Contents/MacOS/XLMusicHelperTest"
mkdir -p "$host/Contents/MacOS"
cat > "$host/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleExecutable</key><string>XLMusicHelperTest</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSBackgroundOnly</key><true/>
</dict>
</plist>
EOF

# The appended extension can call the private lookup in this temporary copy.
cp "$runner/AccountKeychain.swift" "$work/AccountKeychain.swift"
printf '\n' >> "$work/AccountKeychain.swift"
cat "$harness/AccountKeychainAccess.swift" >> "$work/AccountKeychain.swift"
/usr/bin/xcrun swiftc -parse-as-library -swift-version 5 -warnings-as-errors \
  -target "$(/usr/bin/uname -m)-apple-macosx12.0" -O -whole-module-optimization \
  -module-cache-path "$work/module-cache" -Xlinker -dead_strip \
  "$runner/AccountPolicy.swift" "$work/AccountKeychain.swift" \
  "$harness/AccountAcceptance.swift" "$harness/LoopbackCallback.swift" -o "$binary"

# Refuse to execute if the real keychain operations survived dead stripping.
/usr/bin/nm -u "$binary" > "$work/imports"
if /usr/bin/grep -Eq '_(SecItem|SecKeychain)' "$work/imports"; then
  fail 'The test executable still imports real keychain operations'
fi
/usr/bin/grep -q '_SecTaskCopyValuesForEntitlements$' "$work/imports" \
  || fail 'The test executable does not import the real entitlement lookup'

/usr/bin/codesign --force --sign - --timestamp=none --entitlements "$runner/Release.entitlements" "$host"
/usr/bin/codesign --verify --strict "$host"

# Pass only synthetic snapshots on inherited file descriptors. Each phase runs
# in a fresh sandboxed process and the temporary directory owns the snapshots.
printf '%s\n' 'synthetic sandbox read fixture' > "$work/sandbox-read-fixture.txt"
[[ -r "$work/sandbox-read-fixture.txt" ]] || fail 'The invoking shell cannot read its sandbox fixture'
/usr/bin/env -i "$binary" seed < /dev/null > "$work/seed.json"
/usr/bin/env -i "$binary" reopen-disabled < "$work/seed.json" > "$work/disabled.json"
/usr/bin/env -i "$binary" reopen < "$work/disabled.json" > "$work/soda-cleared.json"
/usr/bin/env -i "$binary" clear-remaining < "$work/soda-cleared.json" > "$work/cleared.json"
/usr/bin/env -i "$binary" verify-cleared < "$work/cleared.json"
