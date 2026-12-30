# XLMusic Android 全新移动版 UI 与动效设计规范

> **版本定位**：面向 Android 真机彻底重构的现代高性能本地优先音乐播放器设计规范与公共组件指南。**绝非桌面版缩放**，而是以高定 Hi-Fi 声学器物感、类 iOS 级流畅跟手物理动效与单手高频操控为核心，完整承接并升级 XLMusic 全栈能力。
>
> **公共设计系统代码落点**：[`apps/xl_music/lib/src/mobile/neon.dart`](../apps/xl_music/lib/src/mobile/neon.dart) 及同目录 6 个模块文件（`neon_tokens.dart`、`neon_motion.dart`、`neon_primitives.dart`、`neon_navigation.dart`、`neon_sheets.dart`、`neon_player_kit.dart`）。所有组件均已通过离线 `dart format` 与 `dart analyze` 零警告检查，完全与业务控制器解耦，供页面层直接注入真实数据。

---

## 目录

1. [设计哲学与核心原则](#1-设计哲学与核心原则)
2. [信息架构（IA）与导航拓扑](#2-信息架构ia与导航拓扑)
3. [视觉设计系统（Neon Design Tokens）](#3-视觉设计系统neon-design-tokens)
4. [动效物理参数、手势与触觉反馈](#4-动效物理参数手势与触觉反馈)
5. [屏幕、横屏、大字体与无障碍适配矩阵](#5-屏幕横屏大字体与无障碍适配矩阵)
6. [全场景页面、控件与弹层详设](#6-全场景页面控件与弹层详设)
   - [6.1 启动与冷启动恢复](#61-启动与冷启动恢复)
   - [6.2 主页与本地导入](#62-主页与本地导入)
   - [6.3 本地曲库全部功能与智能歌单维护](#63-本地曲库全部功能与智能歌单维护)
   - [6.4 平台曲库与全局搜索](#64-平台曲库与全局搜索)
   - [6.5 播放中、逐词双语歌词、读音与匹配、播放队列](#65-播放中逐词双语歌词读音与匹配播放队列)
   - [6.6 XL Sense 全部子页](#66-xl-sense-全部子页)
   - [6.7 AI 分类与 AI 服务连接](#67-ai-分类与-ai-服务连接)
   - [6.8 六大平台账号、同手机保存码自动验与跨设备扫码](#68-六大平台账号同手机保存码自动验与跨设备扫码)
   - [6.9 插件中心](#69-插件中心)
   - [6.10 Android 系统悬浮歌词、迷你岛与媒体通知](#610-android-系统悬浮歌词迷你岛与媒体通知)
   - [6.11 全部设置、缓存管理、诊断日志与更新](#611-全部设置缓存管理诊断日志与更新)
7. [Neon 公共组件库接口清单与接入指南](#7-neon-公共组件库接口清单与接入指南)

---

## 1. 设计哲学与核心原则

1. **声学器物感与克制美学（Acoustic Craft）**
   - 封面艺术、曲目层次与歌词节奏永远是视觉中心。浅色模式采用温润画廊纸白（`#F6F8FB`）托举纯白卡片与极细发丝线；深色模式采用纯黑 OLED 画布（`#000000`）搭配深石墨炭卡片（`#11141B`）与 0.75px 微光边框，彻底消除廉价灰蒙感。
   - **严禁无意义装饰与假数据**：不伪造频谱波形、不虚构百分比进度、不展示虚假推荐歌单、不使用写死的模拟时钟或营销角标。空状态必须诚实、优雅、可一步触发真实动作。
2. **拇指黄金区与单手闭环（One-Handed Ergonomics）**
   - 85% 高频操作（切页、播停、左右滑切歌、展开播放页、搜索、来源筛选、收藏、单曲菜单、队列排序、歌词工具）全部落于下半屏拇指自然弧线内。
   - 触控目标下限：普通图标按钮 $\ge 42\text{–}44\text{ dp}$，主按钮/输入框 $\ge 46\text{ dp}$，列表曲目行 $\ge 66\text{ dp}$，底部导航与悬浮迷你栏 $\ge 60\text{ dp}$。
   - 移动端彻底用**可拖拽半屏/全屏底部弹层（Bottom Sheet）**替代桌面端居中 `AlertDialog` 与悬停 `Popover`，支持手指下拉跟手关闭与 Android 系统返回手势。
3. **120Hz 可中断物理动效（Interruptible Fluidity）**
   - 高频动画仅驱动合成层属性（`Transform` / `Opacity` / `ClipPath` / `RepaintBoundary`），进度条与三柱 EQ 均通过独立 `ValueListenable` 局部刷新，杜绝触发整页重建或逐帧布局重算。
   - 所有动效可被下一帧手势立刻打断；暂停、离屏或系统开启「减少动态效果」时自动归零动画时钟与空间位移。
4. **双语、深浅色与真实边界一等公民**
   - 所有界面控件、胶囊、按钮与分段条均针对**简体中文**与 **English** 双语实测留白，防止英文截断或中文过疏。
   - 延续 XLMusic 的本地优先与透明原则：所有联网域名、AI 发送字段、Token 预算、音频权限限制、移动副本保留策略都在动作前用简洁平实的语言说明。

---

## 2. 信息架构（IA）与导航拓扑

桌面版左侧 10+ 项固定侧栏彻底重构为**移动端 4–5 席悬浮磨砂底栏（横屏自动切左侧窄轨）+ 常驻悬浮迷你播放栏 + 全屏沉浸播放层**。

### 2.1 一级底栏导航（`NeonBottomDock` / `NeonSideRail`）

底栏严格维持 **4 席（基础）至 5 席（安装 XL Sense 后）**，避免拥挤与误触：

| 槽位 | ID | 简体中文 / English | 图标（常规 / 选中） | 核心承载范围 | 二次轻点（`onReselect`） |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 1 | `home` | **主页 / Home** | `home_outlined` / `home_rounded` | 快捷续播、本地导入、最近播放横架、已连接平台日推与精选歌单、空曲库引导 | 回到顶部 |
| 2 | `library` | **曲库 / Library** | `library_music_outlined` / `library_music_rounded` | 本地音乐 / 我喜欢的 / 歌单（个人·日推·推荐·本地）/ 专辑 / 歌手 / 最近播放 + 平台来源筛选 + 智能歌单维护 | 回到顶部或退回二级根 |
| 3 *(动态)* | `sense` | **Sense / Sense** | `graphic_eq_rounded` / `auto_awesome_rounded` | **仅安装并启用 XL Sense 插件后出现**：本机选歌、综合推荐、每日推荐/AI 推荐、音乐记忆、互动问答、学习记录 | 回到顶部并聚焦选歌框 |
| 4 | `search` | **搜索 / Search** | `search_rounded` / `search_rounded` | 全局跨源搜索（本机 + 全平台 + 搜索插件），歌曲/歌手/专辑/歌单四段，搜索历史与歌手钻取 | 自动聚焦搜索框并弹出键盘 |
| 5 | `hub` | **我的 / More** | `grid_view_outlined` / `grid_view_rounded` | 六大平台账号、插件中心（本地插件·歌词源·平台账号）、AI 分类（激活时置顶快捷入口）、AI 服务、悬浮歌词与迷你岛、全部设置与更新 | 回到顶部 |

> **插件扩展槽位策略**：
> - `XL Sense` 占据动态第 3 席；停用或卸载后平滑移出，底栏自动收敛为 4 席。
> - `AI 分类` 及第三方 `ui.extend` 导航扩展优先以醒目工具卡呈现在「主页快捷条」「曲库右上工具」及「我的 → 扩展工具」顶部，不把底栏撑破 5 席上限。

### 2.2 全应用层级拓扑

```text
NeonAppScaffold (自适应根壳：竖屏悬浮底栏 / 横屏左侧窄轨)
 ├── Tab 1: 主页 (Home)
 │    └── 弹层: 导入本地音乐(文件/目录) / 快捷歌单预览
 ├── Tab 2: 曲库 (Library)
 │    ├── 顶部分段: 本地音乐 | 我喜欢的 | 歌单 | 专辑 | 歌手 | 最近播放
 │    ├── 筛选条: 全部来源 | 本机 | 网易云 | QQ(扫码/官网) | 酷狗 | 汽水 | Apple | Spotify | 插件平台
 │    └── 二级页/弹层: 歌单详情 / 专辑详情 / 歌手详情 / 智能歌单检查(待处理·疑似重复·已选择) / 找回副本
 ├── Tab 3: XL Sense (动态插件)
 │    ├── 模式切换: 本机选歌 ⇄ 综合推荐(含平台/AI)
 │    └── 二级页/弹层: 选歌选项 / 推荐理由 / 每日推荐与准备度 / 音乐记忆中心 / AI画像多轮对话 / 偶尔问我 / 学习记录检视 / 保存的歌单与听法
 ├── Tab 4: 全局搜索 (Global Search)
 │    └── 二级状态: 歌手详情跨页钻取(保留上级搜索现场) / 专辑展开
 ├── Tab 5: 我的中枢 (Hub & Settings)
 │    ├── 六大平台账号总览 → 平台详情页 → 同手机保存码自动验弹层 / 跨设备扫码 / Spotify PKCE / 官网同步
 │    ├── 插件中心 (本地插件 | 歌词源 | 平台账号)
 │    ├── AI 分类三步流 (配置 → 进度 → 分类预览与建单)
 │    ├── AI 服务连接页 (订阅方案·API Key·自定义兼容·测试·AI请求明细)
 │    ├── Android 系统悬浮歌词与迷你岛设置页 (权限引导 + 实时预览)
 │    └── 全部设置 → 缓存管理二级页 / 诊断日志导出 / 开源许可 / 关于与更新
 ├── 常驻悬浮底栏组合 (NeonDockStack)
 │    ├── NeonMiniPlayer (左右滑切歌 · 上滑/点击展开播放页 · 零重建底边进度细线)
 │    └── NeonBottomDock (横屏自动隐藏并切为左侧 NeonSideRail)
 └── 全屏沉浸播放页 (NeonDragToDismiss 下拉跟手收起)
      ├── 封面舞台 ⇄ 逐词双语/注音歌词舞台
      └── 底部弹层: 播放队列 / 歌词匹配与搜索 / 歌词源管理 / 歌词显示与读音偏移 / 歌曲菜单 / 播放设备 / 悬浮歌词快捷控制
```

---

## 3. 视觉设计系统（Neon Design Tokens）

> 实现文件：[`apps/xl_music/lib/src/mobile/neon_tokens.dart`](../apps/xl_music/lib/src/mobile/neon_tokens.dart)。自动与 XLMusic 既有 `MusicPalette` 和 10 套 `ThemeAccent` 联动；即使宿主尚未替换 `ThemeData`，`context.neon` 也能从 `context.palette` 自动派生全套移动端 Token。

### 3.1 昼夜色彩分层

| 语义 Token | 浅色模式（Gallery Paper） | 深色模式（Obsidian OLED） | 用途说明 |
| :--- | :--- | :--- | :--- |
| `canvas` | `#F6F8FB` | `#000000` | 页面底层画布（深色纯黑适配 OLED 边框融合） |
| `surface` | `#FFFFFF` | `#11141B` | 分组卡片、账号卡、表单底面 |
| `surfaceElevated` | `#FFFFFF` | `#181D27` | 底部弹层、悬浮卡片、高亮分段胶囊 |
| `surfaceMuted` | `#EDF1F7` | `#1C222E` | 搜索框、分段底轨、状态中性胶囊底色 |
| `chrome` | `#FFFFFF` @ 89% | `#131720` @ 85% | 磨砂底栏、悬浮迷你播放栏、滚动吸顶顶栏（配 `BackdropFilter(sigma: 22–24)`） |
| `chromeSolid` | `#FAFCFF` | `#131720` | 减少动态效果或禁用模糊时的高对比不透明回退面 |
| `hairline` | `#E4EAF2` | `#222938` | 0.7–0.8px 分割线与卡片外描边 |
| `hairlineStrong` | `#CBD6E4` | `#343F54` | 次级按钮描边、弹层拖拽把手 |
| `ink` / `muted` / `subtle` | `#111B2B` / `#506177` / `#75869C` | `#F4F7FB` / `#A9B4C4` / `#788496` | 主标题 / 副标题 / 次要时间戳与提示 |
| `accent` / `accentInk` / `accentSoft` | 跟随 10 套 `ThemeAccent` 自动计算 | 跟随 10 套 `ThemeAccent` 自动计算 | 强调色、可读文字强调色、柔底胶囊色 |
| `success` / `warning` / `danger` | `#138356` / `#9C5D0B` / `#C93452` | `#52D69B` / `#F5C46C` / `#FF8AA0` | 已授权/验签通过、待核对/需验证、失败/危险操作 |

### 3.2 双语排版标尺（`NeonTypography`）

字体回退链 `['Noto Sans CJK SC', 'PingFang SC', 'Microsoft YaHei UI']`，数字与时间统一使用 `FontFeature.tabularFigures()`：

| 样式方法 | 字号 / 字重 | 字距 / 行高 | 典型用途 |
| :--- | :--- | :--- | :--- |
| `displayLarge` | `28sp`（小屏 `24sp`） / `w700` | `-0.65` / `1.18` | 一级页面折叠大标题 |
| `titleLarge` | `22sp`（小屏 `19sp`） / `w700` | `-0.40` / `1.24` | 播放页歌名、二级页标题、空状态标题 |
| `titleMedium` | `17sp` / `w700` | `-0.25` / `1.28` | 分区标题、弹层标题、账号/QR 卡片主标 |
| `bodyLarge` | `15sp` / `w600` | `-0.15` / `1.34` | 曲目主名、设置行主标题 |
| `bodyMedium` | `14sp` / `w400` | `0` / `1.48` | 正文、授权与隐私边界说明、推荐理由 |
| `bodySmall` | `12.5sp` / `w500` | `0` / `1.38` | 歌手·专辑、副说明 |
| `tabularCaption` | `12sp` / `w600` (`tabularFigures`) | `0` / `1.20` | 播放时间、曲目计数、评分、Token 用量 |
| `lyricPrimary` | 当前句 `26sp`（紧凑 `21sp`） / 非当前 `22sp`（`18.5sp`） `w700` | `-0.45` / `1.30` | 全屏逐词/逐行主歌词 |
| `lyricTranslation` | `15sp`（紧凑 `13.5sp`） / `w500` | `0` / `1.38` | 歌词译文 |
| `lyricReading` | `12.5sp`（紧凑 `11.5sp`） / `w500` | `+0.15` / `1.32` | 粤拼 / 普通话拼音 / 罗马音注音 |

### 3.3 圆角与间距体系

- **间距**：`NeonSpacing` = `4 / 8 / 12 / 16 / 20 / 24 / 32 dp`。
- **页边距**：`NeonLayoutMetrics.pagePadding` — 小屏（`<360dp`）`14dp`，常规（`360–599dp`）`18dp`，宽屏/横屏（`≥600dp`）`24dp`。
- **圆角**：小封面 `10dp`，按钮/搜索框/曲目高亮行 `14dp`，分组卡片/迷你播放栏 `18dp`，大封面/QR 卡片 `22dp`，底部弹层顶角 `26dp`，悬浮底栏 `28dp`，胶囊 `999dp`。

---

## 4. 动效物理参数、手势与触觉反馈

> 实现文件：[`apps/xl_music/lib/src/mobile/neon_motion.dart`](../apps/xl_music/lib/src/mobile/neon_motion.dart)。

| 类别 | Token | 时长 / 物理参数 | 曲线 | 减少动态效果降级 |
| :--- | :--- | :--- | :--- | :--- |
| 按下微缩 | `NeonMotion.tap` | `110 ms` · `scale 0.97`（大卡片 `0.985`） | `Cubic(0.20, 0, 0, 1)` | 取消缩放，仅 `60 ms` 轻不透明度反馈 |
| 松手回弹 | `NeonMotion.release` | `220 ms` | `Cubic(0.24, 1.06, 0.36, 1)` (`springSoft`) | `0 ms` 即时复原 |
| 控件/胶囊切换 | `NeonMotion.control` | `240 ms` | `Cubic(0.20, 1, 0.32, 1)` (`emphasized`) | `0 ms` 即时切换 |
| 页签/页面切换 | `NeonMotion.page` | `280 ms` · 淡入 + `8dp` 纵滑；Push 路由使用 `NeonPageTransitionsBuilder`（底层 `-24%` 视差） | `emphasized` | `0 ms` 即时切换，零视差 |
| 弹层展开 / 播放页下拉 | `NeonMotion.sheet` | `360 ms` / `NeonDragToDismiss` 拖拽阈值 `128dp` 或速阈 `680 px/s`，拉动时圆角由 `0→28dp`、整体缩至 `0.955x` | `Cubic(0.26, 0.88, 0.22, 1)` (`sheetCurve`) | `120 ms` 纯淡入，取消位移与缩放 |
| 播放页封面呼吸缩放 | `NeonMotion.artwork` | `420 ms` · 暂停 `0.88x` 静置，播放 `1.00x` 舒展并浮起柔光投影 | `springSoft` / `easeOut` | 固定 `0.96x` 不缩放 |
| 环境光晕切歌 | `NeonMotion.ambient` | `550 ms` · 双极零模糊径向渐变（`NeonAmbientBackdrop`） | `Curves.easeOutCubic` | `120 ms` 缓切 |
| 逐词扫亮 | `WordLyricText` | 播放器单调时钟锚定，最大前瞻 `240 ms`，真实字形盒裁剪 | 线性跟随音频时钟 | 到达每词起点整词点亮 |

**手势冲突防线**：
- `NeonMiniPlayer` 横向拖拽（阈值 `46dp` / 速阈 `480 px/s`）用于切上下曲，纵向快滑（`vy < -240`）用于展开播放页，与主内容区互不干扰。
- `NeonSwipeActionTile`（右滑下一首播 / 左滑移除）**仅用于纯纵向滚动列表**（如播放队列、本地音乐列表、历史列表），严禁嵌套于横向 `PageView`/`TabBarView` 内以避免手势竞争。

**触觉反馈映射（`NeonHaptics`）**：
- `selection`：切底栏、切分段/筛选胶囊、拖动进度条触及首尾、下拉播放页过关闭阈值。
- `light`：播放/暂停、收藏切换、迷你栏/大封面横滑切歌、确认普通操作。
- `medium`：长按呼出歌曲菜单、队列开始拖拽排序、触发清空/删除/卸载等危险确认。

---

## 5. 屏幕、横屏、大字体与无障碍适配矩阵

所有自适应判断由 `NeonLayoutMetrics.of(context)` 统一计算，页面无需散落硬编码断点：

| 场景 | 触发条件 | 布局与控件自动响应策略 |
| :--- | :--- | :--- |
| **小屏手机** | `width < 360dp` (`isCompact`) | 边距收至 `14dp`；大标题缩至 `24sp`；`NeonQrCard` 自动缩放二维码边长确保不溢出；分段胶囊超出即自动横向滚动；双列专辑网格保持舒适留白 |
| **标准手机** | `360dp ≤ width < 600dp` | 边距 `18dp`；底部悬浮 `NeonMiniPlayer` + `NeonBottomDock`；`NeonDockInset.of(context)` 自动为所有滚动列表注入精准底部留白 |
| **横屏 / 宽屏 / 折叠屏** | `(isLandscape && width >= 540) \|\| width >= 720` (`useSideRail`) | 底部导航自动切换为左侧 `74dp` 宽 `NeonSideRail`，释放全部垂直浏览高度；`NeonSliverHeader` 收紧展开高度至 `58dp`；播放页自动切左右分栏（左 42% 封面与播控 / 右 58% 歌词流）；专辑/歌单网格自动扩至 3–4 列；底部弹层自动居中限宽 `560dp` |
| **大字体（高 `textScale`）** | `textScale >= 1.25` (`isLargeText`) | `dockHeight`（60→74dp）与 `miniPlayerHeight`（60→78dp）按比例放宽；5 席底栏在 `textScale >= 1.55` 时自动切换纯大图标模式（保留 `Semantics` 与长按 `Tooltip`）；`NeonListRow` 标题最多 2 行、副标最多 3 行绝不裁切；`NeonSegmentedControl` 自动切换可横滑模式 |
| **键盘弹出** | `viewInsets.bottom > 40` | `NeonAppScaffold` 自动收起悬浮底栏与迷你播放栏（`hideDockOnKeyboard: true`），避免输入搜索词、AI 选歌语句或改歌单名时遮挡视野 |
| **减少动态效果** | `MediaQuery.disableAnimationsOf(context)` | 关闭所有缩放、位移动画与 `BackdropFilter` 模糊（改用高对比 `chromeSolid`）；`NeonEqBars` 显示静态高低柱；加载指示降级为静态语义图标或静止进度条 |
| **RTL 与读屏（TalkBack）** | `Directionality` + `Semantics` | 所有滑动指示胶囊使用 `AnimatedPositionedDirectional`；所有自定义按压控件显式标注 `button / selected / header / slider` 语义，切页时退场旧页立即套用 `ExcludeSemantics + ExcludeFocus + IgnorePointer` |

---

## 6. 全场景页面、控件与弹层详设

### 6.1 启动与冷启动恢复

- **无缝冷启动**：Android 原生 `LaunchTheme` 背景严格跟随系统昼夜（昼 `#F6F8FB` / 夜 `#000000`），Flutter 首个加载帧仅展示居中品牌图标（无假进度、无闪白、无开屏广告）。
- **静默队列恢复**：
  - 自动恢复上次退出时的队列与播放位置；若「设置 → 启动后自动播放」关闭（默认），仅就绪于暂停态并展示在悬浮迷你栏上，等待用户主动点播。
  - 若上次曲目因本地文件失效或平台登出暂不可播，保持暂停不弹窗打断，底部 `showNeonToast` 轻提示「上次播放的歌曲暂不可用，请检查平台登录或本地文件」，附「查看队列」按钮。
- **启动页策略**：读取 `PlayerPreferences.startPage`（本地音乐 / 我喜欢的 / 歌单 / 直接拉起全屏播放页）。
- **启动失败兜底**：极端情况下核心初始化失败时，渲染洁净错误页（`NeonEmptyState` 变体），提供错误摘要展开、「复制错误信息」「导出诊断日志」「重试启动」。

### 6.2 主页与本地导入

- **原则**：主页**完全由真实数据驱动**，绝不拼凑假榜单或占位推荐。
- **空曲库初遇状态**（无本地歌曲且未连接任何平台）：
  - 使用 `NeonEmptyState` 展示清爽声学图标 + 「把喜欢的音乐带进来 / Bring your music in」+ 诚实说明（支持本地导入离线听，或连接音乐平台账号）；
  - 主按钮：**导入本地音乐**（弹出底部动作表选择「选择音频文件（多选）」或「选择音乐文件夹（SAF 增量扫描）」）；
  - 次按钮：**连接音乐平台**（直达六大账号列表）；
  - 底部注记：明确说明移动端导入会将选定文件复制到应用私有目录并按内容摘要与文件名去重，支持 FLAC / ALAC / WAV / MP3 / AAC / OGG / Opus 等格式。
- **真实数据工作台**（按实际拥有的数据动态显隐各区）：
  1. `NeonSliverHeader`：标题「主页 / Home」，右侧双图标按钮「导入（`add_rounded`）」「账号/设置头像」。
  2. **快捷胶囊条（`NeonFilterChipBar`）**：按条件展示——有收藏时显示「听遍收藏」、安装 AI 分类时显示「AI 分类」、安装 XL Sense 时显示「帮我选歌」、始终提供「导入音乐」。
  3. **最近播放（有历史记录时）**：`NeonSectionHeader("最近播放", actionLabel: "全部")` + `NeonHorizontalShelf`（最多 12 张 `NeonShelfCard`，右下浮现快捷播放按钮）。
  4. **今日推荐（已连接支持日推的 QQ / 网易云 / 酷狗时）**：平台切换小胶囊 + 紧凑 4 首 `NeonTrackTile` 预览卡，底部提供「播放全部」与「查看全部」。
  5. **推荐歌单（已连接支持推荐歌单的平台时）**：`NeonHorizontalShelf`，每张卡左上角以 `NeonStatusPill` 诚实标注「个性化推荐」或「平台精选」及平台图标。
  6. **本地歌单（已有本地歌单时）**：2 列紧凑网格，点击进歌单详情。
- **后台导入进度条**：执行文件复制/文件夹扫描时，主页顶部平滑滑出 `NeonProgressMeter` 卡片，实时显示真实已导入数与去重跳过数，不阻断播放或浏览。

### 6.3 本地曲库全部功能与智能歌单维护

- **页头架构**：
  - `NeonSliverHeader("曲库 / Library")`，右侧「导入（+）」「新建歌单（在歌单视图）」。
  - 吸顶 `NeonSegmentedControl`（可横滑，记住上次停留视图）：**本地音乐 · 我喜欢的 · 歌单 · 专辑 · 歌手 · 最近播放**。
- **来源筛选条**（在「我喜欢的」与「歌单」下显示）：
  - `NeonFilterChipBar`：默认选中「全部来源」，后接「本机」与各已连接且可读的平台（`leading` 嵌入 `AccountPlatformIcon`，带账号昵称提示）。
- **六大子视图**：
  1. **本地音乐**：顶部内嵌 `NeonSearchField`（按歌名/歌手/专辑即时筛选）+ 排序按钮（默认/歌名/歌手/专辑/时长）+ 双主按钮「播放全部（覆盖当前搜索全部分页）」「随机播放」；列表采用 `NeonSwipeActionTile` + `NeonTrackTile`（右滑「下一首播」）；单曲菜单支持：下一首播、加入队列、收藏/取消收藏、加入本地歌单、编辑标签（安装 Sense 时）、查看文件信息、移出曲库（二次确认明确说明保留导入副本/原文件）。
  2. **我喜欢的**：聚合本地与支持平台喜欢；头部固定动作栏提供 **「播放全部」**、**「听遍收藏」** 主按钮与 **「检查收藏」** 图标/文字按钮；网易云与 QQ 支持同步写入收藏状态，不支持写入的来源诚实标示只读。
  3. **歌单**：有云端连接时，二级胶囊切换 **个人歌单 · 每日推荐 · 推荐歌单 · 本地歌单 (N)**；本地歌单支持新建、重命名、删除、长按拖拽排序曲目；歌单详情页头含封面拼图、曲数、总时长、**「播放全部」**、**「少播重复」**、**「检查歌单」**。
  4. **专辑**：2 列（横屏 3–4 列）`NeonShelfCard` 网格，封面使用内嵌图或 `RecordArt`；详情页按曲序展示。
  5. **歌手**：列表展示代表封面、歌手名、曲目数，点击进入该歌手作品与专辑分组。
  6. **最近播放**：记录 XLMusic 内播放历史；顶部「清除历史」确认弹层（明确提示若开启学习将同步清理学习记录）；单行左滑可逐条删除；若「记录播放历史」已关闭，展示诚实 `NeonEmptyState` 与「去设置开启」按钮。
- **智能歌单维护（本机运行，不调用 AI）**：
  - **检查收藏 / 检查歌单（全屏底部弹层 `maxHeightFraction: 0.94`）**：
    - 顶部提示条：若平台歌单分页尚未全部加载完，以 `warning` 样式条诚实说明「仅检查已载入的 X 首，暂不提供批量确认」，并提供「继续加载全部」。
    - 三段 `NeonSegmentedControl`：**待处理 (N) · 疑似重复 (N) · 已选择 (N)**。
    - **待处理**：卡片明确列出 8 类真实问题之一（文件不在曲库 / 文件缺失或无法访问 / 需到原平台播放 / 平台断连 / 平台标记版本不可用 / 最近未获完整播放授权 / 最近播放失败可重试 / 所选替代版暂不可用），一键点「找回」打开副本搜索子页（先搜本机与已载入平台；仅用户显式点击「联网查找」并核对检索词后才向可搜索的已连接平台发请求）。
    - **疑似重复**：按规范化歌名+歌手+版本标记+时长（≥20s 且误差 ≤1% 且 ≤1.5s）自动分组，逐项对比歌名、歌手、专辑、精准等宽时长、来源图标与本地路径；每版提供 **「试听」**（插播不保存选择）、**「就听这版」**、**「分开保留」**。
    - **已选择**：展示已关联替代版的原曲与所选版本，一键「恢复原样」。
    - 弹层底栏：支持 **「撤销上次操作」**；批量保存前弹出「变更清单确认表」，确认后重新校验所选本机文件可读性再原子写入 `collections.json`。
  - **听遍收藏 / 少播重复**：
    - 仅从当前列表（含当前筛选词与来源）选曲；结合版本去重、同歌手穿插以及（若开启学习）XL Sense 近期收听避重排序。
    - 若当前正在播放/暂停到一半/已有手动插队，**保留当前曲、进度与手动插队**，仅替换后续待播；执行后以 `showNeonToast` 提示本轮曲数并提供一键 **「撤销」**（若队列或模式已被手动改动则安全放弃撤销）。队列页顶部呈现本轮位置进度条与完成后 **「重新洗牌」**。

### 6.4 平台曲库与全局搜索

- **平台曲库体验**：
  - 支持分页的喜欢、个人歌单与详情在滚动接近底部时自动续读下一页并按条目去重；某页失败时保留已读条目，列表尾部展示紧凑错误卡与「从第 X 页重试」；下拉刷新从第 1 页重载并自动重试失败封面。
  - 严格遵守平台真实能力边界：
    - 网易云 / QQ（直连扫码或官网自动会话）/ 酷狗 / 汽水：按权益点播完整直连音频，临时缓冲切歌即回收；仅试听、版权受限或 DRM 曲目清晰提示失败原因；网易云在符合条件时后台自动执行 AAC→标准 MP3 与官方备用重试。
    - Spotify：云端曲目附官方来源归属标识，点击播放交由选中的 Spotify Connect 设备，无活动设备时底部弹出「选择 Spotify Connect 设备」弹层并附「刷新设备」。
    - Apple Music：支持可用原生授权或隔离官网快照浏览（清晰提示普通官网快照仅浏览）。
- **全局搜索（Tab 4）**：
  - 顶部常驻 `NeonSearchField`（320ms 防抖，输入即时展示清除键与加载态）+ `NeonSegmentedControl`：**歌曲 · 歌手 · 专辑**。
  - **空搜索态**：展示「最近搜索」可点选/长按删除胶囊 + 「搜索范围」状态卡（列出本机及已连接平台图标，若未连平台附「去连接音乐账号」引导）。
  - **结果态**：
    - 顶部来源筛选胶囊（全部 / 本机 / 各平台），带各源加载微指示与单源失败「重试」按钮；若某平台仅支持缓存检索则诚实标注「仅已载入」。
    - **歌曲**：统一跨源排序去重，支持播放单曲、「播放全部（遵守 200 首上限）」、收藏、加歌单。
    - **歌手**：展示歌手卡片与来源图标，点击进入**歌手作品钻取页**（完整保留上级搜索分页与滚动位置，返回瞬时恢复）。
    - **专辑**：可折叠专辑卡片组，展开查看曲目。

### 6.5 播放中、逐词双语歌词、读音与匹配、播放队列

#### A. 全屏沉浸播放页（Now Playing）
- **展开与收起**：由 `NeonMiniPlayer` 点击或上滑拉起，整页包裹于 `NeonDragToDismiss` 中，支持任意空白/顶栏向下跟手拖动收起（带圆角缩放阻尼），背景铺设跟随当前封面主色的 `NeonAmbientBackdrop`。
- **竖屏双面舞台**（顶部胶囊 `封面 | 歌词` 一键切换，或左右滑动切换）：
  1. **封面主舞台**：
     - **顶栏**：下拉收起键 · 来源小胶囊（如 `本机 · FLAC` / `QQ 音乐`）· 悬浮歌词/迷你岛快捷开关 · `⋯` 更多菜单。
     - **封面区（`NeonArtworkStage`）**：占视口高度 ~38%，播放态 `1.0x` 带封面色柔光阴影，暂停态平滑收拢至 `0.88x`；左右滑封面可直接切上下曲。
     - **两行实时歌词预览槽**：位于封面下方，显示当前句与下一句（或当前句+译文），轻点直接切入全屏歌词舞台。
     - **曲目信息 + 收藏**：左侧歌名（最多 2 行）与可点击的歌手·专辑（点歌手跳全局搜索），右侧 44dp 动态收藏心形（`FavoriteGlyph` 上涌+星芒微动效；同步中转圈；不支持收藏的平台诚实置灰并提示原因）。
     - **进度条（`NeonScrubber`）**：静置 4.2dp，触摸拖动平滑加粗至 8.5dp，等宽显示已播与剩余时间。
     - **主播控区**：播放模式（顺序 / 随机 / 列表循环 / 单曲循环） · 上一曲 · `64dp` `NeonPlayPauseButton` · 下一曲 · 队列按钮。
     - **底部拇指工具条**：`歌词` · `设备/音质`（Spotify Connect 切设备或查看当前音频缓冲状态） · `找相似`（若安装 XL Sense） · `悬浮歌词`。
  2. **全屏逐词双语与注音歌词舞台**：
     - **顶栏收敛**：压缩为 52dp 紧凑条（40dp 小封面 + 歌名/歌手 + 迷你播停键 + 切回封面按钮），将 **72%+ 屏幕空间**完整交给歌词。
     - **逐词、双语与注音三层渲染**：
       - 每行采用 `NeonLyricLineTile`；开启逐词且存在已校验词时间时，将 XLMusic 既有 `WordLyricText` 注入 `primaryChild`（基于真实 `RenderParagraph` 字形盒扫亮；减少动态时整词点亮；缺词边界行自然降级逐行高亮，绝不按字数造假）。
       - 上层可选 **注音行**：优先显示来源自带罗马音；中文歌曲缺注音时按 `ReadingMode`（自动识别粤语/普通话 → `jyutping.tsv.gz` 粤拼或 `pinyin.tsv.gz` 拼音，或用户指定模式 / 不补全）异步补全显示。
       - 下层可选 **译文行**：按选定译文语言对齐显示（支持自动从已核验其他源补齐 500ms 内译文）。
     - **滚动浏览与精准跳转**：默认锚定视口 38%–42% 位置平滑跟随；手指主动上下滚动时立即暂停跟随，中央浮现细虚线 + 目标行时间戳 + 一键「跳转此处」按钮，4 秒无操作或点「回到当前」丝滑回位；轻点任意同步行直接 seek。
     - **歌词底部拇指工具栏**：`译`（译文开关） · `音`（注音与读音模式快切弹层） · `词`（逐词/逐行） · `偏移`（`-2.0s ~ +2.0s` 100ms 步进条） · **匹配**（打开歌词匹配弹层） · **歌词源**。
- **横屏播放页**：自动切为左 42%（紧凑封面 + 标题收藏 + 进度条 + 播控）与右 58%（逐词双语歌词流 + 底部工具条），零挤压、零滚动裁剪。

#### B. 歌词匹配与歌词源（底部弹层）
- **歌词匹配弹层**：保留搜索框 + 7 项横向来源过滤胶囊（全部 / 网易云 / QQ / LRCLIB / 汽水 / 酷狗 / AMLL DB，切换来源直接重查）+ 「恢复自动匹配」按钮。每条候选卡片展示：歌名/歌手/专辑、等宽时长、**匹配得分胶囊（如 `94 分`）**、**已核验格式标签（逐词 / 逐行 / 译文 / 纯音乐）**、**歧义/版本核验提示（如「版本待核对 · 时长差 4.2s」）**，明确仅点击「选用」才更换当前歌词。
- **歌词源管理弹层**：列出 6 大官方歌词源，一键安装全部或单项安装均弹出 `showNeonConfirmSheet` 明确展示允许访问的 HTTPS 域名清单及隐私说明（仅传歌名、歌手、时长或搜索词，音频与路径永不离机），支持独立开关与卸载清理缓存。

#### C. 播放队列（底部弹层 `maxHeightFraction: 0.88`）
- **顶栏**：标题「播放队列 (N)」 + 播放模式切换键 + **「少播重复」**（仅重排待播部分，保留当前曲） + **「清空」**。
- **XL Sense 智能续播状态条**（激活时置顶显示）：清晰说明「智能续播运行中 · 剩余 ≤3 首时自动追加本机/可用曲库，不调用 AI」，提供「停止续播」按钮。
- **高性能虚拟列表**：`ReorderableListView.builder` 仅挂载可视行（万级曲库零掉帧）；当前曲高亮并显示 `NeonEqBars`；右侧拖拽把手支持长按排序，左滑快速移出队列；右下角浮动定位按钮一键滚回当前播放曲。

### 6.6 XL Sense 全部子页

1. **XL Sense 首页**：
   - 空本地曲库且未连平台时，直接呈现 `NeonEmptyState` 引导添加文件夹或歌曲（免登录即可用）。
   - 顶部栏：`XL Sense` + 模式切换胶囊（`本机选歌` ⇄ `综合推荐 / AI 选歌`）+ 右侧三图标按钮（`保存的听法` / `每日推荐` / `音乐记忆`）。
   - **本机选歌子页**：自然语言筛选框 + 快捷场景横向胶囊（为你推荐 / 我的收藏 / 最近常听 / 很久没听 / 深夜听过 / 经常听完 / 像你常听 / 找相似的歌 / 接着当前歌曲播）+ 衔接节奏分段（自然衔接 / 逐渐加快 / 逐渐放慢）+ 本地声音特征后台分析进度卡（`NeonProgressMeter` + 暂停/重试）+ 结果预览区（显式提示同歌手/同风格回退原因，不自动改队列，支持逐首「编辑标签」底部弹层）。
   - **综合推荐子页**：
     - 顶部自然语言点歌输入框 + 示例提示胶囊（「接着昨晚的感觉」「只听粤语不要现场版」「像周深的情歌」）+ **「选歌选项」**按钮（打开半屏弹层配置：AI 理解与选歌开关、联网找歌开关、加入平台收藏与歌单、智能续播开关、当前模型与今日剩余 Token 额度）。
     - 首次联网找歌或首次使用当前模型时弹出清晰的 `showNeonConfirmSheet` 说明检索词、发送范围与目标平台。
     - **选歌进度卡**（生成中实时呈现）：分项列出参与分析记录数、收藏/近期样本、平台检索词与当前匹配数、AI 提议数及本次用量（含 `≈` 估算标记），顶部提供红色「停止」按钮随时中断并返回原预览。
     - **预览列表**：每首 `NeonTrackTile` 下方附带可点「推荐理由」轻胶囊，点开底部卡片展示 AI 引用依据 / 同歌手关联 / 本机补选，提供「多听此歌手」「少听此歌手」「记住排除条件」「仅本次移除」。
     - **吸底操作栏**：主按钮 **「播放全部」**（若开智能续播注明自动切顺序）+ 次按钮 **「追加队列」**（已有当前曲时显示，支持安全撤回）+ **「换一批」** + **「保存」**（底部选项：存为固定歌单 / 存为动态听法）。
2. **每日推荐 & 每日 AI 推荐子页**：
   - 展示当日固定歌单（或无 AI 模式下的本机+平台发现推荐），显示来源统计胶囊与「刷新今日推荐」按钮。
   - **无 AI 发现选项**（已连接平台时）：独立开关「从已登录平台发现新歌」（避开已载入日推）与「按偏好歌手找新歌」（最多发 3 位歌手名，不发画像与日志）。
   - **每日 AI 推荐开关与准备度卡片**：
     - 折叠式 `NeonProgressMeter` 组分别呈现 **「收听与收藏（5 项指标，70 分就绪）」** 与 **「平台点播（累计 100 歌手·天）」**，已有确认画像则直接亮起「已就绪」绿标。
     - 独立控制生成数量（10 / 20 / 30 / 50 首）与「新歌不足时联网补选」。
3. **音乐记忆中心（独立二级页）**：
   - **本机学习状态卡**：开启/暂停本机学习、开启/关闭「记住平台听歌习惯」；近 7 天真实统计卡严格区分「本机主动点播（次）」「队列自动播」「平台歌手活跃日（天）」，绝不混淆单位；展示正在观察中的歌手与「也喜欢其他歌，记为长期偏好」快捷确认。
   - **AI 音乐画像向导（独立全屏流）**：
     1) 选择样本范围（仅本地 / 含平台收藏与歌单）+ 是否开启具体作品模式（可展开「查看实际发送内容」核对模型、字节与字段）；
     2) 生成草稿并展示口味摘要、推荐方向与判断依据，勾选「未来 7 天多推荐」标签；
     3) 多轮对话回答或本机修正指令（「多听爵士」「少听某某」「忽略某某」「排除摇滚」），顶部实时显示本次对话累计、上次请求与今日总用量；
     4) 必须显式点击 **「确认画像」** 才写入长期记忆，取消绝不污染记忆。
   - **偶尔问我（互动学习模块）**：频率分段（偶尔/适中/关闭）、暂停/主动提问、待答卡片（每个选项清晰注明影响对象与期限如「仅这首 · 7天」「多听这位歌手 · 长期」「不记录」）、手写回答实时效果预览、可选「保存并让 AI 追问」（另行确认）、「我的回答」编辑/撤销/删除清单。
   - **偏好、排除规则与 Markdown 记忆**：一行输入新增偏好、已锁定偏好清单、全局排除规则管理、只读查看应用数据目录下的 `MEMORY.md` / `PROFILE.md` / `RULES.md` 路径与原文，以及清空记录/标签/规则入口。
4. **学习记录检视器（独立 4 分段页）**：
   - 分段：**行为记录（含本次判定） · 偏好记忆 · 标签与规则 · 推荐过程**；纯离线读取本机与内存调试数据，不触发任何网络或 AI 请求。
5. **保存的歌单与听法（底部弹层）**：区分固定歌单与动态听法，支持一键运行、编辑名称、删除，以及查看失效/缺失曲目明细。

### 6.7 AI 分类与 AI 服务连接

- **AI 分类（插件激活后）**：
  - **步骤 1 · 配置页**：
    - `NeonGroupCard` 选择分类范围（本地音乐 / 本地喜欢 / 指定本地歌单）与分类维度（曲风 / 情绪 / 场景 / 语种 / 插件自定义维度），下方以轻量标签展示该维度候选分组。
    - 「AI 辅助」开关卡片：关闭时主按钮为 **「开始离线分类」**（纯本机规则试分）；开启时清晰显示当前默认 AI 模型、预计请求批次数（每批最多 24 首）、已命中会话缓存首数（可勾选「重新分析已缓存的 X 首」）与透明告知「仅发送歌名、歌手和专辑，可能产生模型费用」，未配置 AI 时直达「去连接 AI 服务」。
  - **步骤 2 · 进度页**：`NeonProgressMeter` 展示已完成批次与首数，支持 **「停止分类」** 与中断后 **「继续分类」**。
  - **步骤 3 · 分类预览与建单**：
    - 顶部横向分组胶囊（含醒目 `warning` 色调 **「待确认 (N)」**）；每首歌曲右侧提供快捷标签胶囊，点击弹出底部标签选择器一键改组；底部固定勾选栏，勾选想保存的分组后点 **「创建本地歌单 (X 个)」**，完成后直达「查看歌单」。
- **AI 服务连接（独立二级页）**：
  - 顶部当前默认服务摘要卡 + 「AI 请求明细」入口（展示历史请求时间戳、厂商、模型、Token 与成功/失败状态）。
  - 分组列表：
    - **订阅方案**：ChatGPT（系统浏览器/Custom Tabs 授权、多账号切换、刷新可用模型、用量管理）、Ollama Cloud。
    - **API Key**：OpenAI、Anthropic、Google Gemini、DeepSeek、通义千问、Kimi、智谱 GLM、豆包、OpenRouter。
    - **自定义兼容服务**：OpenAI Chat Completions 兼容端点（远程强制 HTTPS，本机 `127.0.0.1` 支持 HTTP 与免密）。
  - 点击任一服务进入单页配置表单：密钥框（安全遮蔽，地址未变时留空沿用旧密钥）、模型 ID、自定义地址；底部提供 **「保存」**、**「保存并测试」**（明示将发送短句 `Reply with OK only.`）、**「设为默认」**、**「断开连接」**（明确说明移除本机 Android Keystore 密钥，不取消远端订阅）。

### 6.8 六大平台账号、同手机保存码自动验与跨设备扫码

移动端将六大账号接入打造为最省心、零折腾的特色流程。

#### A. 账号目录与平台详情页
- 目录页列出 6 大平台（网易云音乐、QQ 音乐、酷狗音乐、汽水音乐、Apple Music、Spotify），**已连接自动置顶**；每行显示 `AccountPlatformIcon`、平台名、状态胶囊（`已连接 · 昵称` / `未连接` / `已停用` / `会话失效`）及右侧单手快捷按钮（「登录」或「管理」）。
- 平台详情页包含：平台可读与播放能力表（如实呈现歌词源独立、喜欢读写差异）、登录方式列表、启用/停用开关（停用断开访问但保留本机 Android Keystore 加密会话）、退出授权、卸载插件。

#### B. 同一部手机授权

网易云、手机 QQ、微信、酷狗和抖音扫码共用 `MobileQrLoginSheet`。在三步进度条里分别标记保存登录码、切换官方应用和返回核验。

1. 优先展示「保存二维码并打开应用」。导出高对比、带白边的 PNG。Android 10 及以上用 MediaStore 保存到「图片 → XLMusic」。较早系统由用户在系统文件选择器里指定保存位置。
2. 只唤起选中的官方 App。授权链接和二维码图片均不通过剪贴板或启动参数传递。目标应用未安装时继续显示当前二维码，保留「仅保存二维码」和跨设备选项。
3. 在官方 App 的扫一扫中从相册选择图片，按平台要求确认。回到 XLMusic 自动检查同一轮授权。用户可以关闭自动检查、手动查询或刷新失效的二维码。
4. 平台确认、本人资料核验及本机凭据写入均成功后，展示登录成功和打开曲库的入口。Android 10 及以上的平台详情页提供「清理相册中的登录码」，经确认只删除由本应用为该平台写入、仍在原位置且内容未变的原图。
5. QQ 互联 Q02 和网易云 8821 如需额外验证，使用隔离的官方页面。验证期间隐藏二维码。QQ 官网登录、手机 QQ 与微信扫码分别维护各自授权状态。

#### C. 跨设备扫码

切换到「另一台设备扫」沿用当前码并放大显示。可打开「临时提亮并保持常亮」。只调整本应用窗口，退到后台、切回同机模式、扫码成功或关闭弹层时恢复原亮度和常亮状态。

#### D. Spotify 与 Apple Music

- Spotify 通过官方授权页完成 PKCE 登录。支持设置公开 Client ID、选择 Spotify Connect 设备，也可按需授权本机媒体联动。
- Apple Music 支持通过隔离官网同步可见歌单，或连接正在运行的本机播放器。未配置开发者授权的安装包不显示可用的 MusicKit 云端登录。

### 6.9 插件中心

- 顶部 `NeonSegmentedControl` 三分段：**本地插件 · 歌词源 (`已启用/6`) · 平台账号 (`已装数量` + 连接绿点)**。
- **本地插件**：
  - 内置官方插件（XL Sense、AI 分类）与本地 `.xlplugin` 卡片，每张卡以 `NeonStatusPill` 清晰呈现：类型标签（智能推荐 / 歌曲分类 / 音乐平台 / 音源）+ **Ed25519 验签状态**（官方插件 / 可信发布者 / 已签名·未知发布者 / 未签名）。
  - 点击展开详情底部弹层：逐项解释声明的权限（如 `recommend.rank`、`library.metadata`、`ai.classify`、`audio.resolve`、`ui.extend`）、允许域名、音质偏好（标准 / 高品质 / 无损）、失败自动换源开关、按来源清理音频缓存与字节占用；移动端严格按平台真实能力展示脚本安装边界，绝不展示不可用的桌面选项。
- **歌词源 & 平台账号**：复用前述统一移动卡片与确认弹层，状态实时联动。

### 6.10 Android 系统悬浮歌词、迷你岛与媒体通知

#### A. 系统悬浮歌词与迷你岛管理页（设置 & 播放页直达）
- **顶部实时权限检测卡**：检测 `Settings.canDrawOverlays`（`SYSTEM_ALERT_WINDOW`）；未授权时展示清晰图解卡片 + 主按钮「前往系统开启悬浮窗权限」，跳回前台自动复检，未授权时避免产生“开了却没效果”的困惑。
- **实时所见即所得预览（`NeonOverlayPreview`）**：固定于顶部，实时反映迷你岛状态、悬浮歌词字号、7 种预设色、对齐方式、背景不透明度、歌曲信息与锁定提示，**杜绝假时钟装饰**。
- **Android 迷你岛（Mini Island）分区**：
  - 独立总开关；
  - 位置与形态分段：**居中挖孔胶囊** / **顶部侧边药丸** + Y 轴微调滑块（精准适配不同 Android 机型打孔屏与水滴屏）+ 「横屏/全屏视频时自动隐藏」开关；
  - 交互定义：静置态为极简黑色药丸（封面微图 + 动态音柱 + 滚动短歌词）；轻点原地弹性展开为紧凑悬浮控制卡（歌名歌手、双行歌词、上一曲/播停/下一曲、进度条），点击外部或 5 秒无操作自动收拢；长按可拖动位置。
- **Android 系统悬浮歌词分区**：
  - 独立总开关；
  - 显示内容：显示歌名和歌手、显示译文/注音；
  - **锁定穿透**：开启后悬浮窗设置 `FLAG_NOT_TOUCHABLE` 点击完全穿透至微信/浏览器/游戏；同步在系统常驻通知栏及快捷设置磁贴提供 **「解锁悬浮歌词」** 一键入口，永不死锁；
  - 外观调节：对齐（左/中/右）、7 种高对比预设色点（暖米白/纯白/琥珀黄/薄荷绿/晴空蓝/樱花粉/深海蓝）、字号滑块（`14–36 sp`）、背景不透明度滑块（`0%–100%`，低于 25% 自动增强文字柔和描边阴影以确保白底 App 上清晰可读）。

#### B. Android 系统媒体通知与切歌通知
- **常驻媒体通知（`audio_service` + `MediaStyle`）**：高清封面着色、实时可拖动系统进度条、喜欢心形、上一曲/播放暂停/下一曲、锁屏完整展示、完美响应蓝牙耳机/车机 AVRCP 与线控按键。
- **切歌提醒通知**：Android 13+ 首次开启时说明用途并请求 `POST_NOTIFICATIONS` 权限，拒绝后展示引导卡而不死循环弹窗。

### 6.11 全部设置、缓存管理、诊断日志与更新

采用 iOS 风格 `NeonGroupCard` + `NeonListRow` 单列分组结构（宽屏居中 `maxWidth: 760dp`）：

1. **外观与语言**：
   - 外观主题：行内堆叠 3 段 `NeonSegmentedControl`（浅色 / 深色 / 跟随系统）；
   - 主题色：行内堆叠 `NeonAccentPicker`（10 套 `ThemeAccent` 横向色球，点击即刻全应用流畅渐变预览）；
   - 界面语言：底部单选弹层（跟随系统 / 简体中文 / English）。
2. **启动与后台保活**：
   - 启动页面：底部单选弹层（本地音乐 / 我喜欢的 / 歌单 / 播放页）；
   - Android 后台播放保活：检测电池优化白名单状态，未豁免时提供一键跳转系统电池优化说明（替代桌面系统托盘项，解决 Android 锁屏杀后台痛点）。
3. **播放体验**：
   - 启动后自动播放（开关）；
   - 播放失败自动下一曲（开关 · 说明「连续失败 8 首后停止」）；
   - 播放/暂停淡入淡出（开关）；
   - 智能过渡（开关 + 展开 2s / 4s / 6s 分段胶囊，说明短歌自动缩短过渡）；
   - 切歌时通知（开关 + Android 通知权限检测）。
4. **歌词与系统悬浮**：
   - 悬浮歌词与迷你岛（进入管理页，右侧显示当前已启项摘要）；
   - 优先歌词源（底部单选弹层：自动匹配 + 已安装歌词源）；
   - 全局歌词时间偏移（`-2.0s` 至 `+2.0s` 精细步进 + 一键归零）；
   - 逐词高亮 / 显示歌词翻译 / 译文语言 / 显示罗马音 / 缺少中文注音时（自动识别 · 粤拼 · 普通话拼音 · 不补全）。
5. **智能与扩展**：
   - AI 服务（显示当前默认厂商或「未连接」，进入 AI 服务连接页）；
   - XL Sense 学习与隐私（进入学习开关、平台记忆与每日 AI 额度设置）。
6. **音乐资料库**：
   - 记录播放历史（开关）；
   - 为本地歌曲查找封面（开关 · 说明使用已连接服务查询歌名与歌手）。
7. **应用管理、缓存与更新**：
   - **缓存管理二级页**：清晰以 `NeonGroupCard` 列出全部 7 项真实统计（歌词匹配[含译文和罗马音]、歌词译文、歌词罗马音、封面缩略图、云端曲库页面[仅内存]、音源下载缓存、播放历史），展示精确条目数与 MB 占用，每项支持独立「清空」；底部提供「刷新用量」与红色「清空全部」（均经 `showNeonConfirmSheet` 二次确认，明确承诺保留音频文件、收藏与歌单）。
   - **诊断日志**：说明最多保留 1 MiB 自动滚动覆盖，一键导出 `XLMusic-YYYY-MM-DD.log` 调用 Android 系统分享/文件保存。
   - **开源许可**：进入完整 GPL-3.0 与第三方许可页（`qmweb-sign`、`rime-cantonese`、`python-pinyin`、`Symphonia`、`RustFFT`）。
   - **关于与更新卡片**：展示 XLMusic 版本号、更新仓库连接状态（支持公开与私有仓库）、最后检查时间、新版变更日志与 APK 大小；未配置仓库/公钥的开发版诚实提示。发现新版时仅用户显式点击 **「下载更新」** 才开始下载并展示真实进度与签名/哈希校验提示，随后引导 Android 系统安装器完成升级。

---

## 7. Neon 公共组件库接口清单与接入指南

统一导入入口：

```dart
import 'package:xl_music/src/mobile/neon.dart';
```

### 7.1 模块与导出组件总表

| 文件 | 导出类型 / 函数 | 职责与核心参数 |
| :--- | :--- | :--- |
| [`neon_tokens.dart`](../apps/xl_music/lib/src/mobile/neon_tokens.dart) | `neonMobileTheme(brightness, accent)` | 在 `musicTheme` 之上装配 `NeonTokens`、移动端按钮最小触控尺寸、底弹层主题与 `NeonPageTransitionsBuilder` |
| | `NeonTokens` / `context.neon` | 移动端昼夜语义色板（自动从 `MusicPalette` 派生，零耦合接入） |
| | `NeonLayoutMetrics` / `context.neonMetrics` | 视口分级（`compact`/`standard`/`expanded`）、`isLandscape`、`useSideRail`、`isLargeText`、`pagePadding`、`gridColumns`、`dockHeight`、`miniPlayerHeight` |
| | `NeonSpacing` / `NeonRadius` / `NeonTypography` | 4dp 间距尺、统一圆角与双语排版（含等宽数字 `tabular` 与歌词三层样式） |
| [`neon_motion.dart`](../apps/xl_music/lib/src/mobile/neon_motion.dart) | `NeonMotion` / `NeonHaptics` | 全局动效时长、曲线、弹簧参数、`reduced(context)` 检测与三档触觉反馈 |
| | `NeonPress` | 触控弹簧按压容器（`pressedScale`、`onTap`、`onLongPress`、`haptic`、`selected`、`semanticsLabel`） |
| | `NeonFadeSlide` / `NeonStagger` | 可中断页签切换（退场页立即屏蔽点击/焦点/读屏）与前 6 项入场缓现 |
| | `NeonAmbientBackdrop` | 120Hz 零模糊双极径向环境光晕（`primary`、`secondary`、`intensity`） |
| | `NeonFrostedSurface` | 自适应磨砂玻璃容器（减少动态时自动降级高对比不透明 `chromeSolid`） |
| | `NeonPlayPauseButton` / `NeonEqBars` | 圆形⇄圆角方形形变播停主按钮；绑定 `ValueListenable<Duration>` 的零 Ticker 三柱 EQ |
| | `NeonPageTransitionsBuilder` / `NeonDragToDismiss` | 类 iOS 视差右滑转场；全屏播放页下拉跟手关闭容器（圆角+缩放阻尼） |
| [`neon_navigation.dart`](../apps/xl_music/lib/src/mobile/neon_navigation.dart) | `NeonAppScaffold` / `NeonDockInset` | 顶层自适应壳层：竖屏悬浮底栏+迷你栏、横屏自动切 `NeonSideRail`，通过 `NeonDockInset.of(context)` 发布精确底部留白 |
| | `NeonNavItem` / `NeonBottomDock` / `NeonSideRail` | 3–5 席磨砂底栏（滑动胶囊、角标/红点、`onReselect`）与横屏左侧窄轨 |
| | `NeonMiniPlayer` / `NeonMiniPlayerData` / `NeonDockStack` | 解耦悬浮迷你播放栏：点击/上滑展开播放页、左右滑切上下曲（阻尼+触觉）、`ValueListenable<double>` 零重建进度细线 |
| [`neon_primitives.dart`](../apps/xl_music/lib/src/mobile/neon_primitives.dart) | `NeonSliverHeader` / `NeonPageHeader` / `NeonSectionHeader` | 折叠大标题磨砂顶栏、子页头与分区标题 |
| | `NeonGroupCard` / `NeonListRow` | iOS 分组卡片（自动缩进发丝线）与通用设置/账号行（支持 `stackedBottom` 堆叠控件） |
| | `NeonSegmentedControl<T>` / `NeonSegment<T>` | 弹簧滑动分段胶囊（RTL 安全、宽文/大字体自动切横滑） |
| | `NeonFilterChipBar<T>` / `NeonChipItem<T>` / `NeonChip` | 平台/分类/快捷词横向筛选胶囊条 |
| | `NeonSearchField` | 拇指友好搜索框（清除按钮、内置加载态、防溢出） |
| | `NeonPillButton` / `NeonIconPill` / `NeonStatusPill` | 5 态胶囊按钮、42dp 图标键、5 态诚实语义徽章 |
| | `NeonEmptyState` | 优雅实用空状态（主/次动作按钮、低高度横屏可滚） |
| | `NeonArtwork` / `NeonTrackTile` / `NeonSwipeActionTile` | 封面容器（支持 `TrackArt`/自定义图/`RecordArt` 兜底+角标）、66dp 高性能曲目行、右滑/左滑快捷操作包装 |
| | `NeonHorizontalShelf` / `NeonShelfCard` | 横向推荐/最近播放/专辑卡片架 |
| [`neon_sheets.dart`](../apps/xl_music/lib/src/mobile/neon_sheets.dart) | `showNeonSheet<T>` / `NeonSheetGrabber` / `NeonSheetHeader` | 标准圆角拖拽底部弹层（自动安全区、键盘顶起、宽屏限宽 `560dp`） |
| | `showNeonActionSheet` / `NeonActionSheet` / `NeonActionItem` | 单手上下文歌曲/歌单菜单弹层（支持顶部预览卡） |
| | `showNeonConfirmSheet` | 移动端确认与隐私同意弹层（域名清单/AI 发送范围/危险清空） |
| | `NeonScrubber` | 触摸自动加粗（4.2→8.5dp）展开式进度条（`ValueListenable<Duration>` + 缓冲轨 + 无障碍步进） |
| | `NeonBanner` / `showNeonToast` | 自动读取 `NeonDockInset` 的悬浮玻璃轻提示（永不遮挡迷你播放栏） |
| [`neon_player_kit.dart`](../apps/xl_music/lib/src/mobile/neon_player_kit.dart) | `NeonArtworkStage` | 播放页大封面舞台（暂停 `0.88x` / 播放 `1.0x` 柔光缩放 + 左右滑切歌） |
| | `NeonLyricLineTile` | 移动端三层歌词行（上注音 / 中原文或注入 `WordLyricText` / 下译文 + 浏览时间戳） |
| | `NeonQrCard` / `NeonQrStep` / `NeonQrPhase` | Android 同手机保存码自动验 + 跨设备扫码卡片 |
| | `NeonProgressMeter` | XL Sense 准备度、Token 额度、声音分析与缓存占用进度条 |
| | `NeonAccentPicker` | 10 套 `ThemeAccent` 横向圆球选择器 |
| | `NeonOverlayPreview` | Android 系统悬浮歌词与迷你岛所见即所得预览卡 |

### 7.2 接入真实数据示例

#### 示例 1：在 `MaterialApp` 挂载移动主题与根壳 `NeonAppScaffold`

```dart
// 1. 移动端主题挂载（无缝兼容现有 MusicPalette 与 10 套 ThemeAccent）
MaterialApp(
  theme: neonMobileTheme(Brightness.light, preferences.accent),
  darkTheme: neonMobileTheme(Brightness.dark, preferences.accent),
  themeMode: appearance.value,
  home: MobileMusicShell(...),
);

// 2. 根壳组装悬浮迷你播放栏 + 动态 4~5 席底栏
NeonAppScaffold(
  selectedIndex: tabIndex,
  onSelectNav: (i) => setState(() => tabIndex = i),
  onReselectNav: _handleReselect, // 例如再次点「搜索」聚焦输入框
  ambientPrimary: currentTrackPalette?.glow,
  ambientSecondary: currentTrackPalette?.primary,
  navItems: [
    NeonNavItem(
      id: 'home',
      label: tr(context, '主页', 'Home'),
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
    ),
    NeonNavItem(
      id: 'library',
      label: tr(context, '曲库', 'Library'),
      icon: Icons.library_music_outlined,
      activeIcon: Icons.library_music_rounded,
    ),
    if (senseEnabled)
      const NeonNavItem(
        id: 'sense',
        label: 'Sense',
        icon: Icons.graphic_eq_rounded,
        activeIcon: Icons.auto_awesome_rounded,
      ),
    NeonNavItem(
      id: 'search',
      label: tr(context, '搜索', 'Search'),
      icon: Icons.search_rounded,
      activeIcon: Icons.search_rounded,
    ),
    NeonNavItem(
      id: 'hub',
      label: tr(context, '我的', 'More'),
      icon: Icons.grid_view_outlined,
      activeIcon: Icons.grid_view_rounded,
      showDot: hasUpdateAvailable,
    ),
  ],
  miniPlayer: currentTrack == null
      ? null
      : NeonMiniPlayer(
          data: NeonMiniPlayerData(
            trackKey: currentTrack.path,
            title: currentTrack.title,
            subtitle: liveLyricOrArtist,
            playing: deck.playing,
            artwork: TrackArt(track: currentTrack, size: 44, showBadge: false),
            artworkSeed: currentTrack.title.hashCode,
            progress: normalizedProgressNotifier, // ValueListenable<double>
            accentColor: currentTrackPalette?.primary,
            hasPrevious: deck.queue.length > 1,
            hasNext: deck.queue.length > 1,
          ),
          onExpand: _openNowPlayingSheet,
          onTogglePlay: deck.toggle,
          onPrevious: () => deck.step(-1),
          onNext: () => deck.step(1),
          onOpenQueue: _openQueueSheet,
        ),
  body: NeonFadeSlide(
    child: KeyedSubtree(key: ValueKey(tabIndex), child: currentPage),
  ),
);
```

#### 示例 2：任意滚动页面获取底部安全留白

```dart
CustomScrollView(
  slivers: [
    NeonSliverHeader(
      title: tr(context, '曲库', 'Library'),
      actions: [
        NeonIconPill(icon: Icons.add_rounded, onPressed: _importMusic),
      ],
    ),
    SliverPadding(
      padding: EdgeInsets.fromLTRB(
        context.neonMetrics.pagePadding,
        8,
        context.neonMetrics.pagePadding,
        NeonDockInset.of(context) + 16, // 自动避让悬浮迷你栏+底栏
      ),
      sliver: SliverList.builder(
        itemCount: tracks.length,
        itemBuilder: (context, index) => NeonTrackTile(
          title: tracks[index].title,
          subtitle: tracks[index].artist,
          artwork: TrackArt(track: tracks[index], size: 48, showBadge: false),
          artworkSeed: tracks[index].path.hashCode,
          isCurrent: deck.current?.path == tracks[index].path,
          isPlaying: deck.playing,
          position: deck.position,
          isFavorite: store.isFavorite(tracks[index]),
          onToggleFavorite: () => store.toggleFavorite(tracks[index]),
          onMore: () => _openTrackActions(tracks[index]),
          onTap: () => deck.openQueue(tracks, index),
        ),
      ),
    ),
  ],
);
```

#### 示例 3：全屏歌词行直接复用既有逐词 `WordLyricText`

```dart
NeonLyricLineTile(
  active: isCurrent,
  past: index < activeIndex,
  compact: context.neonMetrics.isCompact,
  readingText: showReading ? readingForLine : null,
  translationText: showTranslation ? line.translation : null,
  timestampText: userBrowsing ? clockText(Duration(milliseconds: line.timeMs)) : null,
  primaryText: useWordSweep ? null : line.text,
  primaryChild: useWordSweep
      ? WordLyricText(
          line: line,
          deck: deck,
          highlight: context.neon.ink,
          baseColor: context.neon.ink.withValues(alpha: .36),
          offsetMs: lyrics.offsetMs,
        )
      : null,
  onTap: () => deck.seek(Duration(milliseconds: line.timeMs)),
);
```

#### 示例 4  同机与跨设备扫码

在确认启用平台后，使用共用弹层管理取码、切换方式、后台返回及取消。平台详情页在弹层返回后更新本机登录图片的清理入口。

```dart
final signedIn = await showMobileQrLoginSheet(
  context,
  controller: accounts,
  platform: platform,
  initialAutoCheckOnResume: true,
);
```

---

## 8. 移动端全界面设计终审、最终决策与遗留约束

### 8.1 全界面终审结论

按移动端核心使用路径逐项核对视觉层次、双语排版、深浅色对比、窄屏/大字体弹性、手势动效与长列表性能：

| 模块 | 审查结论 | 处理决策 |
| :--- | :--- | :--- |
| **曲库（本地·喜欢·歌单·专辑·歌手·历史）** | 整体层次清晰，大屏左侧窄轨与悬浮迷你栏协调；本地页横向动作条在页边距内裁切略显生硬；智能歌单维护页本机曲目误用桌面电脑图标、问题原因与替代版本合并单胶囊在窄屏/英文下易截断。 | 保留曲库主体与虚拟列表结构；将本地动作条改为全宽无硬裁切横滑；歌单维护改用移动端本机设备徽标、拆分语义胶囊并改用自适应换行按钮组。 |
| **全局搜索** | 搜索栏、分段切换与分页/跨源筛选逻辑完整；空搜索态「最近搜索 → 清空」误带 `>` 导航箭头、与「搜索范围」间距偏紧；结果页「播放全部」、失败重试行与空结果态缺少统一卡片层级。 | 移除「清空」右侧导航箭头并拉大区块留白；为平台范围行补齐状态与点按聚焦；统一「播放全部」、失败提示、子级返回头与空结果组件。 |
| **XL Sense** | 模式切换、输入卡、快捷场景、进度卡与推荐理由胶囊清晰完整，长列表首屏缓现已限前 6 项不拖慢滚动；快捷胶囊与结果标题区节奏略紧。 | 保留全部推荐与记忆子页结构，微调结果区顶部留白以拉开输入与结果层级。 |
| **插件中心与 AI 服务 / AI 分类** | 顶栏在浅色模式下与画布产生白色断层，且宽屏/平板未约束最大阅读宽度；插件卡非平台图标缺少圆角底衬与下方操作行不齐；未连接 ChatGPT 页面说明过少；部分加载态未适配减少动态效果。 | 统一 `canvas` 融合顶栏（零滚动阴影）与 `maxContentWidth` 宽屏居中；补齐插件图标软底衬、分组标题间距、ChatGPT 隐私页脚、错误高亮容器与减少动态效果回退。 |
| **我的（更多）与全部设置** | 浅色画廊纸白与深色 OLED 分组卡片、主题色球、悬浮歌词预览、缓存 7 项拆分与预测返回手势过渡均已达到发布标准。 | 保持现有实现不做无谓改动。 |
| **六大平台详情与本机媒体联动** | 能力范围徽章与真实会话一致；Apple Music / Spotify 本机媒体联动卡片缺少直达官方应用播歌的显式动作，且长标题在窄屏放大字号下存在横向挤压风险。 | 接入「打开 Apple Music / Spotify」显式动作（详见 8.2）；修复卡片标题换行并完善已联动待播态。 |
| **同机/跨设备二维码流程** | 三步进度、隐私边界说明、同机保存与跨设备提亮常亮及自动复原逻辑完备，小屏与深色模式可读性稳定。 | 保持既有安全与交互契约。 |
| **沉浸播放页与播放队列** | 竖屏封面/歌词双面切换、逐词扫亮与千首级虚拟队列滚动流畅；平板/高分屏左右分栏时左侧封面偏小且上下留白失衡、右侧歌词工具条偏左靠边；竖屏下拉收起中途出现上方纯色空白遮挡底层页面。 | 直接优化分栏封面尺度、垂直居中节奏与歌词工具条居中对齐；播放页下拉收起路由与手势方案见 8.3。 |

### 8.2 本机播放器联动「打开官方应用」交互决策

针对 Apple Music 与 Spotify 的 Android 本机媒体联动卡片（`_LocalMediaLinkageCard`），确立以下交互原则：

1. **显式触发、零侵入**：仅在用户主动点击「打开 Apple Music / Open Apple Music」或「打开 Spotify / Open Spotify」时调用 `MobileAccountBridge.openPlayerApp(platform)`；绝不自动拉起外部应用，也不连带申请通知读取权限或擅自修改连接状态。
2. **全状态一致可达**：
   - 未连接态：与「连接本机」清晰成组，配合简洁引导语提示先去官方应用播歌再回来连接；
   - 已联动待播态（媒体会话暂未收到曲目）：以主次分明的动作行优先提供「打开官方应用」，同时保留「重新连接」与「断开本机联动」；
   - 已联动播放中：与「查看本机歌单（若有）」「断开本机联动」并列，方便随时回官方应用选歌切单；
   - 云端已连接态：仍提供独立次级入口打开本机应用，不干扰云端会话。
3. **缺装反馈**：当系统未找到对应官方应用（返回 `false`）时，仅弹出本地化 `warning` 级悬浮 Toast 提示先安装官方应用，保持原有 `MobilePlayerUpdates` 生命周期、断开逻辑与会话能力标记不变。

### 8.3 播放页下拉收起露出底层页面与手势物理决策

针对播放页下拉中途出现顶部纯色空白、遮挡主页/曲库的问题，最终设计与工程实现决策如下：

1. **透明路由外层与实体圆角内层（消除空白）**
   - 根因：全屏路由默认 `opaque: true` 会在转场结束后停止绘制底层页面，且播放页外层 `Scaffold` 绘制的纯色画布位于位移变换之外，下拉时直接挡住上一层。
   - **视觉分层**：播放页外层容器保持完全透明（`backgroundColor: Colors.transparent`），将实色画布 `t.canvas` 与环境光晕 `NeonAmbientBackdrop` 严格约束在随手指平移和圆角形变的播放卡片内部；在卡片下方铺设随拖拽进度线性淡出的遮罩层（浅色黑底 `0.26 → 0.0`、深色黑底 `0.52 → 0.0`）。
   - **深色 OLED 边界清晰度**：当卡片开始下滑且顶角浮现圆角（`0 → 26dp`）时，为卡片顶边叠加 `0.8dp` 极细微光描边（`t.chromeHairline`）与柔和顶投影，避免深色纯黑播放页与深色纯黑底层融成一片。
   - **底层轻景深（可选）**：仅在转场与下拉期间，底层路由可做克制的 `0.965 ↔ 1.0` 缩放以增强空间层叠感；若触发高光栅负载降级则省略底层缩放，仅保留遮罩淡出。
2. **单一进度源的跟手位移、收起与回弹**
   - **消除双动画跳变**：下拉手势不另起独立位移控制器叠在路由 `SlideTransition` 之上，而是直接驱动播放页路由的转场进度 `progress = 1.0 - (dy / viewportHeight)`（与预测返回一致的用户手势接管模式），确保松手瞬间从当前手指位置无缝续播。
   - **跟手形变**：垂直位移 1:1 跟手；顶部圆角在下拉前 `22%` 行程内平滑由 `0dp` 增至 `26dp`；卡片缩放极克制（`1.0 → 0.975`，锚点 `Alignment.topCenter`），保持大屏沉浸感。
   - **收起与回弹物理**：
     - 触发收起阈值：下拉距离 `≥ 112dp`（或屏高 `18%`，取较小值）**或**向下松手速度 `vy ≥ 680 px/s`；首次越过距离阈值触发一次 `NeonHaptics.selection` 轻触觉（回拉不重复震动）。
     - 确认收起：继承松手瞬时速度从当前进度顺滑滑出至 `0.0`（时长收敛在 `180–280ms`，`Curves.easeOutCubic` 或速度匹配弹簧），绝不重新从顶部播放退场动画。
     - 取消回弹：未达阈值释放时，以 `NeonMotion.sheetSpring`（`stiffness: 340, damping: 32`）从当前位置回弹至 `1.0`，顶角平滑归 `0dp`、遮罩恢复不透明。
   - **手势防冲突**：进度条拖动（`_scrubbing`）期间锁定下拉；封面页空白区与顶部拖拽条响应下拉，横滑翻页按首帧主轴方向锁定；歌词页仅在顶部拖拽条或歌词列表已滚动到顶部（`pixels <= 0`）继续下拉时接管。
3. **减少动态效果降级**
   - 当系统启用「减少动态效果」时，关闭卡片圆角形变、缩放、弹簧回弹与底层景深缩放；点击收起键或系统返回键以 `120ms` 轻淡出关闭；若用户仍主动下拉顶栏，越过阈值给一次触觉确认并在松手后直接 `120ms` 淡出收起，兼顾手势直觉与无眩晕体验。
4. **全屏静止态性能护栏**
   - 仅在播放页展开、收起及交互拖拽期间（`route.animation.value < 1.0` 或手势进行中）合成底层页面；全屏静止播放态（`value == 1.0` 且无手势）应让底层页面免于重绘与双重光栅化（通过动态不透明切换或底层离屏隔离实现），且拖拽全程严禁叠加实时 `BackdropFilter` 模糊，仅驱动合成层 `Transform` / `Opacity` / 单层 `ClipRRect`。

### 8.4 遗留约束与跨模块边界

- **播放页合成与回归验证**　已按 8.3 实现交互时露出底页、全屏静止时隔离底页的路由。测试覆盖下拉收起、取消回弹、歌词滚到顶部后的手势交接和减少动态效果。签名包在 Android 16 模拟器上测量播放页与队列的进出动画，手势滚动可按[帧间隔复测说明](android.md#模拟器检查)复现。
- **公共组件层边界**：现有 Neon 公共原语（含分段控件横滑溢出提示、导航胶囊与全局转场曲线）保持接口稳定；如后续需要为横向超长分段条补充边缘渐隐提示，可在基础原语层统一演进，避免页面层各自叠加遮罩造成额外离屏合成层。
- **主页、品牌封面与系统图标**：主页工作台卡片细节、默认封面生成与 Android 启动图标独立演进，只需继续遵循本文档的 `NeonTokens`、昼夜对比与安全区留白规范即可保持整体一致。

### 8.5 全局搜索新增「歌单」检索设计与交互决策

在不拆分跨端搜索内核的前提下，为 XLMusic Android 扩展歌单检索，并与桌面端共用 `_SearchSession`（320ms 防抖、`AccountOperation` 取消、账号会话修订检查与分页游标）：

1. **共用入口与分段架构**
   - **移动端一级分段**：`MobileSearchPage` 顶部分段扩展为 4 席——**`歌曲 · 歌手 · 专辑 · 歌单` / `Songs · Artists · Albums · Playlists`**；进入歌手作品钻取态（`artist != null`）时仍收敛为 **`歌曲 · 专辑`**，不展示歌手与歌单分段。
   - **共用搜索模型**：与现有桌面搜索共用 `global_music_search.dart` 的 `_SearchSession`、搜索历史（`CollectionStore.searchHistory`）及 `MusicSearchRequest` 入口；搜索框占位文案统一扩展为 `歌曲、歌手、专辑或歌单` / `Songs, artists, albums or playlists`。桌面端在非歌手钻取态可共用同一歌单检索种类，但两端各自渲染平台原生结果行。
   - **空搜索态范围提示**：「搜索范围」分组卡在「歌单」分段下诚实反映各源能力——本地行展示本地歌单数，各已连接平台按是否支持在线歌单搜索分别标注 `在线 / Online` 或 `仅搜索已载入的内容 / Loaded items only`。

2. **结果呈现与复用组件（`MobileSearchPlaylistTile`）**
   - 歌单搜索结果采用单列信息卡列表而非双列网格，兼顾搜索框、四段胶囊、来源筛选条与中英文长歌单名快速扫读；顶部**不展示**歌曲模式下的「播放全部」汇总卡，避免误将多个独立歌单拼入队列。
   - 独立可复用组件落点：[`apps/xl_music/lib/src/mobile/search_playlist_tile.dart`](../apps/xl_music/lib/src/mobile/search_playlist_tile.dart)（`MobileSearchPlaylistTile`），直接复用 `NeonTokens`、`NeonTypography`、`NeonRadius`、`NeonMotion` 与 `NeonPress`，严禁模拟数据：
     - **左侧封面**：默认 `56dp`（与 `CloudPlaylistArt`、`PlaylistCollageArt` 默认尺寸对齐，避免二次缩放裁切或留白），圆角与既有封面曲率一致。
     - **中部文案**：主标题常规最多 2 行、副标题最多 2 行（如 `创建者/摘要 · N 首 · 平台名` 或 `本地歌单 · N 首`，数字采用 `tabularFigures` 防跳动），可选补充状态徽章。
     - **双操作分离**：主点击区域（封面+标题/副标+宽屏右箭头）进入歌单详情（`onTap`）；右侧可选独立 `44×44 dp` 柔底播放按钮（`onPlay`）直接起播，互不穿透触发。对仅浏览/人工官网快照或空歌单隐藏播放键（`onPlay: null`）。

3. **来源筛选**
   - 复用顶部横向 `NeonFilterChipBar`（`全部 / All`、本地、各已连接平台与 `AccountPlatformIcon`），单源角标诚实标注状态：`…`（加载中）、`!`（失败）、`已载入 / Loaded`（不支持在线歌单搜索，仅匹配本地或已载入的个人/推荐歌单）。
   - 切换来源筛选仅过滤展示列表，不丢弃已加载分页；切换顶部四段（如歌曲⇄歌单）时重置来源筛选并立即触发查询，避免跨模式能力差异造成误判空屏。

4. **加载与局部播放等待**
   - **检索加载**：沿用 `NeonSearchField(loading: _busy)`；多源并发流式回填，本地歌单即时可见，在线平台按页回填；滚动距底 `< 280dp` 自动续载下一页，触达自动轮次上限或需手动续载时尾部提供 `NeonPillButton(tone: NeonButtonTone.tonal)`「加载更多 / Load more」。首屏仍在 `_busy` 且尚无可见歌单时仅展示轻量等待提示，不绘制虚假骨架屏，也不误报无结果。
   - **局部播放等待**：点击某行播放按钮加载该歌单的曲目并起播时，通过 `MobileSearchPlaylistTile(busy: true)` 仅在该行原位切换等待态（`CircularProgressIndicator`），固定按钮宽高零跳动并锁定该行防连点；同时不阻塞滚动、不阻塞点击进入其他歌单详情，新发起的播放请求自动取消前次未完成起播。

5. **失败与空态**
   - **单源搜索失败**：在结果顶部按源渲染 `t.dangerSoft` 紧凑重试卡（`cloud_off_rounded` + `refresh_rounded`），并在来源胶囊标 `!`，绝不清空其他成功来源的歌单结果。
   - **单行播放失败**：复位该行 `busy = false`，通过 `showNeonToast(..., tone: NeonNoticeTone.danger)` 展示清洗后的原因，不弹窗打断。
   - **空结果**：仅在 `!_busy` 且过滤后为空时展示 `NeonEmptyState`（`没有找到匹配的歌单 / No playlists found`）；若处于单源筛选，可提示切换「全部来源」或更换关键词。

6. **详情与返回**
   - 点击歌单行前先 `focus.unfocus()` 收起输入法，复用移动端既有 `MobileLocalPlaylistDetailView` / `MobileCloudPlaylistDetailView` 展示歌单曲目、下拉刷新、分页续载、播放全部、少播重复与检查歌单（避免跳去曲库 Tab 冲掉曲库停留现场）。
   - **返回现场恢复**：在搜索会话栈或子路由内维护歌单详情，顶栏返回键与 Android 系统返回手势（含 `MobileSearchPageState.back()`）均精确退回歌单搜索列表，完整保留关键词、`playlists` 分段、来源筛选、已加载分页与 `PageStorageBucket` 滚动位置；若详情期间对应平台登出或停用，自动安全退出无效详情。

7. **英文、小屏与无障碍适配**
   - **四段胶囊**：英文 `Songs · Artists · Albums · Playlists` 在窄屏或大字号下由 `NeonSegmentedControl` 自动测宽切为横滑。分段和来源筛选在返回、改字号、切换语言或宽度变化时让当前选项完整可见。手动横滑不回弹，纵向列表保持原位。英文曲目计数使用 `englishCount(n, 'track')`。
   - **窄屏与大字弹性**：`MobileSearchPlaylistTile` 基于 `LayoutBuilder` + `textScalerOf` 自适应——窄屏且含播放键时自动隐藏纯装饰右箭头释放标题宽度；在超窄容器（`innerWidth < 256dp`）或大字体（`textScale >= 1.35` 且窄屏，或 `textScale >= 1.65`）下，主标题与副标题放宽至最多 3 行并占满全宽，独立播放按钮自动折行至下方呈 `minHeight: 44dp` 的带文案胶囊（显示「播放歌单 / Play playlist」，完整 `playLabel` 用于辅助功能和长按提示），杜绝窄屏大字溢出或单字竖排。
   - **读屏与触控**：行高 `>= 72dp`，独立播放按钮热区 `>= 44×44 dp`；主详情区（`MergeSemantics` 汇总标题、副标与可选徽章，排除纯装饰封面与箭头）与独立播放按钮分为两个独立 `Semantics(container: true, button: true)` 节点，`busy` 态禁用播放按钮并开启 `liveRegion` 播报等待状态。

8. **动效设计决策**
   - 遵循 120Hz 合成层原则与既有 `NeonMotion` 时长体系：四段高亮滑动沿用 `NeonMotion.control`（`240ms`, `emphasized`）；主点击区采用 `NeonPress(pressedScale: 0.985, haptic: selection)`，独立播放按钮采用 `NeonPress(pressedScale: 0.90, haptic: light)`，两块互不嵌套以避免点击播放带动整行微缩。
   - `busy` 态背景高亮与图标切换采用 `NeonMotion.quick`（`160ms`）原位淡切，不触发高度/宽度重排；详情进出沿用 `NeonFadeSlide` / `NeonPageTransitionsBuilder` 预测返回。
   - **减少动态效果降级**：`NeonMotion.reduced(context)` 开启时，所有容器过渡与切换归零时长（`Duration.zero`），按压取消缩放仅留 `60ms` 轻透明反馈，局部等待态由转圈 `CircularProgressIndicator` 降级为静态 `Icons.hourglass_top_rounded`。
