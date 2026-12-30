# macOS、Windows 和 Android 公开发布与应用内更新

官方构建读取 [qylazy/XLMusic 的最新正式版](https://github.com/qylazy/XLMusic/releases/latest)，直接获取签名清单与安装包，不消耗 GitHub REST API 匿名额度，无需令牌。测试版、草稿和未经签名验证的版本不会触发安装。旧私有测试版请手动安装一次公开版。已停用自动检查的用户会保留该选择，旧令牌不会用于公开下载。

在「设置 → 关于与更新」手动检查或调整自动检查。默认每 24 小时检查一次，到期后启动约 15 秒检查。网络错误或限流时，应用运行期间一小时后重试。发现新版本只通知，点击「下载并安装」才会重新核对签名清单和资产，macOS 交由 Sparkle 验签安装，Windows 校验摘要后由独立更新程序备份、替换和重启。未配置更新公钥的开发构建只显示版本。

发布需准备 macOS、Xcode、Flutter、Rust、Python 3.9+ 及 Developer ID Application 证书。下列命令从仓库根目录执行。维护者可用 GitHub 网页或已登录的 GitHub CLI 上传附件。

## 1. 首次设置

```bash
scripts/xl-release setup
```

该命令用系统随机源生成 32 字节的 Ed25519 种子，先由 Rust 工具签名并校验一条测试消息，再独占创建文件。它输出公钥和配置路径。已有密钥或配置时，重复执行会中止。

| 文件 | 用途 |
| --- | --- |
| `~/Library/Application Support/XLMusic-Release/ed25519.seed` | 标准 Base64 编码的私有种子。目录权限 `0700`，文件权限 `0600`，仅放在工作区外。 |
| `~/Library/Application Support/XLMusic-Release/defines.json` | Flutter 构建参数，包含 `XL_GITHUB_REPO`、`XL_UPDATE_PUBLIC_KEY`、`XL_GITHUB_PRIVATE: false`。 |
| `apps/xl_music/macos/Flutter/XLUpdates.xcconfig` | Xcode 的 `XLMUSIC_UPDATE_PUBLIC_KEY`，编译后对应应用 `Info.plist` 的 `SUPublicEDKey`。 |

Flutter 和 Sparkle 使用完全相同的 32 字节公钥。标准 Base64 保留末尾的 `=`。生成 xcconfig 时，每个 `/` 都写成 `/$()`，防止连续的 `//` 被当成注释。Xcode 展开变量后应恢复原始值。`defines.json` 和 `XL_RELEASE_PUBLIC_KEY` 始终使用未转义的 Base64。

私钥只通过本地受限文件和签名工具的标准输入传递。请在可信的独立位置安全保管种子，避免将其写入 Git、应用、命令行、公告、日志或发布附件。应用内只需要公开的构建配置。GitHub 的授权凭据也不能放入构建配置。

切换工作区或丢失公开配置时，先确认原种子存在，再运行以下命令。它不会改写密钥。

```bash
scripts/xl-release configure
```

若原种子丢失，新公钥无法直接更新已安装旧公钥的应用。需从可信副本恢复原种子，或通过单独的可信安装途径分发新基线。

## 2. 构建并打包

将 `NOTARY_PROFILE` 设置为本机公证配置名，并按实际版本调整公告路径。

每次发布同时递增三段式版本号与正整数构建号，保持 `apps/xl_music/pubspec.yaml`、应用内版本和构建产物一致。例如从 `0.5.1+19` 升至 `0.6.0+20`。更新比较使用 SemVer，单独递增 `+19` 部分不会触发新版提示。

```bash
release_home="$HOME/Library/Application Support/XLMusic-Release"
XLMUSIC_DISTRIBUTION=1 scripts/xl build macos --release --no-pub \
  --dart-define-from-file="$release_home/defines.json"

app="apps/xl_music/build/macos/Build/Products/Release/XLMusic.app"
scripts/verify-macos.sh "$app"
ditto -c -k --keepParent "$app" "$release_home/notary.zip"
xcrun notarytool submit "$release_home/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
# 仅在 Apple 返回 Accepted 后继续
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
scripts/xl-release pack "$app" --notes docs/releases/0.6.0.md
```

默认目录下已同时生成 `XLUpdates.xcconfig` 和 `defines.json` 时，`scripts/xl build macos --release` 会自动加载公开配置。显式指定 `--dart-define-from-file`、仓库或公钥时，使用传入的值。直接用 Flutter 命令时需显式传入配置。

`scripts/verify-macos.sh` 是项目的 Universal 构建检查，覆盖辅助程序、架构、签名与授权配置。完成所需的代码签名和公证流程后再打包。`pack` 不修改输入应用，不负责申请证书、重签名或公证。

`pack` 会比对版本、构建号、应用标识、内置公钥和 Sparkle 2.11.0 安装服务，检查主程序架构及嵌套代码签名。随后通过 `ditto -c -k --sequesterRsrc --keepParent` 保留应用根目录打包，对 ZIP 和清单签名，在临时目录验签、解包并重新核对应用。可选 `--notes FILE` 指定 UTF-8 公告，`--output DIR` 指定独立输出目录。默认目录为 `dist/releases/v<版本号>/`。相同版本可在发布前重复打包，本地同名 ZIP 和清单会在校验成功后替换。

以 `0.6.0+20` Universal 构建为例，产物为 `xlmusic-update.json` 和 `XLMusic-0.6.0-20-macos-universal.zip`。清单的 `macos-arm64` 和 `macos-x64` 两条记录复用同一份 ZIP。无需上传两次。请保留生成的文件名和原始字节，别在签名后重新压缩。

## 3. 独立复核

```bash
version=$(awk '$1 == "version:" {split($2, v, "+"); print v[1]}' apps/xl_music/pubspec.yaml)
dir="dist/releases/v$version"
scripts/xl-release verify "$dir"
```

`verify` 仅使用可信公钥，不需要种子。优先读取环境变量 `XL_RELEASE_PUBLIC_KEY`，缺省时用本机 `defines.json` 中的 `XL_UPDATE_PUBLIC_KEY`。另一台机器可用独立保存的公开密钥复核。不要直接信任随待验安装包一起收到的公钥。

命令接受此工作流的 Mac ZIP 和可选的 Windows x64 ZIP。Rust 的 `check` 和 `Update::verify_package` 同时支持旧格式。旧清单省略 `sparkle` 时仍执行原有签名与摘要检查，但不具备 Sparkle 安装所需的信息。

需要离线复查应用端时，在同一个终端执行下列命令。第一个检查用独立的后台沙箱宿主启动应用包内的插件子进程，覆盖工作区、平台查询、分类与音源解析。第二个检查用打包的 Rust 库读取真实签名清单，GitHub 返回数据来自本地模拟。不会打开播放器、调用真实账号、下载安装或发布。

```bash
app="$PWD/apps/xl_music/build/macos/Build/Products/Release/XLMusic.app"
scripts/test-macos-helpers.sh "$app"
export XL_TEST_BUNDLE_DIR="$app/Contents/MacOS"
export XL_TEST_RELEASE_DIR="$PWD/$dir"
(
  cd apps/xl_music
  flutter test --no-pub --dart-define-from-file="$HOME/Library/Application Support/XLMusic-Release/defines.json" \
    test/updates_test.dart test/update_controller_test.dart
)
# 发布后可在应用目录用相同的 flutter test 参数运行 tool/public_update_test.dart，匿名下载并核验最新安装包，不启动安装。
unset XL_TEST_BUNDLE_DIR XL_TEST_RELEASE_DIR
```

Mac 版的 `xl-source-worker` 签有沙箱继承权限。请使用上述宿主验证打包的程序。直接从没有沙箱的 Flutter 测试进程启动此文件会被系统拒绝。常规插件单元测试通过 `scripts/xl check` 构建并使用调试版子进程。

## 4. 显式发布

确认目标版本、公告、Git 提交和签名后再执行以下命令。示例假设当前提交已推送到该公开仓库，且与构建内容一致。命令不会替你提交或推送代码。

```bash
scripts/xl-release publish "$dir" --commit "$(git rev-parse HEAD)" --confirm
```

只有此子命令在显式确认后才使用 `gh`。它会先做本地复核，再检查远端仓库已公开，随后创建 `v<版本号>` 的最新正式 Release，上传清单和对应 ZIP。已有同名 Release 时不会强行替换。对已发布版本的修复应递增版本并重新构建。发布完成后在无需登录的环境中用上一版应用验证更新。

## Rust 协议和 CI

在仓库根目录可运行 `cargo test --locked --offline -p xl-updater` 和 `python3 crates/updater/tests/test_local_release.py`。后者用临时目录测试密钥权限、重复初始化、配置转义、新旧清单与文件篡改，不读取本机发布密钥，也不上传附件。

先在无私钥步骤运行 `cargo build --release --locked -p xl-updater --example sign_release`。下列调用使用已编译的工具。例子采用默认 Cargo 输出目录，且假设已独立核对应用、构建号和 ZIP。

```bash
set -euo pipefail
set +x
tool=target/release/examples/sign_release
repo=qylazy/XLMusic
build=$(awk '$1 == "version:" {split($2, v, "+"); print v[2]}' apps/xl_music/pubspec.yaml)
zip="$dir/XLMusic-$version-$build-macos-universal.zip"
XL_RELEASE_PUBLIC_KEY=$("$tool" --public-key < "$release_home/ed25519.seed")
export XL_RELEASE_PUBLIC_KEY
XL_RELEASE_BUILD="$build" "$tool" "$repo" "$version" RELEASE-NOTES.md \
  "macos-arm64=$zip" "macos-x64=$zip" \
  < "$release_home/ed25519.seed" > "$dir/manifest.tmp"
"$tool" --verify "$repo" "$dir/manifest.tmp" > /dev/null
mv "$dir/manifest.tmp" "$dir/xlmusic-update.json"
```

本地示例从已有密钥得到公钥。CI 应独立预设受信任的 `XL_RELEASE_PUBLIC_KEY`，只在受保护的签名步骤将种子传入标准输入。只有设置 `XL_RELEASE_BUILD` 时，签名器才为两个 Mac 目标加上 `sparkle`。其他目标和未设置该变量的调用均保留原格式。

- 清单外层含字符串 `payload` 和 `signature`。Ed25519 签名覆盖 UTF-8 编码的 `XLMusic/manifest/v1\n` 及原始 payload，换行是单个 LF。清单上限为 256 KiB。
- 每个 `assets[]` 保留 `target`、`name`、`sha256`、`signature`。该签名覆盖 `XLMusic/package/v1\n` 加上小写十六进制 SHA-256 字符串。
- 新增的 `sparkle.build` 对应 `CFBundleVersion`，`sparkle.length` 为 ZIP 字节数，均为正整数。`sparkle.signature` 是同一把 Ed25519 私钥直接签名 ZIP 全部原始字节的结果。三份签名均为标准带填充 Base64。
- `--verify` 先核对来源、公钥、签名和文件名，再按目标验证同目录内的普通文件。仅在全部成功时向标准输出写出已验证的 payload。

### Windows x64
从与当前提交对应、通过验证的 Windows Release 工作流下载 ZIP。在上述 pack 命令追加 `--windows-zip /path/to/XLMusic-Windows-x64.zip`，生成同时覆盖 Mac 和 Windows 的签名清单。核对构建提交和 Actions 输出的 SHA-256。缺少对应平台时该平台不会提示安装。Windows 内置的公开验签配置见 `apps/xl_music/windows/updates.json`。

### Android ARM64

Android 的 0.6.0 使用构建号 25，后续发布必须同时提高版本号和 Android 构建号。继续使用原签名，保留旧版清单备份。以下命令生成包含全部平台的新目录，保留桌面包原始字节。需配置 Android SDK 和 JDK。

```bash
XL_ANDROID_BUILD_NUMBER=25 scripts/build-android.sh --no-pub
scripts/xl-release add-android dist/releases/v0.6.0 dist/android/XLMusic-0.6.0-25-arm64-v8a.apk "$ANDROID_HOME/build-tools/37.0.0" dist/releases/v0.6.0-all
```

发布时先上传 APK，再更新 xlmusic-update.json。复核公开下载时给 public_update_test.dart 增加 `--dart-define=XL_TEST_TARGET=android-arm64 --dart-define=XL_ANDROID_VERSION=0.6.0+25`。
