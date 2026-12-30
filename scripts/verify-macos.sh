#!/bin/bash
set -euo pipefail

fail() {
  printf 'verify-macos: %s\n' "$*" >&2
  exit 1
}

if [[ $# != 1 ]]; then
  printf 'Usage: %s <XLMusic.app | image.dmg>\n' "$0" >&2
  exit 2
fi

root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
entitlements="$root/apps/xl_music/macos/Runner"
expected_release=$(awk '$1 == "version:" { print $2 }' "$root/apps/xl_music/pubspec.yaml")
[[ "$expected_release" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]] || fail 'Invalid pubspec version'
input=${1%/}
[[ "$input" == /* ]] || input="$PWD/$input"

work=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-verify.XXXXXX")
mount_dir=''
cleanup() {
  if [[ -n "$mount_dir" && -d "$mount_dir" ]]; then
    local mount_device work_device
    mount_device=$(stat -f '%d' "$mount_dir") || exit 1
    work_device=$(stat -f '%d' "$work") || exit 1
    if [[ "$mount_device" != "$work_device" ]]; then
      hdiutil detach "$mount_dir" >&2 || hdiutil detach -force "$mount_dir" >&2 || {
        printf 'verify-macos: Could not detach %s\n' "$mount_dir" >&2
        exit 1
      }
    fi
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

require_universal() {
  local binary=$1 architectures
  architectures=$(lipo -archs "$binary") || fail "Could not read architectures in $binary"
  case "$architectures" in
    'arm64 x86_64'|'x86_64 arm64') ;;
    *) fail "Expected arm64 and x86_64 in $binary, found $architectures" ;;
  esac
}

require_entitlements() {
  local code=$1 expected=$2 arch
  # Xcode expands the two Sparkle Mach service names at signing time.
  sed 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.xinglanzhenke.xlMusic/g' "$expected" \
    | plutil -convert json -r -o "$work/expected.json" -
  for arch in arm64 x86_64; do
    if ! codesign --display --architecture "$arch" --entitlements :- "$code" \
      > "$work/entitlements.plist" 2> "$work/codesign.log"; then
      cat "$work/codesign.log" >&2
      fail "Could not read signed entitlements for $arch in $code"
    fi
    plutil -convert json -r -o "$work/actual.json" "$work/entitlements.plist" \
      || fail "Missing or invalid signed entitlements for $arch in $code"
    cmp -s "$work/expected.json" "$work/actual.json" \
      || fail "Signed entitlements for $arch in $code differ from ${expected##*/}"
  done
}

require_updater() {
  local app=$1 info="$1/Contents/Info.plist" key name helper team helper_team
  local framework="$1/Contents/Frameworks/Sparkle.framework"
  local base="$framework/Versions/B"
  [[ -f "$base/Sparkle" && ! -L "$framework" && ! -L "$base" ]] \
    || fail 'Missing embedded Sparkle framework'
  [[ "$(plutil -extract CFBundleIdentifier raw "$base/Resources/Info.plist")" == org.sparkle-project.Sparkle &&
     "$(plutil -extract CFBundleShortVersionString raw "$base/Resources/Info.plist")" == 2.11.0 ]] \
    || fail 'Unexpected Sparkle distribution'
  [[ -s "$app/Contents/Resources/Sparkle-LICENSE.txt" ]] || fail 'Missing Sparkle license'
  for name in SUEnableInstallerLauncherService SUVerifyUpdateBeforeExtraction; do
    [[ "$(plutil -extract "$name" raw -expect bool "$info")" == true ]] || fail "Missing $name"
  done
  for name in SUAllowsKeyRotationBeforeExtraction SUAllowsPackageUpdates SUEnableAutomaticChecks \
      SUAllowsAutomaticUpdates SUAutomaticallyUpdate SUSendProfileInfo SUShowReleaseNotes; do
    [[ "$(plutil -extract "$name" raw -expect bool "$info")" == false ]] || fail "Unexpected $name"
  done
  key=$(plutil -extract SUPublicEDKey raw -expect string "$info") || fail 'Missing update key field'
  if [[ -n "$key" ]]; then
    [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ && "$key" != AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= &&
      "$(printf '%s' "$key" | base64 -D | base64)" == "$key" ]] || fail 'Invalid update public key'
  fi
  if [[ -n "${XLMUSIC_UPDATE_PUBLIC_KEY:-}" && "$key" != "$XLMUSIC_UPDATE_PUBLIC_KEY" ]]; then
    fail 'Release build does not contain the expected update public key'
  fi
  team=$(codesign -dvv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
  [[ -n "$team" ]] || fail 'Could not read application signing team'
  for helper in "$framework" "$base/Autoupdate" "$base/Updater.app" \
      "$base/XPCServices/Installer.xpc" "$base/XPCServices/Downloader.xpc"; do
    codesign --verify --strict --all-architectures "$helper"
    helper_team=$(codesign -dvv "$helper" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    [[ "$helper_team" == "$team" ]] || fail "Signing team mismatch in $helper"
  done
}

verify_app() {
  local app=$1 info="$1/Contents/Info.plist" executables="$1/Contents/MacOS"
  local version build bundle_id executable package_type helper data_path binary file_type
  [[ "${app##*/}" == XLMusic.app && -d "$app" && ! -L "$app" ]] \
    || fail "Expected a real XLMusic.app bundle at $app"

  version=$(plutil -extract CFBundleShortVersionString raw -expect string "$info")
  build=$(plutil -extract CFBundleVersion raw -expect string "$info")
  bundle_id=$(plutil -extract CFBundleIdentifier raw -expect string "$info")
  executable=$(plutil -extract CFBundleExecutable raw -expect string "$info")
  package_type=$(plutil -extract CFBundlePackageType raw -expect string "$info")
  [[ "$version+$build" == "$expected_release" ]] \
    || fail "Expected version $expected_release, found $version+$build in $app"
  [[ "$bundle_id" == com.xinglanzhenke.xlMusic && "$executable" == XLMusic && "$package_type" == APPL ]] \
    || fail "Unexpected bundle identifier, executable or package type in $info"

  # Only each shipped plugin asset belongs in a release. Keep rejecting
  # user-installed plugins, including copies of Sense at any other path.
  local sense="$app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/assets/plugins/sense.xlplugin"
  [[ -f "$sense" && ! -L "$sense" ]] && cmp -s "$root/apps/xl_music/assets/plugins/sense.xlplugin" "$sense" \
    || fail 'Missing or unexpected XL Sense plugin'
  local classifier="${sense%/*}/classifier.xlplugin"
  [[ -f "$classifier" && ! -L "$classifier" ]] && cmp -s "$root/apps/xl_music/assets/plugins/classifier.xlplugin" "$classifier" \
    || fail 'Missing or unexpected classifier plugin'
  find "$app" \( -iname '*.sqlite*' -o -iname '*.db' -o -iname '*.db-wal' \
    -o -iname '*.db-shm' -o -iname '*.db-journal' -o -iname '*.xlplugin*' \
    -o -iname 'appearance.txt' -o -iname 'collections.json' -o -iname 'playback.json' \
    -o -iname 'desktop-lyrics-v1.json' \
    -o -iname 'com.xinglanzhenke.xlmusic.plist' \
    -o \( -type d \( -iname 'Application Support' -o -iname 'Containers' -o -iname 'sources' \
      -o -iname 'source-cache' -o -iname 'source-state' -o -iname 'lyrics' -o -iname 'imports' \
      -o -iname 'accounts-v1' -o -iname 'ai-connections-v1' \) \) \) -print0 > "$work/data-files"
  while IFS= read -r -d '' data_path; do
    [[ "$data_path" == "$sense" || "$data_path" == "$classifier" ]] || fail "Found user data in the app bundle at $data_path"
  done < "$work/data-files"

  for helper in XLMusic xl-source-worker xl-lyrics-desktop; do
    binary="$executables/$helper"
    [[ -f "$binary" && -x "$binary" && ! -L "$binary" ]] || fail "Missing executable $binary"
    require_universal "$binary"
  done
  codesign --verify --deep --strict --all-architectures "$app"
  require_entitlements "$app" "$entitlements/Release.entitlements"
  require_updater "$app"
  for helper in xl-source-worker xl-lyrics-desktop; do
    binary="$executables/$helper"
    codesign --verify --strict --all-architectures "$binary"
    require_entitlements "$binary" "$entitlements/Worker.entitlements"
  done

  find "$app/Contents" -type f \( -perm +111 -o -name '*.dylib' -o -name '*.so' \) \
    -print0 > "$work/code-files"
  while IFS= read -r -d '' binary; do
    case "$binary" in
      "$executables/XLMusic"|"$executables/xl-source-worker"|"$executables/xl-lyrics-desktop") continue ;;
    esac
    file_type=$(file -b "$binary")
    if [[ "$file_type" == Mach-O* ]]; then
      require_universal "$binary"
    fi
  done < "$work/code-files"
}

case "$input" in
  *.app) verify_app "$input" ;;
  *.dmg)
    [[ -f "$input" ]] || fail "Missing disk image $input"
    hdiutil verify "$input" >&2
    mount_dir="$work/mount"
    mkdir "$mount_dir"
    hdiutil attach -nobrowse -noautoopen -noautoopenro -readonly -mountpoint "$mount_dir" "$input" >&2
    shopt -s nullglob dotglob
    entries=("$mount_dir"/*)
    [[ ${#entries[@]} == 2 && -L "$mount_dir/Applications" \
      && "$(readlink "$mount_dir/Applications")" == /Applications ]] \
      || fail 'Expected only XLMusic.app and an Applications link inside the image'
    verify_app "$mount_dir/XLMusic.app"
    ;;
  *) fail 'Expected a .app bundle or .dmg image' ;;
esac

cleanup
trap - EXIT
printf '%s\n' "$expected_release"
