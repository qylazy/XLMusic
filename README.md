# XLMusic

本地优先的跨平台音乐播放器。Windows、Linux、macOS、iOS 和 Android 共用 Flutter 界面与 Rust 曲库。首次启动不需要账号，空曲库由用户自行导入歌曲。

Mac 版在「设置 → 插件中心 → 平台账号」连接音乐服务。连接后，可在「我喜欢的」「歌单」查看多个来源，用 `⌘K` 搜索歌曲和歌手。已安装 Apple「音乐」或 Spotify 桌面客户端时，可以直接选「连接本机」。需要完整云曲库时再使用云端授权。

- [六个平台可读内容和播放范围](docs/accounts.md#平台范围) · [扫码和会话恢复](docs/account-sessions.md)
- [智能过渡与 AI 服务连接](docs/player-settings.md) · [界面动效评审](docs/ui-motion-review.md)
- [插件开发 SDK](sdk/typescript/README.md) · [新增平台和调整界面](docs/platform-plugins.md) · [本地歌曲 AI 分类](docs/classifier-plugin.md)
- [macOS 私有发布和应用内更新](docs/private-releases.md) · [构建及历史验收](docs/macos-release.md)

## 开始使用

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

按平台构建会自动编译 Rust 动态库，桌面端还会打包独立的音源子进程。首次运行 Rust 构建钩子时，rustup 会按 [工具链清单](crates/core/rust-toolchain.toml) 补充编译目标。首次构建需联网获取依赖，本地播放不需要联网。

本地安装可运行 `scripts/install-macos.sh`，传入 `XLMusic.app` 和安装目录的绝对路径。需要保留旧版 ZIP 时，再提供备份目录。替换后复验失败时，脚本尝试恢复旧应用。 [安装脚本](scripts/install-macos.sh) · [升级命令与回滚说明](docs/macos-release.md#本地安装与升级)

## macOS 0.5.0+18 功能

- **外观** 首次启动使用白天模式，可以选夜间或跟随系统。偏好只保存在应用目录。系统开启减少动态效果时，主题过渡与交互动效会相应简化。
- **本地音乐** 支持文件选择、目录增量扫描与按歌曲、歌手、专辑检索。「播放全部」覆盖当前搜索的所有分页，逐曲点击可从选中歌曲开始。队列支持顺序、随机、列表循环、单曲循环、插播、移除和排序，退出后恢复队列与进度，等待用户主动播放。移出曲库会保留文件。
- **存储** 桌面按原路径索引，macOS 保存用户选择的只读访问书签。手机将选择器的临时文件复制到应用私有目录，按内容摘要与文件名去重。当前移动端移出曲库后保留导入副本。
- **智能过渡** 在「设置 → 播放」选择 2、4 或 6 秒，自动切歌时可以让两首歌短暂交叠，默认关闭。
- **AI 服务** Mac 版支持连接 ChatGPT 方案、Ollama Cloud、多家 API Key 和兼容接口。连接后可用于本地歌曲分类。首次安装[分类插件](sdk/examples/classifier.xlplugin)后，可先离线试用。启用 AI 辅助并开始分类时，所选曲目的歌名、歌手和专辑才会发给选定的模型。预览中可以调整分组，确认后创建本地歌单。
- **音频兼容** 默认由 libmpv 解码。Mac 上 libmpv 加载 CAF PCM 或裸 E-AC-3 失败时，`MacAudioFallback` 使用 AudioToolbox 解码为临时 WAV。合并快照的静音回归通过了 20 个 libmpv 样本及这两个回退用例。 [实测格式与样本](docs/formats.md)
- **歌单、收藏与历史** 支持本地歌单及其曲目排序、单曲收藏、按专辑和歌手浏览、逐条删除或清除历史、关闭记录。优先显示音频中可读取的内嵌封面，缺图时使用生成封面。
- **平台曲库** 打开支持分页的喜欢、个人歌单或歌单详情时自动逐页读取。某页失败时保留已读内容，点「重试」从失败页继续。「歌单」下的「每日推荐」显示 QQ 音乐和网易云音乐当日返回的歌曲，「推荐歌单」按来源标为平台精选或个性化推荐。封面自动加载，点「刷新」可重试当前尚未加载成功的封面。QQ 和网易云按当前会话的单曲权限点播完整音频，逐首临时缓冲。网易云按权益请求音质，最高为 `exhigh`，先请求 AAC，符合条件的 CDN 拒绝可重新申请同曲的标准 MP3。macOS 的两种授权取址请求均声明 `os=osx`，下载使用网易云签发的地址和 HTTPS。Apple Music 和 Spotify 可连接本机播放器，也可分别使用 MusicKit 和 Spotify Connect。远端列表留在内存中，停用、退出或换账号时清除。 [平台范围与操作说明](docs/accounts.md#在曲库页切换来源)
- **插件扩展** 从「设置 → 插件中心 → 本地插件」安装 v2 插件，可接入音乐平台、为相应视图添加来源图标、增删导航和歌单页签、调整歌曲菜单。先查看声明的权限。停用或卸载后，播放器恢复原来的界面。
- **音源插件** 可从本地安装、启停与卸载 `.xlplugin`，查看权限和 Ed25519 验签状态，选择音质、显式允许失败换源并按来源清理音频缓存。示例须手动安装。确认巴赫示例的权限后输入 `BWV 1007`，可直连公网请求一首 CC0 录音。默认拒绝保留地址，内网地址和重定向始终拒绝。M13 的代理入口为「插件中心 → 本地插件 → 点歌 → 本次允许使用系统代理」。仅当解析结果全为 Fake-IP 时才使用 macOS 已配置的本机代理，应用内无代理填写项。巴赫示例已有候选 Release 实包代理联调记录。 [播放源接口](docs/source-api.md) · [实包代理验证](docs/source-api.md#验证-macos-系统代理) · [示例](sdk/examples) · [TypeScript SDK](sdk/typescript/README.md)
- **同步歌词** 点击播放栏曲目打开全屏播放页，在「歌词源」安装网易云音乐、QQ 音乐、LRCLIB、汽水音乐、酷狗音乐或 AMLL DB。自动选用得分最高的可用歌词，支持逐词扫亮与逐行切换、译文、手选版本、点击跳转和本机缓存。在「歌词匹配」中切换来源会直接查询。首次安装前不会向歌词源发起请求。参见[匹配规则与来源说明](docs/lyrics.md)。
- **歌词桌面** 启用后，应用包内的 `xl-lyrics-desktop` 通过本机匿名管道接收曲目、时钟、逐行与逐词时间和译文。现有歌词桌面官网版与商店版要接收这套协议，需集成 Swift 接收器并重编原应用。Mac 同时保留系统媒体会话。 [协议与适配](docs/desktop-lyrics.md)
- **音乐平台账号** 在「插件中心 → 平台账号」安装并启用插件后主动连接。手机 QQ 直连遇到继续授权（Q02）时，在同一轮的临时窗口亲自确认。若 QQ 提示重新登录，按提示在原授权窗口继续，可能需要再扫一次。微信扫码独立取码。「官方 QQ 扫码」在官网查询核验本人后自动读取曲库，官网会话与 API 授权独立。直连须通过平台回调或确认结果、本人核验及 macOS 钥匙串写入才显示已授权。网易云支持同码查询和按需打开网易易盾，汽水可用抖音扫码或独立打开经签名验证的官方 Mac 客户端。Apple Music 和 Spotify 可以连接本机播放器，云端分别使用 MusicKit 和 Spotify PKCE 授权。账号插件与歌词源独立启用。 [扫码与故障处理](docs/accounts.md#扫码连接自己的音乐账号) · [会话与官网备选入口](docs/account-sessions.md)
- **私有更新** 配置了可信公钥的 Mac 版在「设置 → 关于与更新」连接私有仓库，默认每天检查一次。只有点「下载并安装」才会开始获取安装包。请按[发布指南](docs/private-releases.md)准备构建配置、签名和发布。

当前为技术验证版，没有内置第三方平台账号、在线音源、AI 凭据或自建服务。移动端未开放脚本安装。实施顺序和模块边界见 [架构说明](docs/architecture.md)。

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
