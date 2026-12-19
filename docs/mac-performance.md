# XLMusic · macOS 关键 UI 性能验收（M10）

本文记录 [macOS 功能与验收清单](macos-roadmap.md) 中 **M10（外观与流畅度）** 的离屏性能验收套件、实测数据、结构不变量及实机 Profile 复验步骤。

## 指标口径：离屏无头基准 vs 实机 VSync

为避免混淆测试环境数据与真实显示管线表现，M10 性能验收严格区分两类口径：

| 口径 | 入口 | 运行环境 | 指标含义 | 适用目的 |
| --- | --- | --- | --- | --- |
| 离屏无头验收 | `apps/xl_music/tool/mac_performance_test.dart` | `flutter test`（Debug Dart VM + `TestWidgetsFlutterBinding` + Skia CPU 软件渲染） | 真实 `Stopwatch` 统计的每帧 `tester.pump()` 墙钟耗时（p50 / p95 / max / mean），及 `ProcessInfo.currentRss` / `maxRss` | 在完全离屏、零窗口、零键鼠、零音频播放条件下，验证万曲规模下的列表虚拟化有界、渲染节点有界、按帧局部更新、无障碍降级与回归监控 |
| 实机 VSync 验收 | `apps/xl_music/tool/profile.dart` | `flutter run --profile -t tool/profile.dart`（AOT Profile + macOS 物理显示器与 Metal 管线） | `WidgetsBinding.addTimingsCallback` 按真实刷新率（60 Hz / 120 Hz ProMotion，预算 16.67 ms / 8.33 ms）统计 UI 线程与 Raster 线程的 p95 及超预算帧数 | 最终验证真实屏幕上的掉帧率与 GPU 光栅化开销 |

> 说明：离屏 `Stopwatch` 耗时包含 Debug 模式 Dart 解释/JIT、框架断言与 CPU 软件光栅化开销，**不能**等同于 macOS Release/Profile 模式下的 Metal VSync 帧时间；同样，离屏耗时达标不能替代实机 Profile 复核。

## 离屏验收场景与不变量

`apps/xl_music/tool/mac_performance_test.dart` 挂载真实的 `MusicApp` / `Home` / `QueuePage` / `LyricsPage` / `WordLyricText`，仅在服务边界注入纯内存的 `_MemoryLibrary`（12,000 首歌曲）、`_SilentPerfDeck`（静默队列，不初始化 `media_kit` 或系统音频会话）与 `_FixtureWordLyricProvider`（120 行带真实词边界、词间停顿与译文的离线同步歌词）：

1. **S1 · 12,000 首队列窗口滚动、万曲大跨度跳转与曲库检索**：在 `1440x900@1x` 桌面视口打开 12,000 首歌曲队列，执行 90 帧双向连续手势拖动与回弹帧，并直接执行跨万曲 `jumpTo(maxScrollExtent)` → `maxScrollExtent * 0.5` → `0`（验证 `TrackRowPrototype` / `SliverPrototypeExtentList` 避免按序测高），随后切回「本地音乐」验证万曲过滤检索；校验 `RenderSliverMultiBoxAdaptor` 实际挂载子项 `<= 80` 且 `RenderObject` 总数有界、无异常。
2. **S2 · 12,000 首连续切歌与主题切换**：在万曲队列下连续执行 44 次切歌（含底栏「下一首 / 上一首」按钮与跨万曲索引跳转）及日间/夜间外观切换；通过 `debugOnRebuildDirtyWidget` 校验跨万曲切歌期间 `QueuePage` 与 `ReorderableListView` 重建均为 **0**、仅可视区域内状态变化的 0–2 行局部重建，无 `AnimatedSwitcher` 或浮层节点泄漏、挂载行有界、无异常。
3. **S3a / S3b · 活动歌词逐词扫亮与按帧局部更新**：
   - **S3a（真实 `Home` + `LyricsPage` 舞台）**：以 120 帧推进播放时钟，覆盖词内扫亮、词间停顿与跨句切换；通过 `debugOnRebuildDirtyWidget` 校验句内推进期间 `LyricsPage`、`_LyricsStreamView`、`_LyricLineRow`、`WordLyricText` 重建次数均为 **0**，且 120 行歌词挂载项有界。
   - **S3b（独立 `WordLyricText` 120Hz 离屏基准）**：以 `8.33 ms` 步进连续驱动 180 帧折行中英混排逐词扫亮，校验整个扫亮过程触发 **0 次** Widget 重建（仅 `RepaintBoundary` 内部 `ClipPath` 按时钟重绘）。
