#!/bin/bash
set -euo pipefail

fail() {
  printf 'test-macos-helpers: %s\n' "$*" >&2
  exit 1
}

if [[ $# != 1 || "$1" != /* ]]; then
  printf 'Usage: %s <absolute path to XLMusic.app>\n' "$0" >&2
  exit 2
fi
[[ "$(/usr/bin/uname -s)" == Darwin ]] || fail 'This test requires macOS'

app=${1%/}
[[ "${app##*/}" == XLMusic.app && -d "$app" ]] || fail "Expected XLMusic.app at $app"
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
entitlements="$root/apps/xl_music/macos/Runner"
# macOS keeps a protected container for each sandboxed bundle ID. Reuse one
# dedicated test ID so repeated runs create only temporary bundles and fixtures.
bundle_id="com.xinglanzhenke.xlmusic.acceptance.helpers"

work=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-helpers.XXXXXX")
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
executables="$host/Contents/MacOS"
resources="$host/Contents/Resources"
mkdir -p "$executables" "$resources"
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
for example in bach classifier strings studio; do
  cp "$root/sdk/examples/$example.xlplugin" "$resources/$example.xlplugin"
done
cp "$app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/assets/plugins/sense.xlplugin" \
  "$resources/sense.xlplugin"
/usr/bin/xcrun swiftc -parse-as-library -module-cache-path "$work/module-cache" \
  "$root/scripts/MacOSHelperAcceptance.swift" -o "$executables/XLMusicHelperTest"

helpers=(xl-source-worker xl-lyrics-desktop)
/usr/bin/plutil -convert json -r -o "$work/expected.json" "$entitlements/Worker.entitlements"
for helper in "${helpers[@]}"; do
  original="$app/Contents/MacOS/$helper"
  [[ -f "$original" && -x "$original" && ! -L "$original" ]] || fail "Missing executable $original"
  /usr/bin/codesign --verify --strict --all-architectures "$original"
  archs=$(/usr/bin/lipo -archs "$original")
  for arch in $archs; do
    if ! /usr/bin/codesign --display --architecture "$arch" --entitlements :- "$original" \
      > "$work/actual.plist" 2> "$work/codesign.log"; then
      cat "$work/codesign.log" >&2
      fail "Could not read signed entitlements for $helper ($arch)"
    fi
    /usr/bin/plutil -convert json -r -o "$work/actual.json" "$work/actual.plist"
    cmp -s "$work/expected.json" "$work/actual.json" \
      || fail "$helper ($arch) lacks the expected sandbox inheritance entitlements"
  done
  cp -p "$original" "$executables/$helper"
done

# Sign only the host. Its helpers retain the signatures from the Release app.
sed 's/$(PRODUCT_BUNDLE_IDENTIFIER)/'"$bundle_id"'/g' "$entitlements/Release.entitlements" > "$work/host.entitlements"
/usr/bin/codesign --force --sign - --entitlements "$work/host.entitlements" "$host"
/usr/bin/codesign --verify --strict "$host"
for helper in "${helpers[@]}"; do
  cmp -s "$app/Contents/MacOS/$helper" "$executables/$helper" || fail "$helper bytes changed in the copy"
done

# Launch the signed CLI directly, without Launch Services or inherited settings.
/usr/bin/env -i "$executables/XLMusicHelperTest"
