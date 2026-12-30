#!/usr/bin/env bash
# Local ARM64 acceptance package. Reuse this machine's private signing identity
# across installs. Production keys are never read by this script by default.
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
if [[ -x "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java" ]]; then
  export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
export PATH="${JAVA_HOME:+$JAVA_HOME/bin:}$HOME/.cargo/bin:$HOME/.local/share/xlmusic/flutter/bin:$PATH"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-3}"
export GRADLE_OPTS="${GRADLE_OPTS:-} -Dorg.gradle.workers.max=3"
identity="${XL_ANDROID_SIGNING_DIR:-$HOME/.local/share/xlmusic/android-signing}"
if [[ ! -d "$identity" ]]; then
  mkdir -p "$identity"
fi
export XL_ANDROID_KEYSTORE="$identity/local.p12"
export XL_ANDROID_PASSWORD_FILE="$identity/signing.pass"
if [[ ! -e "$XL_ANDROID_KEYSTORE" && ! -e "$XL_ANDROID_PASSWORD_FILE" ]]; then
  openssl rand -hex 32 > "$XL_ANDROID_PASSWORD_FILE"
  keytool -genkeypair -keystore "$XL_ANDROID_KEYSTORE" -storetype PKCS12 \
    -storepass:file "$XL_ANDROID_PASSWORD_FILE" -keypass:file "$XL_ANDROID_PASSWORD_FILE" \
    -alias xlmusic -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=XLMusic Local Android" -noprompt
fi
[[ -f "$XL_ANDROID_KEYSTORE" && -f "$XL_ANDROID_PASSWORD_FILE" ]] || {
  printf 'Restore the existing local signing files from your private backup.\n' >&2
  exit 1
}
version="$(awk '/^version:/ {print $2; exit}' apps/xl_music/pubspec.yaml)"
# Android acceptance builds already shipped through 0.5.1+24.
if [[ "$version" == "0.6.0+20" ]]; then
  XL_ANDROID_BUILD_NUMBER="${XL_ANDROID_BUILD_NUMBER:-25}"
fi
# A local Android iteration can upgrade a previous acceptance build without
# changing the shared desktop release version.
if [[ -n "${XL_ANDROID_BUILD_NUMBER:-}" ]]; then
  [[ "$XL_ANDROID_BUILD_NUMBER" =~ ^[1-9][0-9]{0,8}$ ]] || {
    printf 'Expected a positive Android build number.\n' >&2
    exit 1
  }
  version="${version%+*}+$XL_ANDROID_BUILD_NUMBER"
  set -- "$@" "--build-number=$XL_ANDROID_BUILD_NUMBER" "--dart-define=XL_ANDROID_VERSION=$version"
fi
output="${XL_ANDROID_OUTPUT_DIR:-$root/dist/android}"
# The release manifest permits portable filename characters only.
target="$output/XLMusic-${version/+/-}-arm64-v8a.apk"
mkdir -p "$output"
# Reuse only the documented public trust anchor. Never import other defines
# from a desktop build, let alone a signing seed or a user's login details.
public="$HOME/Library/Application Support/XLMusic-Release/defines.json"
if [[ -f "$public" && " $* " != *" --dart-define-from-file"* &&
      " $* " != *"XL_GITHUB_"* && " $* " != *"XL_UPDATE_PUBLIC_KEY"* ]]; then
  public_key="$(python3 - "$public" <<'PYTHON'
import base64
import json
import sys
with open(sys.argv[1], encoding="utf8") as stream:
    config = json.load(stream)
if config.get("XL_GITHUB_REPO") == "qylazy/XLMusic" and str(config.get("XL_GITHUB_PRIVATE")).lower() == "false":
    key = config["XL_UPDATE_PUBLIC_KEY"]
    if len(base64.b64decode(key, validate=True)) != 32:
        raise SystemExit("Invalid public update key")
    print(key)
PYTHON
)"
  if [[ -n "$public_key" ]]; then
    set -- "$@" --dart-define=XL_GITHUB_REPO=qylazy/XLMusic "--dart-define=XL_UPDATE_PUBLIC_KEY=$public_key"
  fi
fi
./scripts/xl build apk --release --split-per-abi --target-platform android-arm64 "$@"
src=apps/xl_music/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
signer="$(find "$ANDROID_HOME/build-tools" -name apksigner -type f | sort | tail -1)"
"$signer" verify --verbose --print-certs "$src"
python3 scripts/check-android-apk.py "$src" "$(dirname "$signer")/aapt" "$version"
cp "$src" "$target"
(cd "$output" && shasum -a 256 "$(basename "$target")" > "$(basename "$target").sha256")
printf 'Verified %s\n' "$target"