4. **S4 · 歌词手动拖动、浏览脱离与回位**：在 120 行同步歌词上执行 40 帧连续手动拖动并同时推进播放时钟，校验自动跟随正确脱离、不与用户手势争抢，出现并可点击「回到当前句」平滑回位，挂载行数有界。
5. **S5 · 主界面播放时钟按帧局部更新**：在 12,000 首队列视图下连续推进播放位置，预热过一次性历史记录后校验 `Home`、`QueuePage`、`ListView`、`ReorderableListView`、`_TrackRow`、`CollectionTrackRow` 重建均为 **0**，每帧仅更新少量局部位置订阅元素，不随 12,000 首曲库线性增长。
6. **S6 · 无障碍降级与完整语义树**：同时开启 `MediaQueryData(disableAnimations: true)` 与 `tester.ensureSemantics()`，校验 `Motion.reduced == true` 与动画时长归零、`WordLyricText` 在词内推进期间 `transientCallbackCount == 0` 且按整词跳变、高亮叠加层具备 `ExcludeSemantics`（避免读屏重复朗读）、当前句暴露 `Semantics(selected: true)`，并量化带语义树下的切歌与主题切换耗时。

## 实测基线数据（离屏无头环境）

### 采集环境

- **设备与系统**：Apple M5（10 核），16 GiB RAM，macOS 27.2.1（Build 26B131）
- **工具链**：Flutter 3.50.3（stable），Dart 3.14.3（`~/.local/share/xlmusic/flutter/bin`）
- **视口与数据**：`1440x900@1x`，12,000 首内存曲目，120 行逐词+译文同步歌词
- **采集时宿主机状态**：后台存在并行测试负载（运行前 `uptime` 1 分钟平均负载 `6.77`）
- **静态检查与测试结果**：`dart analyze --fatal-infos tool/mac_performance_test.dart` 无问题；`flutter test --no-pub --reporter expanded tool/mac_performance_test.dart` **6/6 通过**（总耗时约 8 秒）

### 分场景性能汇总

| 场景 | 样本帧数 | p50 (ms) | p95 (ms) | max (ms) | mean (ms) | 挂载列表项 | RenderObjects | 进程 RSS (MiB) | 关键校验结果 |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- | ---: | --- |
| S1: 12k 队列窗口滚动 | 98 | 16.27 | 27.58 | 32.02 | 16.01 | 19..20 / 12000 | 3605..3756 | 383.2 (+137.2) | coldMount=795.0 ms；90 帧双向连续滚动 + 12k 搜索无异常 |
| S2: 12k 连续切歌与主题切换 | 60 | 32.28 | 64.60 | 110.71 | 34.02 | max 15 / 12000 | 3011..3061 (end 3001) | 462.8 (+60.0) | 44 次连续切歌（按钮 + 跨万曲跳转）+ 日夜切换无泄漏 |
| S3a: 真实歌词页逐词扫亮 | 120 | 2.48 | 5.28 | 10.56 | 2.92 | 10..10 / 120 | 1145..1145 | 463.2 (+0.4) | 句内扫亮 0 次 `LyricsPage` / `WordLyricText` 重建；跨句正常 |
| S3b: 逐词组件 120Hz 离屏基准 | 180 | 0.14 | 0.22 | 0.81 | 0.15 | 1 active line (wrapped) | 49 | 463.6 (+0.4) | 连续扫亮期间 0 次 Widget 重建（纯 `ClipPath` 重绘） |
| S4: 歌词手动拖动与回位 | 57 | 2.92 | 6.66 | 17.85 | 3.12 | 11..14 / 120 | 1165..1237 | 468.3 (+4.6) | 拖动脱离自动跟随 + 时钟并行推进 + 「回到当前句」正常 |
| S5: 主界面播放时钟局部更新 | 60 | 1.06 | 1.32 | 1.77 | 1.10 | 15 / 12000 | 3011 | 478.0 (+10.8) | `Home`/`QueuePage`/行重建=0；均帧局部重建 34.0 个元素 |
| S6: 无障碍降级与语义树 | 43 | 1.12 | 9.03 | 16.97 | 2.98 | 10 / 120 | 1124 | 518.6 (+40.6) | `disableAnimations=true`、`transientCallbacks=0`、`Semantics` 启用 |

