#!/bin/bash
set -euo pipefail
# Supply the framework from the pinned SwiftPM binary distribution, with headers.
[[ $# == 1 && -f "$1/Headers/Sparkle.h" ]] || {
  echo "Usage: $0 /path/to/Sparkle.framework" >&2
  exit 2
}
framework=$(cd "$1" && pwd -P)
root=$(cd "$(dirname "$0")/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/xl-update-test.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
bundle="$work/UpdateProbe.bundle"
exe="$bundle/Contents/MacOS/UpdateProbe"
id=com.xinglanzhenke.xlmusic.acceptance.updates
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Frameworks"
ditto "$framework" "$bundle/Contents/Frameworks/Sparkle.framework"
# A public-only test key. No keychain, private key or installed app is accessed.
sed -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/'"$id"'/g' -e 's/$(PRODUCT_NAME)/UpdateProbe/g' \
    -e 's/$(EXECUTABLE_NAME)/UpdateProbe/g' -e 's/$(FLUTTER_BUILD_NUMBER)/1/g' \
    -e 's/$(FLUTTER_BUILD_NAME)/1.0.0/g' -e 's/$(MACOSX_DEPLOYMENT_TARGET)/12.0/g' \
    -e 's/$(XLMUSIC_UPDATE_PUBLIC_KEY)/ERERERERERERERERERERERERERERERERERERERERERE=/g' \
    "$root/Runner/Info.plist" > "$bundle/Contents/Info.plist"
plutil -insert LSBackgroundOnly -bool true "$bundle/Contents/Info.plist"
sed 's/$(PRODUCT_BUNDLE_IDENTIFIER)/'"$id"'/g' "$root/Runner/Release.entitlements" > "$work/entitlements.plist"
xcrun swiftc -parse-as-library -swift-version 5 -warnings-as-errors -O -whole-module-optimization -Xlinker -dead_strip \
  -target "$(uname -m)-apple-macosx12.0" -module-cache-path "$work/cache" \
  -F "$(dirname "$framework")" -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  "$root/Runner/UpdateInstaller.swift" "$root/Runner/UpdateRelay.swift" \
  "$root/Runner/AccountPolicy.swift" "$root/Runner/AccountKeychain.swift" \
  "$root/UpdateTests/Acceptance.swift" -o "$exe"
symbols=$(nm -u "$exe")
if grep -Eq '_(SecItem|SecKeychain)' <<< "$symbols"; then
  echo "The fixture must not link to live keychain operations." >&2
  exit 1
fi
codesign --force --sign - --timestamp=none --entitlements "$work/entitlements.plist" "$bundle"
codesign --verify --deep --strict "$bundle"
env -i "$exe"
