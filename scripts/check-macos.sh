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
printf '\n== Local audio analysis, synthetic tones and pulses ==\n'
xcrun swiftc -O macos/Runner/LocalAudioAnalysis.swift tool/local_audio_test.swift \
  -o "$work/local-audio-test"
"$work/local-audio-test" "$work/feature-fixtures"
cargo build --locked -p xl_core
FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR="${CARGO_TARGET_DIR:-$root/target}/debug" \
  dart --packages="$packages" tool/check_desktop_features.dart "$work/feature-fixtures"

if [[ -f tool/mac_audio_fallback_test.dart ]]; then
  printf '\n== AudioToolbox fallback, decode only ==\n'
  if command -v ffmpeg >/dev/null 2>&1; then
    # Supply the optional compatibility cases without needing a real song.
    mkdir "$work/tones"
    ffmpeg -v error -nostdin -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=1' \
      -ac 2 -c:a pcm_s16be "$work/tones/compat.caf" \
      -ac 2 -c:a eac3 -b:a 192k "$work/tones/compat.eac3"
    dart --packages="$packages" tool/mac_audio_fallback_test.dart "$work/tones"
  else
    dart --packages="$packages" tool/mac_audio_fallback_test.dart
  fi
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
  test/local_learning_replay_test.dart
  test/sense_daily_sources_test.dart
  test/sense_learning_replay_test.dart
  test/sense_memory_test.dart
  tool/sense_performance_test.dart
)
if [[ -f tool/mac_performance_test.dart ]]; then
  test_files+=(tool/mac_performance_test.dart)
else
  printf 'Skipping offscreen performance test (entry not present).\n'
fi
flutter --no-version-check --suppress-analytics test --no-pub --reporter expanded \
  ${XL_TEST_JOBS:+"--concurrency=$XL_TEST_JOBS"} "${test_files[@]}"
