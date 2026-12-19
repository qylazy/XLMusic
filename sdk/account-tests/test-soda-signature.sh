#!/bin/sh
set -eu

# Run on a Mac with the official app installed at /Applications/汽水音乐.app.
# Additional arguments are paths to installed apps that must be rejected.
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/xlmusic-soda-signature.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT

fake_app="$build_dir/汽水音乐.app"
printf 'com.soda.music\n' > "$fake_app"

cat > "$build_dir/main.swift" <<'SWIFT'
import Foundation

func expectSignature(_ path: String, expected: Bool) {
  guard FileManager.default.fileExists(atPath: path) else {
    fputs("FAIL missing fixture: \(path)\n", stderr)
    exit(EXIT_FAILURE)
  }
  let actual = SodaClient.hasOfficialSignature(URL(fileURLWithPath: path))
  guard actual == expected else {
    fputs("FAIL \(path): expected \(expected), got \(actual)\n", stderr)
    exit(EXIT_FAILURE)
  }
  print("PASS \(path): \(actual)")
}

expectSignature("/Applications/汽水音乐.app", expected: true)
expectSignature("/System/Applications/App Store.app", expected: false)
expectSignature("/System/Applications/TextEdit.app", expected: false)
for path in CommandLine.arguments.dropFirst() {
  expectSignature(path, expected: false)
}
SWIFT

xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx12.0" \
  "$root/apps/xl_music/macos/Runner/AccountPolicy.swift" \
  "$build_dir/main.swift" -o "$build_dir/soda-signature-tests"

"$build_dir/soda-signature-tests" "$fake_app" "$@"
