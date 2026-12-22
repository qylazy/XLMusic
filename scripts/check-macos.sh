#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 0 ]]; then
  printf 'Usage: ./scripts/xl mac-check\n' >&2
  exit 2
fi
if [[ "$(uname -s)" != Darwin ]]; then
  printf 'mac-check requires macOS.\n' >&2
  exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
  printf 'mac-check requires a configured Xcode toolchain.\n' >&2
  exit 1
fi
for tool in flutter dart python3 xcrun; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'mac-check requires %s on PATH.\n' "$tool" >&2
    exit 1
  fi
done

root="$(cd "$(dirname "$0")/.." && pwd)"
packages="$root/.dart_tool/package_config.json"
if [[ ! -f "$packages" ]]; then
  printf 'mac-check needs cached dependencies. Prepare them with ./scripts/xl deps --offline.\n' >&2
  exit 1
fi

# Fail locally if an SDK or dependency cache is incomplete.
offline_url=http://127.0.0.1:0
export FLUTTER_STORAGE_BASE_URL="$offline_url" PUB_HOSTED_URL="$offline_url"
export RUSTUP_DIST_SERVER="$offline_url" RUSTUP_UPDATE_ROOT="$offline_url"
export CARGO_NET_OFFLINE=true
export no_proxy="${no_proxy:+$no_proxy,}127.0.0.1" NO_PROXY="${NO_PROXY:+$NO_PROXY,}127.0.0.1"

work=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-mac-check.XXXXXX")
trap 'rm -rf -- "$work"' EXIT

printf '\n== Official website fixtures ==\n'
sh "$root/sdk/account-tests/run.sh"

sdk="$root/sdk/desktop-lyrics"
printf '\n== Desktop lyrics Swift receiver ==\n'
python3 "$sdk/tests/test_receiver.py"

printf '\n== Desktop lyrics offscreen panel ==\n'
# Redirect the visual harness's fixed output directory in this temporary copy.
sed 's@"/tmp/xl-desktop-lyrics-visual-tests"@CommandLine.arguments[1]@' \
  "$sdk/visual-tests/RunTests.swift" > "$work/RunTests.swift"
xcrun swiftc -parse-as-library -O \
  "$sdk/Receiver.swift" "$sdk/Panel.swift" "$work/RunTests.swift" \
  -o "$work/panel-tests"
"$work/panel-tests" "$work/panel-pngs"
xcrun swiftc -parse-as-library "$sdk/Receiver.swift" "$sdk/Panel.swift" \
  "$sdk/IslandSurfaceShape.swift" "$sdk/LyricsOverlays.swift" "$sdk/tests/OverlayHarness.swift" \
  -o "$work/overlay-tests"
"$work/overlay-tests" "$work/panel-pngs"

cd "$root/apps/xl_music"
if [[ -f tool/mac_audio_fallback_test.dart ]]; then
  printf '\n== AudioToolbox fallback, decode only ==\n'
  dart --packages="$packages" tool/mac_audio_fallback_test.dart
else
  printf '\nSkipping AudioToolbox fallback test (entry not present).\n'
fi

printf '\n== Flutter offline regression ==\n'
test_files=(
  test/accounts_test.dart
  test/accounts_loopback_test.dart
  test/account_page_test.dart
  test/desktop_lyrics_test.dart
  test/playback_catalog_test.dart
  test/playback_engine_test.dart
  test/collection_store_test.dart
  test/cover_store_test.dart
  test/music_workspace_ui_test.dart
)
if [[ -f tool/mac_performance_test.dart ]]; then
  test_files+=(tool/mac_performance_test.dart)
else
  printf 'Skipping offscreen performance test (entry not present).\n'
fi
flutter --no-version-check --suppress-analytics test --no-pub --reporter expanded "${test_files[@]}"
