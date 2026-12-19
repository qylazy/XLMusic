#!/bin/bash
set -euo pipefail

fail() {
  printf 'package-macos: %s\n' "$*" >&2
  exit 1
}

if [[ $# != 2 || -z "$1" || -z "$2" ]]; then
  printf 'Usage: %s <XLMusic.app> <output-directory>\n' "$0" >&2
  exit 2
fi

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
app=${1%/}
release=$("$script_dir/verify-macos.sh" "$app")
app=$(cd -- "$app" && pwd -P)
dmg="XLMusic-${release/+/-}-macos-universal.dmg"
checksum="$dmg.sha256"

out=$2
[[ "$out" == /* ]] || out="$PWD/$out"
ancestor=$out
while [[ ! -e "$ancestor" && ! -L "$ancestor" ]]; do
  ancestor=$(dirname -- "$ancestor")
done
ancestor=$(cd -- "$ancestor" && pwd -P)
[[ "$ancestor/" != "$app/"* ]] || fail 'The output directory must be outside the input app'
mkdir -p -- "$out"
out=$(cd -- "$out" && pwd -P)
[[ "$out/" != "$app/"* ]] || fail 'The output directory must be outside the input app'

for name in "$dmg" "$checksum"; do
  [[ ! -e "$out/$name" && ! -L "$out/$name" ]] || fail "Output already exists at $out/$name"
done

work=$(mktemp -d "$out/.xlmusic-package.XXXXXX")
published=0
cleanup() {
  if [[ "$published" == 0 ]]; then
    local name
    for name in "$dmg" "$checksum"; do
      if [[ "$out/$name" -ef "$work/$name" ]]; then
        rm -f -- "$out/$name"
      fi
    done
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

payload="$work/payload"
mkdir "$payload"
ditto "$app" "$payload/XLMusic.app"
ln -s /Applications "$payload/Applications"
hdiutil create -srcfolder "$payload" -volname XLMusic -fs HFS+ -format UDZO "$work/$dmg" >&2
"$script_dir/verify-macos.sh" "$work/$dmg" > /dev/null
(
  cd -- "$work"
  shasum -a 256 "$dmg" > "$checksum"
)

# The image appears last. Hard links make each publication atomic and refuse existing names.
ln "$work/$checksum" "$out/" || fail "Could not publish $out/$checksum"
ln "$work/$dmg" "$out/" || fail "Could not publish $out/$dmg"
published=1
printf '%s\n' "$out/$dmg" "$out/$checksum"
