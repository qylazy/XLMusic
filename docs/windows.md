# XLMusic for Windows

## 安装和更新

在[最新正式版](https://github.com/qylazy/XLMusic/releases/latest)下载 `XLMusic-Setup-…-windows-x64.exe`。退出已打开的播放器，包括托盘中的实例。安装向导默认使用当前用户的本地程序目录，可选择其他可写目录和桌面快捷方式。安装完成后从开始菜单启动，在 Windows「设置 → 应用 → 已安装的应用」中卸载。卸载会保留用户曲库、账号设置和个人音乐文件。

从 ZIP 便携版切换时请将安装版放到独立目录。两者使用同一 Windows 用户的应用数据。便携版在应用内升级后仍是便携版，需要开始菜单和卸载入口时运行一次安装程序即可。

两种版本都通过原有签名清单下载 ZIP。安装版只替换安装目录下的 `player` 子目录，卸载程序和快捷方式保留。请勿在 `player` 中存放自己的文件。安装程序和播放器未使用 Authenticode 签名，仅从项目官方发布页下载。

## 运行测试包

在 [Windows Release](https://github.com/qylazy/XLMusic/actions/workflows/windows-release.yml) 选择通过验证的提交，在页面底部下载 `XLMusic-Windows-x64.zip`。请完整解压到可读写的普通文件夹，再打开 `xl_music.exe`。保留相邻的 `data` 子目录、DLL 和 `xl-source-worker.exe`。这是 x64 便携测试包，未做发行签名或系统安装器。

- 曲库、搜索、播放队列、收藏、历史、账号、插件、设置、歌词和 XL Sense 共用桌面界面。默认遵循系统主题，支持分别切换语言、明暗和强调色。托盘菜单和网页登录窗口标题跟随应用语言，第三方网站内容由平台决定。
- 主窗口按可用桌面面积的约 75% 居中打开。关闭到托盘后，再次运行程序会调出原窗口，避免两个播放器同时写入队列和听歌记录。
- 同组歌曲的推荐理由相同时，XL Sense 在歌单上方集中说明。点击歌曲右边的调节按钮，仍可以查看原因、调整歌手偏好或跳过这首歌。
- 解锁桌面歌词后可拖动窗口，拖动右下角可缩放，位置和大小会保留。灵动岛在指针悬停时展开，移开后稍候收起。拖动进度条时预览时间，松手后跳转。显示翻译或罗马音需要歌词源提供相应内容或支持本机转换。
- XL Sense 可离线扫描曲库和提取特征。联网补选、AI 服务、授权账号分别控制，详见 [XL Sense](sense.md) 和[验证记录](sense-verification.md)。
- Windows 账号凭据由当前用户的 DPAPI 保护。请在目标电脑重新连接账号。不要直接从 Mac 复制账号文件或依赖绝对路径的队列。
- 点击“打开汽水音乐”会查找官方客户端的安装位置并验证启动器签名、发行方和产品名称。客户端与 XLMusic 的登录会话相互独立。找不到应用或无法验证时，仍可使用内置的扫码入口。
- 官方网页使用单独的 WebView2 配置目录。如果系统没有 [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)，需要先安装才能打开内嵌网页。本机播放不需要登录网页。
- 网易云扫码后如平台要求额外验证，请在弹出的隐私窗口中亲自完成。关闭或超时会结束本次验证。QQ 音乐的官网曲库与当前个人页绑定，退出、跳转或切换账号时会使旧请求失效。
- 系统媒体控制、托盘、全局快捷键、桌面歌词及灵动岛由 Windows 原生宿主提供。控制其他播放器需要对方公开当前系统媒体会话。Apple Music 在 Windows 使用官网和系统媒体控制。MusicKit 和 Sparkle 依赖 macOS，Windows x64 从 0.6.0 起支持应用内更新。首次请完整解压到独立、可写的目录。设置中可手动检查或关闭默认每 24 小时的自动检查。确认安装后，应用会校验签名和文件摘要，退出、备份旧目录并重启。若目录中有额外文件，请将新包另行解压。旧版和未包含 Windows 包的发布仍需手动安装。

## 构建

使用 Windows x64、PowerShell 7、[Visual Studio 的 C++ 桌面开发工作负载和 Windows SDK](https://docs.flutter.dev/platform-integration/windows/setup)、Node.js 22、Flutter 与 Rust MSVC 工具链。验证和测试还需能从 PATH 调用 ffmpeg 和 ffprobe 来生成和检查静音样本。版本见[工作流](../.github/workflows/windows-release.yml)。从仓库根目录执行以下命令。

```powershell
flutter doctor -v
flutter config --enable-windows-desktop
./scripts/windows-release.ps1
./scripts/windows-installer.ps1
```

最后一步使用当前用户安装的 Inno Setup 6.7.3，可通过 `-Compiler` 指定 ISCC.exe 路径。输出位于 `dist/XLMusic-Setup-<版本>-windows-x64.exe`。CI 在干净的用户环境运行 `./scripts/test-windows-installer.ps1`，核对 ZIP 与安装文件、快捷方式、卸载登记、离线启动和卸载。发布时同时上传安装程序、原始便携 ZIP 和签名清单，清单里的 Windows 目标仍指向 ZIP。

[脚本](../scripts/windows-release.ps1)也支持分步执行。默认顺序为 Build、Verify、Test。请在对应提交构建后执行验证，避免使用其他版本的 ZIP。

1. **Build** 锁定依赖进行 AOT 构建，打包 Rust 核心和独立插件进程、媒体库、WebView2 加载器、Visual C++ x64 运行库、Flutter 资源和声明。检查 PE 架构、必需文件和 ZIP 的 SHA-256。
2. **Verify** 将 ZIP 解压至含中文和空格的临时目录。运行 `xl_music.exe --verify-package`，用临时数据完成离线验证。检查原生通道、导入、音频特征缓存、封面、插件、XL Sense 选歌及收藏记忆重载、凭据往返、两种歌词窗口、静音播放、暂停、定位、队列恢复和 Flutter 主界面。再用包内库运行桥接和歌词测试，并在 Windows 上运行 Rust 工作区测试，包括需要 FFmpeg 的曲库测试。
3. **Test** 重新解压并运行应用测试及布局测试。即使原生编译失败，CI 仍尝试用调试库运行应用测试以收集失败信息。只有完整流程成功才上传本次 ZIP，保留 14 天。

解码测试从解压目录直接加载播放器，检查 20 种可直接播放的样本。另有两种样本需要应用的兼容处理，测试会先确认底层库无法单独读取，再通过真实播放队列检查播放时钟、暂停、定位、连续切换和跳过损坏文件。裸 E-AC-3 只对当前文件指定读取方式。[CAF](https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/CAF_spec/CAF_spec.html) 线性 PCM 按原采样率和位深转换为临时 WAV，关闭后自动清理。兼容读取限制为 512 MiB，保留原始文件。模拟 QQ 网页返回两页共 127 首，静音播放第 101 和 127 首，检查注销后的队列和临时文件。测试用的命令行工具不会打进 ZIP。

本地输出位于 `dist/XLMusic-Windows-x64.zip`。可用 `Get-FileHash .\dist\XLMusic-Windows-x64.zip -Algorithm SHA256` 核对摘要。GitHub 构建的包内 `BUILD.txt` 标明对应提交。测试构建不创建 GitHub Release，也不更新已有安装。

## 需要实际设备的复核

CI 使用隔离的临时目录和合成音频，播放输出定向到空设备。发布前还应检查多显示器的 DPI 切换、系统音量与实际音频设备、托盘和媒体键的占用情况、官方扫码和额外弹窗验证、第三方会员权限及真实 AI 服务的限流与超时。账号和内容只在用户选择的平台上验证，不能写入公开构建日志。
