#!/bin/bash
set -euo pipefail
export PATH="$HOME/.cargo/bin:$PATH"
cd "$SRCROOT/../../.."
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
profile=debug
flags=()
if [[ "$CONFIGURATION" != Debug ]]; then
  profile=release
  flags+=(--release)
fi

: "${MACOSX_DEPLOYMENT_TARGET:?Xcode must provide the Runner deployment target}"
: "${ARCHS:?Xcode must provide the Runner architectures}"
swift_sources=(sdk/desktop-lyrics/*.swift)
if [[ ! -f "${swift_sources[0]}" ]]; then
  echo 'Missing desktop lyrics helper sources in sdk/desktop-lyrics' >&2
  exit 1
fi
sdk_path=$(xcrun --sdk "${SDKROOT:-macosx}" --show-sdk-path)
mkdir -p "$TARGET_TEMP_DIR"
work=$(mktemp -d "$TARGET_TEMP_DIR/xl-helpers.XXXXXX")
trap 'rm -rf -- "$work"' EXIT

worker_binaries=()
lyrics_binaries=()
for arch in $ARCHS; do
  case "$arch" in
    arm64) triple=aarch64-apple-darwin ;;
    x86_64) triple=x86_64-apple-darwin ;;
    *) echo "Unsupported architecture $arch" >&2; exit 1 ;;
  esac
  cargo build --locked -p xl-source-worker --target "$triple" ${flags[@]+"${flags[@]}"}
  worker_binaries+=("$CARGO_TARGET_DIR/$triple/$profile/xl-source-worker")
  lyrics_binary="$work/xl-lyrics-desktop-$arch"
  xcrun swiftc -parse-as-library -O -sdk "$sdk_path" \
    -target "$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
    "${swift_sources[@]}" -o "$lyrics_binary"
  lyrics_binaries+=("$lyrics_binary")
done

lipo -create "${worker_binaries[@]}" -output "$work/xl-source-worker"
lipo -create "${lyrics_binaries[@]}" -output "$work/xl-lyrics-desktop"

signing_flags=(--force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}")
if [[ "${ENABLE_HARDENED_RUNTIME:-NO}" == YES ]]; then
  signing_flags+=(--options runtime)
fi
for helper in xl-source-worker xl-lyrics-desktop; do
  codesign "${signing_flags[@]}" \
    --entitlements "$SRCROOT/Runner/Worker.entitlements" "$work/$helper"
done

output_dir="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH"
mkdir -p "$output_dir"
mv -f "$work/xl-source-worker" "$work/xl-lyrics-desktop" "$output_dir/"
