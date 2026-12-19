#!/bin/bash
set -euo pipefail

fail() {
  printf 'test-macos-proxy: %s\n' "$*" >&2
  exit 1
}

if [[ $# -lt 1 || $# -gt 2 || "${1-}" != /* || ( $# == 2 && "$2" != --online ) ]]; then
  printf 'Usage: %s <absolute path to XLMusic.app> [--online]\n' "$0" >&2
  exit 2
fi
[[ "$(/usr/bin/uname -s)" == Darwin ]] || fail 'This test requires macOS'

app=${1%/}
shift
[[ "${app##*/}" == XLMusic.app && -d "$app" ]] || fail "Expected XLMusic.app at $app"
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
entitlements="$root/apps/xl_music/macos/Runner"
packages="$root/.dart_tool/package_config.json"
[[ -f "$packages" ]] || fail 'Missing cached packages. Prepare them with ./scripts/xl deps --offline.'

dart="$HOME/.local/share/xlmusic/flutter/bin/dart"
if [[ ! -x "$dart" ]]; then
  dart=$(command -v dart) || fail 'Dart is required on PATH or in the XLMusic Flutter SDK'
fi
# Use Flutter's cached compiler directly so its launcher cannot fetch an SDK.
dart=$(/usr/bin/perl -MCwd=abs_path -le 'print abs_path($ARGV[0])' "$dart")
dart_bin=${dart%/*}
if [[ -f "$dart_bin/internal/shared.sh" ]]; then
  dart="$dart_bin/cache/dart-sdk/bin/dart"
fi
[[ -x "$dart" ]] || fail 'Missing a locally installed Dart SDK'

timeout=/usr/bin/timeout
if [[ ! -x "$timeout" ]]; then
  timeout=$(command -v gtimeout) || fail 'This Mac needs gtimeout for the test deadline'
fi

worker="$app/Contents/MacOS/xl-source-worker"
fixture="$root/sdk/examples/bach.xlplugin"
[[ -f "$worker" && -x "$worker" && ! -L "$worker" ]] || fail "Missing executable $worker"
[[ -f "$fixture" ]] || fail "Missing fixture $fixture"

# Reuse the sandbox container ID from test-macos-helpers.sh.
bundle_id=com.xinglanzhenke.xlmusic.acceptance.helpers
work=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-proxy.XXXXXX")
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
binary="$executables/XLMusicHelperTest"
mkdir -p "$executables" "$resources" "$work/runtime"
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

/usr/bin/codesign --verify --strict --all-architectures "$worker"
/usr/bin/plutil -convert json -r -o "$work/expected.json" "$entitlements/Worker.entitlements"
archs=$(/usr/bin/lipo -archs "$worker")
for arch in $archs; do
  if ! /usr/bin/codesign --display --architecture "$arch" --entitlements :- "$worker" \
    > "$work/actual.plist" 2> "$work/codesign.log"; then
    cat "$work/codesign.log" >&2
    fail "Could not read signed entitlements for xl-source-worker ($arch)"
  fi
  /usr/bin/plutil -convert json -r -o "$work/actual.json" "$work/actual.plist"
  cmp -s "$work/expected.json" "$work/actual.json" \
    || fail "xl-source-worker ($arch) lacks the expected sandbox inheritance entitlements"
done
cp -p "$worker" "$executables/xl-source-worker"
cp -p "$fixture" "$resources/bach.xlplugin"

entry="$work/check_source_proxy.dart"
/usr/bin/sed \
  -e "s|Platform\.script\.resolve('\.\./\.\./\.\./')|Platform.script.resolve('../')|" \
  -e 's|sdk/examples/bach\.xlplugin|Resources/bach.xlplugin|' \
  -e 's|target/debug/\$workerName|MacOS/$workerName|' \
  "$root/apps/xl_music/tool/check_source_proxy.dart" > "$entry"
for path in "Platform.script.resolve('../')" 'Resources/bach.xlplugin' 'MacOS/$workerName'; do
  /usr/bin/grep -Fq "$path" "$entry" || fail "Could not rewrite the Dart fixture path to $path"
done
"$dart" --suppress-analytics compile exe -p "$packages" "$entry" -o "$binary"

# Sign only the host. The test runs the original signed worker bytes.
/usr/bin/codesign --force --sign - --timestamp=none --entitlements "$entitlements/Release.entitlements" "$host"
/usr/bin/codesign --verify --deep --strict "$host"
cmp -s "$worker" "$executables/xl-source-worker" || fail 'xl-source-worker bytes changed in the copy'
cmp -s "$fixture" "$resources/bach.xlplugin" || fail 'bach.xlplugin bytes changed in the copy'

# Run the sandboxed CLI directly with only its disposable temp directory set.
"$timeout" -k 5s 90s /usr/bin/env -i TMPDIR="$work/runtime" "$binary" "$@" < /dev/null
