# 第三方声明

下表列出仓库中单独保留声明的组件和素材。项目的 [GPL-3.0-only 许可证](LICENSE)不取代第三方条款。

| 组件或素材 | 用途 | 声明 |
| --- | --- | --- |
| qmweb-sign | QQ 音乐请求格式相关实现 | [Jixun Wu 的 MIT 许可及版权声明](apps/xl_music/assets/licenses/qmweb-sign.txt) |
| Sparkle | macOS 应用更新 | [版权、再分发条件及免责声明](apps/xl_music/macos/Runner/Sparkle-LICENSE.txt) |
| 音乐平台图标 | 标识账号和内容来源 | [来源及权利说明](docs/platform-icons.md) |
| 歌词桌面 | macOS 桌面歌词与灵动岛 | [接入说明](docs/desktop-lyrics.md) · [独立应用官网](https://gc.xinglanzhenke.com/) |

本仓库的许可范围不延伸至「歌词桌面」独立应用、外部音乐服务、歌曲、封面或歌词。连接第三方服务时需遵守相应服务条款和内容授权。

## 项目素材与集成代码

维护者已确认有权随本项目发布以下内容。

- [明暗应用图标和黑胶图片](apps/xl_music/assets/branding/)可随项目发布。名称和图标适用[品牌使用说明](BRANDING.md)。
- [桌面歌词与灵动岛集成代码](sdk/desktop-lyrics/)按 GPL-3.0-only 发布。此授权仅覆盖本仓库中的集成实现。

第三方音乐平台的六张标识图片另行管理。[来源清单](docs/platform-icons.md)记录了图片的获取方式，尚未确认随源码或安装包再分发的授权。公开前请核实授权，或用项目自有标识替换，并确认拟公开的历史版本不包含未获授权的原图。

## 播放与原生依赖

| 组件 | 版本线索与声明 |
| --- | --- |
| Flutter 与 Dart | [Flutter SDK 许可](https://github.com/flutter/flutter/blob/master/LICENSE)；Dart 依赖版本见 [pubspec.lock](pubspec.lock)，其中 [dbus 0.8.1](https://pub.dev/packages/dbus/versions/0.8.1) 使用 MPL-2.0。 |
| media_kit 与 macOS 音频库 | 当前锁定的 [macOS 音频插件 1.1.4](https://pub.dev/packages/media_kit_libs_macos_audio/versions/1.1.4) 引入 [libmpv-darwin-build v0.6.0](https://github.com/media-kit/libmpv-darwin-build/releases/tag/v0.6.0)。插件的 MIT 声明不覆盖全部原生库。 |
| media_kit 与 Windows 音频库 | [Windows 音频插件 1.0.9](https://pub.dev/packages/media_kit_libs_windows_audio/versions/1.0.9) 引入 [libmpv-win32-audio-build 2023-09-24](https://github.com/media-kit/libmpv-win32-audio-build/releases/tag/2023-09-24)。打包使用 x86_64 的 libmpv-2.dll。 |
| media_kit 与 Android 音频库 | [Android 音频插件 1.3.8](https://pub.dev/packages/media_kit_libs_android_audio/versions/1.3.8) 引入 [libmpv-android-audio-build v1.1.8](https://github.com/media-kit/libmpv-android-audio-build/releases/tag/v1.1.8)。本地 ARM64 包使用其中的 arm64-v8a 构建。 |
| Android 媒体会话 | [audio_service 0.18.19](https://pub.dev/packages/audio_service/versions/0.18.19/license) 使用 MIT 许可。项目在[构建时](apps/xl_music/android/build.gradle.kts)调整独立播放、暂停键的回调映射，保留上游声明。 |
| Windows 桌面集成 | 安装包附带 [Microsoft WebView2 1.0.3537.50](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.3537.50) 的加载器和 WebView2-LICENSE.txt。网页运行时由系统管理。应用目录内的 Visual C++ 运行库来自构建机的 Visual Studio Redistributable。 |
| 本地音频分析 | [Symphonia 0.5.5 及其解码组件的源代码](https://github.com/pdeljanov/Symphonia/tree/v0.5.5)使用 [MPL-2.0](apps/xl_music/assets/licenses/mpl-2.0.txt)。[RustFFT 6.4.1](https://crates.io/crates/rustfft/6.4.1)使用 [MIT 许可](apps/xl_music/assets/licenses/rustfft.txt)。 |
| mpv、FFmpeg 与 Mbed TLS | macOS 样包包含 mpv 0.36.0、FFmpeg 组件及 Mbed TLS 系列框架。样包中的 libavcodec 标注 LGPL-3.0-or-later。发布时需按实际构建逐项核对[上游构建脚本](https://github.com/media-kit/libmpv-darwin-build)、[FFmpeg 许可说明](https://ffmpeg.org/legal.html)和对应源码。 |
| Rust 工作区 | [Cargo.lock](Cargo.lock) 固定依赖版本。分发前应保留各组件的许可和版权声明，特别核对嵌入的 QuickJS、SQLite 等原生代码。 |

## 核对发行包

在「关于与更新 → 开源许可」可以查看 XLMusic 与 Flutter 收集的依赖声明。构建使用的版本见 [Dart 锁文件](pubspec.lock)和 [Rust 锁文件](Cargo.lock)。

本页并非完整依赖清单。发布二进制包前，请逐平台核对实际打包的原生库、解码器、插件、字体和其他素材，随包提供适用的声明及对应源码。仅列出依赖名称或链接不能替代这些义务。
