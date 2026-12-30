#!/usr/bin/env bash
# End-to-end checks on a disposable, already booted emulator. The harness
# has a different application ID. No installed XLMusic account is accessed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export ANDROID_HOME="$sdk"
export PATH="$sdk/platform-tools:$HOME/.local/share/xlmusic/flutter/bin:$HOME/.cargo/bin:$PATH"
if [[ -x "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java" ]]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
serial="${1:-}"
[[ "$serial" =~ ^emulator-[0-9]+$ ]] || {
  echo 'Usage: scripts/check-android.sh emulator-5554 [--online]' >&2
  exit 64
}
xl_emulator() { adb -s "$serial" "$@"; }
[[ "$(xl_emulator shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]] || {
  echo 'This check requires a disposable emulator.' >&2
  exit 1
}
abi="$(xl_emulator shell getprop ro.product.cpu.abi | tr -d '\r')"
case "$abi" in
  arm64-v8a) target=android-arm64 ;;
  x86_64) target=android-x64 ;;
  *) echo 'Use a 64-bit emulator.' >&2; exit 1 ;;
esac
pkg=com.xinglanzhenke.xl_music.probe
work="$(mktemp -d "${TMPDIR:-/tmp}/xl-android-check.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
online=false
if [[ "${2:-}" == "--online" ]]; then online=true; fi
if [[ "${XL_PROBE_SKIP_BUILD:-}" != 1 ]]; then
  ./scripts/xl build apk --debug --no-pub --target-platform "$target" --target tool/android_probe.dart \
    --dart-define=XL_ONLINE_QR_PROBE="$online"
fi
apk=apps/xl_music/build/app/outputs/flutter-apk/app-debug.apk
aapt="$(find "$sdk/build-tools" -type f -name aapt | sort | tail -1)"
"$aapt" dump badging "$apk" > "$work/package"
grep -Fq "package: name='$pkg'" "$work/package" || {
  echo 'Expected the isolated probe, skipping installation.' >&2
  exit 1
}
dart apps/xl_music/tool/android_formats.dart "$work/formats"
xl_emulator install -r "$apk"
xl_emulator shell am force-stop "$pkg"
xl_emulator shell run-as "$pkg" mkdir -p files/formats
for fixture in "$work"/formats/*; do
  file="$(basename "$fixture")"
  [[ "$file" =~ ^[a-zA-Z0-9_.-]+$ ]]
  xl_emulator shell -T "run-as $pkg sh -c 'cat > files/formats/$file'" < "$fixture"
done
xl_emulator shell am start -W -n "$pkg/com.xinglanzhenke.xl_music.ProbeActivity"
pid="$(xl_emulator shell pidof "$pkg" | tr -d '\r')"
[[ "$pid" =~ ^[0-9]+$ ]]
for ((i=0; i<120; ++i)); do
  xl_emulator logcat --pid="$pid" -d -s flutter:I AndroidRuntime:E > "$work/log"
  if grep -Eq 'XL-PROBE (DONE|ABORT)|FATAL EXCEPTION' "$work/log"; then break; fi
  sleep 2
done
grep -Eo 'XL-PROBE .*|FATAL EXCEPTION.*' "$work/log" || true
xl_emulator shell am force-stop "$pkg"
grep -q 'XL-PROBE DONE failures=0' "$work/log"
if [[ "$online" == true ]]; then
  for method in app qq wechat kugou douyin; do
    grep -Fq "XL-PROBE PASS qr-$method" "$work/log" || {
      echo "Missing online check for $method. Rebuild the probe with --online." >&2
      exit 1
    }
  done
fi
