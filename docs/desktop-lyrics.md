# M14 · macOS 歌词桌面桥

XLMusic 通过同一应用包内的 `xl-lyrics-desktop` 显示当前歌曲的桌面歌词。启用由本机用户授权。桥使用两条由系统为父子进程创建的匿名管道，播放、选词和歌词搜索仍由 XLMusic 管理。

## 应用接入与授权

在 Flutter 所有者中创建 `DesktopLyricsController(root, deck, lyrics)` 并调用 `load()`。`installed`、`enabled`、`connected` 和 `error` 通过 `ChangeNotifier` 更新。首次使用时三项布尔值均为 false。

- `install()` 在应用支持目录创建 `desktop-lyrics-v1.json`，记录已安装和关闭状态。传入空目录参数时只在内存保留状态。
- `setEnabled(true)` 保存授权并启动辅助进程。协议握手和首次同步得到确认后，`connected` 才变为 true。下一次启动会恢复已保存的本机选择。
- `setEnabled(false)` 当即停止发送、取消重连，并终止子进程。调用完成前会等待本次启动或关闭。如果写入失败，本次运行仍停止传输，`error` 会显示保存失败。
- `uninstall()` 停止传输、终止子进程并删除本机授权文件。辅助程序是应用包的一部分，由 XLMusic 的打包和卸载流程管理。
- 持有者释放时调用 `dispose()`，取消定时器和监听并终止辅助进程。若父进程崩溃，辅助进程也会在读到 EOF 或等待有效帧超时后关闭。

打包时将 `sdk/desktop-lyrics/*.swift` 编译为可执行文件，放在 XLMusic 主程序旁的 `Contents/MacOS/xl-lyrics-desktop`，随应用签名。Flutter 通过固定相邻路径和参数 `--stdio-v1` 调用 `Process.start`。辅助进程在验证 stdin/stdout 为管道后启动非激活式 AppKit 宿主，握手后收到歌曲才建立 `DesktopLyricsPanel`，收到清空、EOF、失效帧或终止信号即关闭。进程参数与 IPC 均无媒体路径、账号凭证、歌词源 ID 或请求头。歌词与歌词时轴只在管道和内存中流转。

## 管道协议 v1

每帧为 UTF-8 JSON 加 LF。接收上限为每帧 4 MiB，响应上限为 256 字节。所有帧含整数 `v: 1` 和 `seq`。序号从 0 开始并逐一递增，一次最多等待一帧的确认。双方将 stdout 保留给协议，对应错误由 XLMusic 以固定文案报告。

| 方向 | 类型 | 字段与时机 |
| --- | --- | --- |
| XLMusic → 辅助进程 | `hello` | 首帧，`seq: 0` |
| 辅助进程 → XLMusic | `ready` | 对 `hello` 的确认，`seq: 0` |
| XLMusic → 辅助进程 | `snapshot` | `title`、`artist`、`durationMs`、`positionMs`、`playing`、`lines`。首次同步、切歌、歌词或时长变化时发送 |
| XLMusic → 辅助进程 | `clock` | `positionMs`、`playing`。当前歌曲的暂停、恢复、拖动及播放时钟更新 |
| XLMusic → 辅助进程 | `clear` | 清空现有歌曲与歌词。无曲目时也用作保活 |
| 辅助进程 → XLMusic | `ack` | 确认已处理消息，原样回送该帧的 `seq` |

每句含 `startMs`、`endMs`、`text`、可空的 `translation` 和 `words`。每个词含 `startMs`、`endMs`、`text`。时间为歌曲内的绝对毫秒。逐行歌词以次行开始时间作为结束参考，最后一行参考歌曲时长。有经校验的词时，行区间涵盖原始词尾。纯文本歌词的起止时间均为 0。随附 Swift 面板契约使用 `DesktopSnapshot`、`DesktopLine`、`DesktopWord`；主线程上调用 `init()`、`update(_ snapshot: DesktopSnapshot)`、`close()`。原生时钟用单调时间在两次更新间最多推进 250 毫秒，暂停时直接使用发送端位置。

发送端以最新播放状态更新，连续位置变化最多每 125 毫秒同步一次，静止时每秒保活。确认等待上限为 2 秒。辅助进程等待有效帧的上限为 5 秒。子进程退出或确认失败时，授权仍有效则以 250 毫秒至 8 秒的退避周期重新启动，重连从新序号和完整快照开始。超出词数或帧大小时先简化为逐行时间，必要时继续显示歌曲和时钟，并在 Flutter 上报告简化状态。

## 已安装的歌词桌面与适配

本机只读核查涉及官网版 1.4.5（`com.xinglanzhenke.lyricsdesktop.direct`）和 Mac App Store 版 1.0.11（`com.xinglanzhenke.lyricsdesktop`）。两包的 `Info.plist` 均无 URL Scheme。原项目中 `LyricPanelController` 从进程内的 `LyricViewModel` 取数据，`SystemWidgetPlaybackBridge` 为 WidgetKit 发布快照和消费小组件控制指令。源码未提供可让 XLMusic 向这两个已装版本推送完整歌词和时钟的接收接口。

如原应用开发者要接入，可将 `Receiver.swift` 和 `netease-adapter/NeteaseDesktopLyricsAdapter.swift` 加入原应用目标，在授权后用独立管道对运行 `DesktopLyricsReceiver.run`。把回调交到主线程的 `NeteaseDesktopLyricsAdapter.apply`，在显示时钟中读取 `frame`。适配层将绝对毫秒映射至原项目 `LyricLine`、`LyricWordTiming` 的秒值、持续时间和译文。原应用随后可在其展示层选择该数据源，并在撤权或管道退出时清除适配状态。接收模块要求调用方持有管道文件描述符、处理 `SIGPIPE`，并在 EOF 或错误时撤下展示。这个适配层需要重新编译原应用。

## 离线验证

```sh
python3 sdk/desktop-lyrics/tests/test_receiver.py
cd apps/xl_music
~/.local/share/xlmusic/flutter/bin/flutter test --no-pub test/desktop_lyrics_test.dart
```

Swift 测试使用生产接收器和无 AppKit 的入口，核对实际管道响应、坏帧、EOF、超时与播放时钟。Flutter 测试覆盖授权、撤权、持久化、模拟故障重连，并启动同一 Swift 接收器的无窗口测试入口做跨语言联调。