### 进程内存（RSS）观察

- 测试进程基线 RSS：**231.1 MiB**
- 生成 12,000 首 `LibraryTrack` 内存曲库后：**235.6 MiB**（净增 **+4.5 MiB**，约 0.38 KiB/首）
- 全部 6 个场景连续执行后当前 RSS / 进程峰值 `maxRss`：**521.4 MiB** / **521.4 MiB**
- 稳态逐词与播放推进阶段内存增量极低（S3a `+0.4 MiB`、S3b `+0.4 MiB`、S4 `+4.6 MiB`、S5 `+10.8 MiB`）；总 RSS 增长主要来自 Debug Dart VM 在同一测试进程内跨用例保留的对象堆、首次 Skia 软件渲染画布缓冲以及 S6 开启完整语义树后的语义节点缓冲。

### 已落地的万曲队列与局部重绘优化（终验复测）

针对初版基线暴露的两处超万曲队列开销，现已完成实际代码优化并通过离屏回归验证：

1. **切歌 O(1) 隔离构建（消除 `QueuePage` / `Home` 整页重建与 O(N) 扫描）**：
   - `QueuePage` 按 `Deck.tracks` 引用及长度缓存总时长，超大队列（`> 256` 首）按需 O(1) 生成行键；页面级监听仅在队列列表内容或播放模式变化时 `setState`，普通切歌（`jump` / `step` / `toggle`）期间 `QueuePage` 与 `ReorderableListView` 重建为 **0**。
   - `QueuePage` 与 `Home` 本地曲库均拆分行级 `_QueueTrackRowSlot` / `_LibraryTrackRowSlot`，仅在单行 `(active, playing, favorite)` 状态变化时触发该行局部更新（视口外跨万曲跳转触发 0 行重建，视口内相邻切歌仅重建 2 行）。
   - 为 `AmbientAura`、`LiveEqGlyph`、`_TransportArtwork`、`_PrecisionScrubber`、`Transport`、`_DesktopSidebar` 及主内容区补齐 `RepaintBoundary` 隔离，避免切歌氛围渐变与 60Hz/120Hz 进度/均衡器重绘波及列表层。
2. **万曲队列 O(1) 大跨度跳转（消除可变行高顺序测高）**：
   - `QueuePage`（`ReorderableListView.builder` → `SliverPrototypeExtentList`）、`Home` 与 `CollectionPage` 统一提供无 I/O、跟随无障碍字号缩放的 `TrackRowPrototype` 作为 `prototypeItem`，在 `test/music_workspace_ui_test.dart` 中覆盖 `1.5x` `textScaler` 无溢出，并在 `S1` 实测 `jumpTo(maxScrollExtent)`（`> 500,000 px`）直达第 12,000 首且挂载子项维持 `15..20 / 12000`。

#### 优化后实测数据对比（离屏无头环境，`1440x900@1x`，41/41 验收用例全通过）

