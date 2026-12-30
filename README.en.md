<p align="center">
  <img src="apps/xl_music/assets/branding/xlmusic-app-icon.png" width="96" alt="XLMusic app icon">
</p>

# XLMusic

[简体中文](README.md) · **English**

XLMusic is a free, open-source music player that keeps your library on your device. Organize local albums and playlists from multiple services, follow synced lyrics, or ask XL Sense to put together a mix and see why each song made the cut.

[Download](#download-and-install) · [Plugin development](#plugin-development) · [Build from source](#build-from-source) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [GPL-3.0](LICENSE)

**The official app is free, with no ads or membership fees.** Local playback works offline without an account. Bring your own music. The app does not supply unauthorized recordings. Music and AI services may require separate accounts, permissions, or paid subscriptions.

![Dark player with word highlighting and bilingual lyrics](docs/screenshots/lyrics.png)

| Local library | XL Sense recommendations |
| --- | --- |
| ![Library in light mode](docs/screenshots/library.png) | ![Preview of an XL Sense mix](docs/screenshots/sense.png) |

These screenshots use demo tracks rendered in offscreen UI tests. The linked technical guides are primarily in Chinese.

## Download and install

Download the [Windows x64 build](https://github.com/qylazy/XLMusic/releases/latest) or the [universal macOS build for Apple silicon and Intel Macs](https://github.com/qylazy/XLMusic/releases/tag/v0.6.0). Linux and iOS builds are available from source. Account support, desktop integration, and plugins vary by platform.

**Android ARM64** · [Download the APK](https://github.com/qylazy/XLMusic/releases/download/v0.6.0/XLMusic-0.6.0-25-arm64-v8a.apk) for Android 7.0 or later. The app checks daily by default. Confirm installation in the system dialog.

**Windows x64** · [Download the installer](https://github.com/qylazy/XLMusic/releases/download/v0.6.2/XLMusic-Setup-0.6.2-windows-x64.exe) for a Start menu entry, optional desktop shortcut and Windows uninstaller. The portable ZIP remains available. Both editions support in-app updates. See the [Windows guide](docs/windows.md).

**macOS**

1. Download `XLMusic-…-macos-universal.zip` from the release assets. The app reads the update manifest automatically.
2. Unzip the archive and drag XLMusic to Applications. Open **Local music** and choose music files or add a folder.
3. Under **Settings → Appearance → Interface language**, choose English, Simplified Chinese, or the system language. The **About and updates** section shows the installed version and lets you check for updates or turn off automatic checks.

If you used a private test build, install the public build manually once. XLMusic checks daily by default and asks before downloading, verifying, and installing an update.

## Features

| Feature | What you can do |
| --- | --- |
| Library | Scan folders, browse by artist or album, and manage playlists and the queue. [Audio formats](docs/formats.md) · [Transitions](docs/player-settings.md) |
| Playlist check | Find missing copies and compare versions without changing the original playlist. Rediscover favorites or reorder the upcoming queue with fewer repeats. [Guide in Chinese](docs/playlist-care.md) |
| Lyrics | Follow lines or individual words. Select a line to seek. On Mac, use the desktop overlay or the island at the top of the screen. [Lyrics sources](docs/lyrics.md) · [Desktop controls](docs/desktop-lyrics.md) |
| XL Sense | Describe a mix, preview recommendations, and refine your music profile with listening history and feedback. [Music memory](docs/sense.md) |
| Connected services | Connect your own accounts on Mac, browse favorites and playlists, and search with ⌘K. [Services](docs/accounts.md) · [Sessions](docs/account-sessions.md) |
| Plugins | Extend the catalog, interface, audio sources, or track classification. [SDK](sdk/typescript/README.md) · [Examples](sdk/examples/) |

## Data and permissions

Local playback does not require AI. Online lyrics, catalog search, and AI analysis can send search terms, track metadata, or listening history you choose to share to the corresponding service. Review the destination and data before enabling a service. Install plugins only from sources you trust and review their permissions.

## Plugin development

Desktop plugins are UTF-8 JSON files with the `.xlplugin` extension. Start with the [TypeScript SDK](sdk/typescript/README.md) and associate the [JSON Schema](sdk/typescript/xlplugin.schema.json) with these files in your editor. Leave `$schema` out of the package.

| API | Purpose | Builder and example |
| --- | --- | --- |
| v1 | Resolve a track URL from title, artist, and quality | [`packageSource`](sdk/examples/bach.mts) |
| v2 | Add catalog browsing, search, and playback | [`packagePlatform`](sdk/examples/strings.mts) |
| v2 | Customize navigation, playlist tabs, or track menus | [`packageWorkspace`](sdk/examples/studio.xlplugin) |
| v2 | Classify tracks using metadata and offline rules | [`packageClassifier`](docs/classifier-plugin.md) |
| v2 | Rank anonymized candidates | [`packageRecommender`](sdk/examples/sense.mts) |

- **Identity and versions.** Use a stable reverse-domain ID you control, such as `com.example.albums`. Increment the version using SemVer. An unsigned package has a `manifest` and `code`. A UI-only extension can use an empty string for its code.
- **Permissions and data.** Request only the permissions and exact hostnames you need. An offline workspace extension uses `hosts: []` and `ui.extend`. Use the host APIs. Keep passwords, cookies, tokens, and private keys out of packages. Use only resources you have permission to access.
- **Signing and distribution.** Use a dedicated Ed25519 publisher key and the [signing tool](sdk/examples/sign-source.mjs). Once a signed package is installed, the host pins its public key to the plugin ID. Keep that key for updates and document permission or domain changes. Signing a third-party plugin does not grant official status.

Run these offline checks from the repository root with Node.js 24 and Rust. Replace the example path in the last command with your own package to inspect it.

```sh
cargo build --locked -p xl-source-worker
node --test sdk/typescript/platform.test.mjs sdk/typescript/classifier.test.mjs sdk/typescript/recommend.test.mjs
node sdk/typescript/check-plugin.mjs sdk/examples/studio.xlplugin
```

Open **Plugins** and select the local plugins tab. Check the requested permissions and UI changes before installing. Test enabling, disabling, uninstalling, and declining access. See the [platform and UI protocol](docs/platform-plugins.md) and [audio source API](docs/source-api.md).

## Build from source

Use Flutter 3.50.3 (Dart 3.14.3), Rust 1.100.1, and the Flutter tools for your target. Apple targets require Xcode and CocoaPods. Linux needs GTK 3 and libmpv development packages, plus libmpv at runtime. Android requires JDK 21, SDK 36, and NDK 28.2.13676358. Windows requires Visual Studio with the C++ desktop workload. Windows audio dependencies currently support x64 only.

On macOS or Linux, run the following from the repository root. Replace `macos` with your target as needed.

```sh
./scripts/xl deps
./scripts/xl run -d macos --no-pub
```

The wrapper prefers tools in `~/.local/share/xlmusic` and falls back to the system toolchain. Use `./scripts/xl deps --offline` if dependencies are cached. To use Flutter directly, run `flutter pub get` in `apps/xl_music` and choose a command below.

| Target | Build command |
| --- | --- |
| macOS | `flutter build macos --debug` |
| iOS Simulator | `flutter build ios --simulator --debug` |
| Windows | `flutter build windows --debug` |
| Linux | `flutter build linux --debug` |
| Android arm64 | `flutter build apk --debug --target-platform android-arm64` |

For a locally signed, optimized Android ARM64 APK, run `./scripts/build-android.sh --no-pub` from the repository root after fetching dependencies. The package and SHA-256 checksum go to `dist/android/`. See the [Android guide](docs/android.md) for same-device sign-in, media controls, signing and emulator tests.

Build hooks compile the Rust library and bundle a separate source worker on desktop and Android. The first build needs a network connection to fetch dependencies and install the [Rust targets](crates/core/rust-toolchain.toml). For local macOS installs, pass absolute paths for the app and installation directory to [install-macos.sh](scripts/install-macos.sh). An optional third path specifies a backup directory. See [installation and rollback](docs/macos-release.md).

## Development and testing

Install Node.js 24 and Python 3 for the complete checks. The standard SDK tests need no npm install.

```sh
./scripts/xl check
```

This runs Rust formatting, Clippy, workspace tests, native builds, Dart analysis, FFI, lyrics, UI, and plugin tests. Build `xl-source-worker` first when running desktop source tests separately. [CI](.github/workflows/ci.yml) checks all five targets and produces development builds.

On macOS, `./scripts/xl mac-check` runs offline regressions with cached dependencies, mock accounts, and offscreen panels. Use `./scripts/xl audio-check` with FFmpeg to test playback with temporary samples and silent output. Real accounts, physical devices, and distribution packages need separate verification. [Acceptance checklist](docs/macos-roadmap.md) · [Fixture test](apps/xl_music/tool/mac_fixture_test.dart)

To render UI checks at six sizes, run the following from the repository root. On Mac, set `XL_CJK_FONT` to a local font file if needed.

```sh
cd apps/xl_music
XL_FRAME_DIR="$PWD/build/ui-check" flutter test --no-pub tool/layout_test.dart
```

For device profiling, run `./scripts/xl run --profile -d macos -t tool/profile.dart` from the root. Every 120 rendered frames, it reports display refresh rate, 95th-percentile UI and raster times, and frames over budget. These counts do not directly measure dropped frames.

After changing the [Rust bridge API](crates/core/src/api/mod.rs), install the generators with `cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked` and `cargo install cargo-expand --locked`. Run `./scripts/xl bridge` and commit the generated bindings and lockfiles.

## Contributing

Read the [architecture overview](docs/architecture.md) and [contribution guide](CONTRIBUTING.md). Include reproduction steps in bug reports. Use the [security reporting process](SECURITY.md) for vulnerabilities, credentials, or private data. Maintainers can consult the [macOS packaging guide](docs/macos-release.md) and [update guide](docs/releases.md).

## License and credits

Unless otherwise noted, original XLMusic code is licensed under [GPL-3.0-only](LICENSE) without warranty. When distributing a modified build, preserve notices, identify changes, and provide corresponding source as required by the license. The free official build does not restrict commercial use allowed by the GPL.

See [branding](BRANDING.md) and [third-party notices](THIRD_PARTY_NOTICES.md) for names, icons, code, and services. Thanks to [歌词桌面](https://gc.xinglanzhenke.com/) for the macOS desktop lyrics and island integration.
