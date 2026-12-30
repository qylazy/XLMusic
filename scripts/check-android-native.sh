#!/usr/bin/env bash
# Exercise platform services and package verification on an isolated emulator.
# The in-place upgrade fixture and media session belong to .probe only.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export ANDROID_HOME="$sdk"
export PATH="$sdk/platform-tools:$HOME/.local/share/xlmusic/flutter/bin:$HOME/.cargo/bin:$PATH"
if [[ -x "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java" ]]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
export GRADLE_OPTS="${GRADLE_OPTS:-} -Dorg.gradle.workers.max=3"
serial="${1:-}"
[[ "$serial" =~ ^emulator-[0-9]+$ ]] || { echo 'Usage: scripts/check-android-native.sh emulator-5554' >&2; exit 64; }
xl_emulator() { adb -s "$serial" "$@"; }
[[ "$(xl_emulator shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]] || exit 1
case "$(xl_emulator shell getprop ro.product.cpu.abi | tr -d '\r')" in
  arm64-v8a) target=android-arm64 ;;
  x86_64) target=android-x64 ;;
  *) echo 'Use a 64-bit emulator.' >&2; exit 1 ;;
esac
pkg=com.xinglanzhenke.xl_music.probe
component="$pkg/com.xinglanzhenke.xl_music.PlayerAccess"
work="$(mktemp -d "${TMPDIR:-/tmp}/xl-android-native.XXXXXX")"
wait_for_listener() {
  local expected=$1 enabled current attempt
  for ((attempt=0;attempt<50;++attempt)); do
    current="$(xl_emulator shell settings get secure enabled_notification_listeners | tr -d '\r')" || return 1
    enabled=0
    if [[ ":$current:" == *":$component:"* ]]; then enabled=1; fi
    if [[ "$enabled" == "$expected" ]]; then return 0; fi
    sleep 0.1
  done
  echo 'Temporary media-session permission did not settle.' >&2
  return 1
}
cleanup() {
  if [[ "${granted:-}" == legacy ]]; then
    # Older AOSP images do not implement cmd notification. Undo the one
    # temporary test grant without overwriting other simultaneous changes.
    current="$(xl_emulator shell settings get secure enabled_notification_listeners | tr -d '\r')"
    if [[ "$current" == "$temporary" ]]; then
      if [[ -z "$previous" || "$previous" == null ]]; then
        xl_emulator shell settings delete secure enabled_notification_listeners >/dev/null
      else
        xl_emulator shell settings put secure enabled_notification_listeners "$previous"
      fi
    fi
  elif [[ "${granted:-}" == 1 ]]; then
    xl_emulator shell cmd notification disallow_listener "$component" || true
  fi
  if [[ "${copied:-}" == 1 ]]; then
    xl_emulator shell run-as "$pkg" rm -f files/upgrade-test.apk || true
  fi
  rm -rf -- "$work"
  if [[ -n "${granted:-}" ]]; then wait_for_listener 0 || exit 1; fi
}
trap cleanup EXIT
aapt="$(find "$sdk/build-tools" -type f -name aapt | sort | tail -1)"
check_package() {
  "$aapt" dump badging "$1" > "$work/package"
  grep -Fq "package: name='$2'" "$work/package" || { echo 'Wrong test package.' >&2; exit 1; }
}
apk=apps/xl_music/build/app/outputs/flutter-apk/app-debug.apk
tests=apps/xl_music/build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
# Build an actual second signed APK, but inspect it without installing it.
build_probe() {
  ./scripts/xl build apk --debug --no-pub --target-platform "$target" --target tool/android_probe.dart \
    --build-name "$1" --build-number "$2"
  check_package "$apk" "$pkg"
}
build_probe 0.6.0 20
cp "$apk" "$work/next.apk"
build_probe 0.5.1 19
(cd apps/xl_music/android && ./gradlew -Ptarget=tool/android_probe.dart \
  -Ptarget-platform="$target" :app:assembleDebugAndroidTest --console=plain)
check_package "$tests" "$pkg.test"
xl_emulator install -r -d "$apk"
xl_emulator install -r "$tests"
xl_emulator shell am force-stop "$pkg"
copied=1
xl_emulator shell -T "run-as $pkg sh -c 'mkdir -p files; cat > files/upgrade-test.apk'" < "$work/next.apk"
previous="$(xl_emulator shell settings get secure enabled_notification_listeners | tr -d '\r')"
if ! tr ':' '\n' <<< "$previous" | grep -Fxq "$component"; then
  # AOSP prints the supported commands but can exit 255 for "help".
  help="$(xl_emulator shell cmd notification help 2>&1 || true)"
  if grep -Eq '^[[:space:]]*allow_listener[[:space:]]' <<< "$help"; then
    granted=1
    xl_emulator shell cmd notification allow_listener "$component"
  else
    temporary="$component"
    if [[ -n "$previous" && "$previous" != null ]]; then
      [[ "$previous" =~ ^[a-zA-Z0-9./_:]+$ ]] || exit 1
      temporary="$previous:$component"
    fi
    granted=legacy
    xl_emulator shell settings put secure enabled_notification_listeners "$temporary"
  fi
  wait_for_listener 1
fi
xl_emulator shell am instrument -w "$pkg.test/androidx.test.runner.AndroidJUnitRunner" | tee "$work/tests"
grep -Eq '^OK \([1-9][0-9]* tests?\)' "$work/tests"