| 场景 | 样本帧数 | 初版 p50 (ms) | 优化后 p50 (ms) | 优化后 p95 (ms) | 优化后 max (ms) | 挂载列表项 | RenderObjects | 关键校验结果 |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- | --- |
| S1: 12k 队列窗口滚动 | 98 | 16.27 | **11.80** | 19.14 | 34.21 | 15..20 / 12000 | 3018..3773 | coldMount=744.6 ms；90 帧双向滚动 + 万曲大跨度 `jumpTo`（3 次跳转含校验总计 218.0 ms）+ 12k 搜索 |
| S2: 12k 连续切歌与主题切换 | 60 | 32.28 | **10.17** | 62.40 | 102.72 | max 15 / 12000 | 3029..3081 (end 3018) | 44 次连续切歌 + 日夜切换；`QueuePage` / `ReorderableListView` 重建 = **0**，p50 降幅 **68.5%** |
| S3a: 真实歌词页逐词扫亮 | 120 | 2.48 | 3.25 | 7.95 | 15.54 | 10..10 / 120 | 1153..1153 | 句内扫亮 0 次 `LyricsPage` / `WordLyricText` 重建；跨句正常 |
| S3b: 逐词组件 120Hz 离屏基准 | 180 | 0.14 | 0.17 | 0.33 | 0.93 | 1 active line (wrapped) | 49 | 连续扫亮期间 0 次 Widget 重建（纯 `ClipPath` 重绘） |
| S4: 歌词手动拖动与回位 | 57 | 2.92 | 7.72 | 12.40 | 71.29 | 11..14 / 120 | 1173..1245 | 拖动脱离自动跟随 + 时钟并行推进 + 「回到当前句」正常 |
| S5: 主界面播放时钟局部更新 | 60 | 1.06 | 1.69 | 2.32 | 2.68 | 15 / 12000 | 3029 | `Home`/`QueuePage`/行重建=0；均帧局部重建 34.0 个元素 |
| S6: 无障碍降级与语义树 | 43 | 1.12 | 1.40 | 12.25 | 26.55 | 10 / 120 | 1132 | `disableAnimations=true`、`transientCallbacks=0`、`Semantics` 启用 |

> 注：本次实测同样运行于后台并行负载环境（`test/home_test.dart`、`test/music_workspace_ui_test.dart`、`tool/layout_test.dart`、`tool/mac_performance_test.dart` 单进程 `-j1` 串行连跑，41/41 通过）；S2 p50 相比初版 32.28 ms 下降至 10.17 ms（-68.5%），RSS 基线 `234.7 MiB` → 峰值 `550.0 MiB`（终值 `517.4 MiB`）。

## 可复现步骤

### 1. 离屏自动化性能验收（无需窗口、不播放音频）

在仓库根目录执行：

```bash
cd apps/xl_music
~/.local/share/xlmusic/flutter/bin/dart analyze --fatal-infos tool/mac_performance_test.dart
~/.local/share/xlmusic/flutter/bin/flutter test --no-pub --reporter expanded tool/mac_performance_test.dart
```

若使用系统默认 PATH 中的 Flutter SDK，可省略路径前缀直接执行 `flutter test --no-pub --reporter expanded tool/mac_performance_test.dart`。执行结束后，标准输出末尾会打印完整的 Markdown 格式性能统计表（含各场景 p50 / p95 / max / mean、挂载项、RenderObjects 与进程 RSS）。

### 2. 实机 Profile 模式 VSync 复核（可选，人工在物理显示器上执行）

如需采集真实 macOS Metal GPU 管线与 ProMotion（120 Hz）/ 60 Hz 物理刷新率下的 UI/Raster 帧耗时，请在本地桌面环境手动运行（注意此步骤会打开应用窗口，切勿在后台自动化中执行）：

```bash
cd apps/xl_music
~/.local/share/xlmusic/flutter/bin/flutter run --profile -d macos -t tool/profile.dart
```

每累计 120 帧，`tool/profile.dart` 会在控制台输出 `XLMusic <Hz> Hz  预算 <ms> ms  UI p95 <ms> ms  Raster p95 <ms> ms  超预算 <n>/120`，可对照大曲库滚动、连续切歌与逐词扫亮场景完成实机 VSync 终验。
