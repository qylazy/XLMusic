<p align="center">
  <img src="apps/xl_music/assets/branding/xlmusic-app-icon.png" width="96" alt="XLMusic 应用图标">
</p>

# XLMusic · 让音乐回归聆听

**简体中文** · [English](README.en.md)

一款免费开源、无广告、本地优先的跨平台音乐播放器。用一个曲库整理本地音乐和多个平台的歌单，跟着同步歌词听歌，也可以让 XL Sense 根据你的听歌习惯选歌。

[下载安装](#下载安装) · [插件开发规范](#插件开发规范) · [源码构建](#源码构建) · [更新记录](docs/releases/0.6.2.md) · [macOS 功能](docs/macos-features.md) · [开发与测试](#开发与测试) · [贡献指南](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [GPL-3.0](LICENSE)

**官方版永久免费，无广告，无会员。** 导入自己的音乐即可离线播放，无需注册。XLMusic 不提供未经授权的音乐资源。音乐平台和 AI 服务由你自行连接，相关权限、订阅和费用由对应服务决定。

![深色播放页，逐词高亮并显示双语歌词](docs/screenshots/lyrics.png)

| 在本地曲库整理音乐 | 在 XL Sense 预览选歌理由 |
| --- | --- |
| ![浅色本地曲库](docs/screenshots/library.png) | ![XL Sense 推荐预览](docs/screenshots/sense.png) |

截图使用演示曲目，由应用界面测试离屏生成。

## 下载安装

macOS、Windows、Linux、iOS 和 Android 共用 Flutter 与 Rust 曲库核心。平台账号、系统集成与插件的支持范围因系统而异。桌面发行包支持 macOS（Apple 芯片与 Intel）和 Windows x64。Linux 和 iOS 请从源码构建。[Android 版](docs/android.md)提供手机布局、同机扫码、锁屏控播和可选悬浮歌词。

**Android ARM64** · [下载 APK](https://github.com/qylazy/XLMusic/releases/download/v0.6.0/XLMusic-0.6.0-25-arm64-v8a.apk)，支持 Android 7.0 及以上。默认每天检查更新，安装时按系统提示确认。

**Windows x64** · [下载安装程序](https://github.com/qylazy/XLMusic/releases/download/v0.6.2/XLMusic-Setup-0.6.2-windows-x64.exe)，按向导安装后从开始菜单打开。也可在[发布页](https://github.com/qylazy/XLMusic/releases/latest)下载 ZIP 便携版。两种版本均支持应用内更新。详见 [Windows 安装说明](docs/windows.md)。

**macOS**

1. 打开 [macOS 0.6.0](https://github.com/qylazy/XLMusic/releases/tag/v0.6.0)，下载 `XLMusic-…-macos-universal.zip`。更新清单由应用读取，无需手动下载。
2. 解压后将 XLMusic 拖入「应用程序」，打开「本地音乐」，选择音乐文件或添加文件夹。
3. 在「设置 → 外观 → 界面语言」选择跟随系统、简体中文或 English。可在设置页的「关于与更新」查看版本、检查更新或关闭自动检查。

早期私有测试版需要手动安装一次公开版。之后应用默认每天检查更新，确认后下载、验签并安装。

## 可以做什么

| 功能 | 使用方式 |
| --- | --- |
| 本地音乐 | 扫描目录，按歌曲、专辑或歌手查找，整理歌单与播放队列。[音频格式](docs/formats.md) · [智能过渡](docs/player-settings.md) |
| 歌单整理 | 按名称或创建者[搜索歌单](docs/android.md#搜索歌单)，从结果打开或播放。找回缺失的歌曲、对比版本，把最近常听的排到后面。[检查歌单与少播重复](docs/playlist-care.md) |
| 歌词 | 在播放页跟随逐行或逐词歌词，点击歌词跳转。Mac 支持[桌面歌词和灵动岛](docs/desktop-lyrics.md)，Android 支持[悬浮歌词和迷你岛](docs/android.md)。[歌词来源](docs/lyrics.md) |
| XL Sense | 用自然语言选歌，预览推荐理由，结合听歌记录和互动回答调整偏好。[音乐记忆与推荐](docs/sense.md) |
| 平台曲库 | 连接自己的音乐账号，按平台授权查看收藏、歌单和搜索结果。Mac 可按 `⌘K` 搜索，Android 从底栏搜索，支持[同机扫码](docs/android.md#在同一部手机上登录)。[平台范围](docs/accounts.md#平台范围) · [登录与会话](docs/account-sessions.md) |
| 插件 | 按需扩展音源、平台和歌曲分类。[TypeScript SDK](sdk/typescript/README.md) · [插件示例](sdk/examples/) · [平台接入](docs/platform-plugins.md) |

## 数据与权限

本地播放无需连接 AI。启用在线歌词、平台搜索或模型分析时，相应服务可能收到搜索词、曲目信息或你选择分享的听歌记录。使用前请核对服务和发送范围。仅安装来源可信的插件，并检查其声明的权限。

## 插件开发规范

桌面插件是 UTF-8 编码的 `.xlplugin` 文件。可从 [TypeScript SDK](sdk/typescript/README.md) 和 [JSON Schema](sdk/typescript/xlplugin.schema.json) 开始。在编辑器中关联 Schema，无需在包内写入 `$schema`。

| 接口 | 用途 | 打包函数与示例 |
| --- | --- | --- |
| v1 | 根据歌名、歌手和音质解析单曲地址 | [`packageSource`](sdk/examples/bach.mts) |
| v2 | 接入平台曲库、搜索和播放 | [`packagePlatform`](sdk/examples/strings.mts) |
| v2 | 调整侧栏、歌单页签或歌曲菜单 | [`packageWorkspace`](sdk/examples/studio.xlplugin) |
| v2 | 按元数据和离线规则分类 | [`packageClassifier`](docs/classifier-plugin.md) |
| v2 | 对匿名候选排序 | [`packageRecommender`](sdk/examples/sense.mts) |

- **标识和版本**　使用自有的反向域名标识，如 `com.example.albums`，更新时保持不变。按 SemVer 递增版本号。普通包包含 `manifest` 和 `code`，纯界面扩展可使用空字符串作为代码。
- **权限和数据**　只声明功能所需的权限和完整域名。离线界面插件使用 `hosts: []` 和 `ui.extend`。使用宿主提供的接口，勿打包密码、Cookie、令牌或私钥。仅接入有权使用的资源。
- **签名和发布**　建议使用独立的 Ed25519 发布密钥[签名](sdk/typescript/README.md#发布者签名)。安装签名包后，宿主会将该插件标识绑定到公钥。更新时沿用同一密钥，并说明权限和域名变更。第三方签名不会获得官方插件标记。

在仓库根目录用 Node.js 24 和 Rust 离线验证示例，再将最后一条命令的路径换成自己的插件文件。

```sh
cargo build --locked -p xl-source-worker
node --test sdk/typescript/platform.test.mjs sdk/typescript/classifier.test.mjs sdk/typescript/recommend.test.mjs
node sdk/typescript/check-plugin.mjs sdk/examples/studio.xlplugin
```

在「插件中心 → 本地插件」安装，核对权限和改动，测试启用、停用、卸载以及拒绝授权的情况。详见[平台与界面协议](docs/platform-plugins.md)和[音源接口](docs/source-api.md)。

## 源码构建

macOS、Linux 的命令从仓库根目录执行。开发依赖为 Flutter 3.50.3（Dart 3.14.3）、Rust 1.100.1 和相应系统的 Flutter 构建工具。Apple 平台需 Xcode 与 CocoaPods，Linux 需要 GTK 3、libmpv 开发包，Android 需 JDK 21、SDK 36 与 NDK 28.2.13676358。Windows x64 使用带 C++ 桌面工作负载的 Visual Studio。Windows 音频依赖目前只提供 x64 构建。Linux 目标机需要安装 libmpv。

```sh
./scripts/xl deps
./scripts/xl run -d macos --no-pub
```

脚本优先使用 `~/.local/share/xlmusic` 下的独立 SDK 和工具，也可直接使用系统工具链。在依赖已缓存的机器上，可以使用 `./scripts/xl deps --offline`。如需使用 Flutter 原生命令，在 `apps/xl_music` 目录执行 `flutter pub get` 后运行下表中的命令。

| 目标 | 编译命令 |
| --- | --- |
| macOS | `flutter build macos --debug` |
| iOS 模拟器 | `flutter build ios --simulator --debug` |
| Windows | `flutter build windows --debug` |
| Linux | `flutter build linux --debug` |
| Android arm64 | `flutter build apk --debug --target-platform android-arm64` |

需要可直接安装的 Android ARM64 优化包时，在仓库根目录运行 `./scripts/build-android.sh --no-pub`。脚本会生成本机签名的 APK 和 SHA-256 校验文件，保存在 `dist/android/`。详见 [Android 构建与模拟器验证](docs/android.md#从源码构建)。

按平台构建会自动编译 Rust 动态库，桌面端与 Android 还会打包独立的音源子进程。首次运行 Rust 构建钩子时，rustup 会按 [工具链清单](crates/core/rust-toolchain.toml) 补充编译目标。首次构建需联网获取依赖，本地播放不需要联网。

本地安装可运行 `scripts/install-macos.sh`，传入 `XLMusic.app` 和安装目录的绝对路径。需要保留旧版 ZIP 时，再提供备份目录。替换后复验失败时，脚本尝试恢复旧应用。 [安装脚本](scripts/install-macos.sh) · [升级命令与回滚说明](docs/macos-release.md#本地安装与升级)

## 开发与测试

完整检查还需要 Node.js 24 和 Python 3。SDK 的常规检查无需安装 npm 依赖。

```sh
./scripts/xl check
```

依次执行 Rust 格式、Clippy、工作区测试、桥接库和插件进程编译、Dart 分析、真实 FFI 测试、歌词源与匹配测试以及 Flutter 组件和插件测试。单独运行桌面音源测试前先执行 `cargo build --locked -p xl-source-worker`。五端 CI 定义在 [ci.yml](.github/workflows/ci.yml)，只做检查和开发版构建。桌面打包后会直接加载安装目录内的 Rust 库运行曲库测试。

```sh
./scripts/xl mac-check
```

Mac 专项回归使用已缓存的 Flutter/Dart 依赖、Xcode 工具链和 Python 3。覆盖官网页面样本、账号控制和本地 PKCE 回调、真实 Swift 歌词 IPC、原生面板离屏渲染、曲库队列、收藏与封面，以及存在时的解码与性能测试。原生封面样本需要 FFmpeg。命令在后台离线运行，使用合成账号、假钥匙串和无声测试输入，临时编译测试入口，测试面板始终离屏。真机媒体设备、真实账号授权和正式发布包另行验证。 [回归和验收清单](docs/macos-roadmap.md) · [发布流程](docs/macos-release.md)

界面回归测试覆盖六种窗口尺寸，使用内存歌曲和无声播放队列检查主题切换、跟随系统及导入按钮可用性。可在应用目录运行以下命令，离屏导出界面供人工检查。macOS 可用 `XL_CJK_FONT` 指定本机中文字体文件。测试生成的帧不代表设备的实际刷新率。

```sh
cd apps/xl_music
XL_FRAME_DIR="$PWD/build/ui-check" flutter test --no-pub tool/layout_test.dart
```

在真机上可以使用独立的性能入口，例如在仓库根目录运行 `./scripts/xl run --profile -d macos -t tool/profile.dart`。每 120 个渲染帧，控制台输出设备报告的刷新率、UI 线程与光栅线程耗时的第 95 百分位，以及任一线程超过单帧预算的帧数。该指标用于定位耗时，不等于实际掉帧率。常规入口不采样。

在已准备好项目依赖并安装 FFmpeg 的 Mac 上可运行静音验证。脚本生成临时样本，使用 libmpv 空输出设备，无需启动图形应用。

```sh
./scripts/xl audio-check
```

候选 Release 包的框架已用于 11 首本地试用曲的无声回归，涵盖临时曲库导入、中文检索、切歌、暂停和恢复播放，并核对了原文件哈希。试用曲只用于测试，应用首次启动仍为空曲库。 [试用曲测试入口](apps/xl_music/tool/mac_fixture_test.dart)

Rust 桥接入口位于 [crates/core/src/api](crates/core/src/api/mod.rs)。修改接口后使用 `cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked` 和 `cargo install cargo-expand --locked` 准备工具，再运行 `./scripts/xl bridge`。生成的绑定与两份依赖锁文件均纳入版本管理。

## 参与项目

先看[架构说明](docs/architecture.md)和[贡献指南](CONTRIBUTING.md)。普通问题请附复现步骤，涉及凭据、隐私或漏洞时请按[安全反馈](SECURITY.md)处理。维护者可参考 [macOS 构建](docs/macos-release.md)和[应用内更新](docs/releases.md)。

## 许可与致谢

除另有注明外，XLMusic 的原创代码按 [GNU 通用公共许可证第 3 版](LICENSE)（`GPL-3.0-only`）发布，不提供担保。分发修改版时，请按协议保留声明、标注修改，并向接收者提供对应源码。官方版的免费承诺不限制 GPL 允许的商业使用。

[品牌使用说明](BRANDING.md)涵盖 XLMusic 名称及标识。第三方代码、图标和服务保留各自的许可及权利声明，见[第三方声明](THIRD_PARTY_NOTICES.md)。感谢[歌词桌面](https://gc.xinglanzhenke.com/)提供 macOS 桌面歌词与灵动岛能力。
