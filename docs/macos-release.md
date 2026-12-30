# XLMusic macOS 发布流程

## 0.6.0 音乐记忆与桌面更新

构建 `0.6.0+20`，通用包 `XLMusic-0.6.0-20-macos-universal.zip`。校验内置 XL Sense 和分类插件，公证后装订票据，再生成签名更新清单。详见[本版说明](releases/0.6.0.md)。

## 0.5.1 应用内更新基线

历史构建为 `0.5.1+19`。首次从旧版升级需要安装已签名的 `XLMusic-0.5.1-19-macos-universal.zip` 中的应用。以后的版本通过公开 GitHub Releases 分发，播放器会验证清单与安装包签名。详见[公开发布与安装](releases.md)和[本版说明](releases/0.5.1.md)。

## 0.4.4 瓷白 XL 唱片图标

历史构建为 `0.4.4+17`，通用安装包为 `XLMusic-0.4.4-17-macos-universal.dmg`。旧应用按其实际版本备份。各平台应用图标及应用内品牌标记使用同一张确认稿。

本版带有 0.4.3 的白底天蓝和纯黑配色、固定唱片区、播放队列浮层，以及网易云 `yyaac` 播放地址兼容修复。

## 0.4.2 搜索、队列与全屏播放

`0.4.2+15` 的升级基线为 `0.4.1+14`。安装包为 `XLMusic-0.4.2-15-macos-universal.dmg`，覆盖安装备份为 `XLMusic-0.4.1-14.zip`。

- 点击搜索结果把该曲插入当前曲目之后并立即播放。继续加载会追加结果并保留滚动位置。搜索结果的「播放全部」按显示顺序播放前 200 首可在应用内播放的歌曲。
- 本地音乐内切换全部歌曲、专辑与歌手。队列显示平台可提供的专辑和时长。
- 点击播放栏曲目信息打开全屏播放页。顶部按钮或向下拖动可返回。歌词候选按有效匹配分自动选用，候选列表按需辨认逐词和逐行格式。

## 0.4.1 歌单、搜索与收藏

`0.4.1+14` 在来源筛选、歌曲来源标记、云端歌单页和账号入口使用两家服务的 macOS 应用图标。图标随安装包内置。升级基线为 `0.4.0+13`。 [网易云音乐 Mac App Store](https://apps.apple.com/cn/app/id944848654) · [QQ 音乐 Mac App Store](https://apps.apple.com/cn/app/id595615424)

- 歌单默认合并本地与已连接平台。侧栏顶部固定「搜索歌曲与歌手」，窄窗保留底栏搜索入口。
- 平台歌手搜索使用可校验的头像。歌手库依次读取曲目目录内的 `artist` 图片、曲目封面和姓名首字。
- 播放页和播放栏的收藏写入无需等喜欢列表翻完。QQ 通过本人目录写入，网易云通过本人喜欢歌单写入。仅在平台确认后更新收藏状态。
- 通用 DMG 为 `XLMusic-0.4.1-14-macos-universal.dmg`，覆盖安装备份为 `XLMusic-0.4.0-13.zip`。

## 0.4.0 曲库与播放更新

`0.4.0+13` 的升级基线为 `0.3.5+12`。通用 DMG 文件名为 `XLMusic-0.4.0-13-macos-universal.dmg`，安装备份为 `XLMusic-0.3.5-12.zip`。使用下文的构建、校验和安装脚本，采用本版文件名与构建号。旧版验收记录附在下文。

- 「我喜欢的」默认合并已连接来源与本地，按来源图标可切换。应用内播放全部按列表循环，当前可混排本地、QQ 音乐与网易云音乐。
- 全局搜索聚合本地、QQ 音乐、网易云音乐、Spotify 和 Apple Music。其他来源匹配已加载的曲库条目。授权范围和平台当前可用性会影响返回结果。
- 最近播放保存应用内实际播放推进的本地及第三方曲目，云端记录按已核验账号隔离。播放页的收藏操作发送到当前曲目所属的账号。
- 验收覆盖 640×460 与 1100×740、白天和夜间配色、列表来源提示、键盘操作、混合队列和最近播放。真实账号的收藏写入在用户实际点击时执行。

## 0.3.5 发布记录

0.3.5+12 从 0.3.4+11 升级，修复网易云音乐取播放地址时缺少 macOS 平台信息引起的播放故障。 [0.3.5 本机验收](#本机候选版验收) · [账号使用说明](accounts.md)

## 本地构建与验包

准备好项目所用的 Flutter 与 Xcode，并确保 Rust 已安装 `aarch64-apple-darwin` 和 `x86_64-apple-darwin` 两个目标。macOS 包的版本号 `0.3.5` 和构建号 `12` 取自应用的 `pubspec.yaml`。在仓库根目录执行以下命令，或将打包命令的输入改为隔离构建产出的 `XLMusic.app`。

```bash
./scripts/xl build macos --release
./scripts/package-macos.sh \
  apps/xl_music/build/macos/Build/Products/Release/XLMusic.app \
  dist/macos
./scripts/verify-macos.sh dist/macos/XLMusic-0.3.5-12-macos-universal.dmg
(cd dist/macos && shasum -a 256 -c XLMusic-0.3.5-12-macos-universal.dmg.sha256)
```

本机 Release 构建会使用钥匙串中唯一的 `Developer ID Application` 身份。存在多个身份时，使用 `XLMUSIC_MACOS_SIGNING_IDENTITY` 指定固定的证书指纹。重复使用同一身份和应用标识可让钥匙串在覆盖安装后继续识别 XLMusic。从 ad hoc 签名首次切换时，macOS 可能要求重新授权。 [Apple 代码签名要求](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

`build_worker.sh` 随 Runner 构建。它按 Xcode 的 `ARCHS` 构建 Rust 音源进程 `xl-source-worker` 和 Swift 桌面歌词进程 `xl-lyrics-desktop`，并在合并架构后用 Runner 的签名身份和 `Worker.entitlements` 签名。Swift 编译使用 Runner 的 macOS SDK 和最低部署版本。单架构 Debug 构建跟随 Xcode 设置，发布包要求 `arm64` 和 `x86_64`。两个子进程各自带有沙盒和沙盒继承权限。[Apple 沙盒辅助工具指南](https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app)

`package-macos.sh <XLMusic.app> <输出目录>` 接收已构建且已签名的 Release 包。本地模式接受有效的 ad hoc 签名。脚本在输出目录下创建独立临时目录，将应用和指向 `/Applications` 的链接写入 `UDZO` 压缩镜像，再以只读且禁止 Finder 浏览和自动打开的方式挂载复验。验证、卸载和计算校验和完成后，脚本发布 DMG 及同名 `.sha256` 并打印两个路径。输出文件系统需支持硬链接。已有同名文件会让命令失败，脚本会清理本次临时文件及尚未发布完成的输出。

`verify-macos.sh` 接收单个 `.app` 或 `.dmg`。它核对 `pubspec.yaml` 中的版本和构建号、bundle ID、主程序和两个辅助程序的通用架构、包内可执行 Mach-O 和动态库的架构、嵌套代码签名、两种架构的 Release 和 Worker entitlements，以及曲库、缓存、插件、偏好等已知运行数据路径。验包成功返回 `版本+构建号`。对 DMG 还会验证镜像与卷根目录内容。两条脚本命令都可在后台执行。

依赖已缓存时，在 `apps/xl_music` 运行 `flutter --no-version-check --suppress-analytics test --no-pub test/updates_test.dart`，离线核对更新模块和应用清单的版本，并使用模拟 HTTP 响应复查更新逻辑。

## 本地安装与升级

在已配置 Xcode 或 Command Line Tools 的 Mac 上，从仓库根目录调用 `install-macos.sh <XLMusic.app 绝对路径> <安装目录绝对路径> [备份目录绝对路径]`。开发版覆盖安装只需前两个参数。安装目录和指定的备份目录须已存在，当前用户须有相应的读写权限。路径使用实际目录，避免符号链接和 `..`。以下示例为带备份的升级验收，将 `/Applications/XLMusic.app` 中的 0.3.4+11 升级到 0.3.5+12。安装前从已安装应用的 `Info.plist` 核对 `CFBundleShortVersionString` 为 `0.3.4`、`CFBundleVersion` 为 `11`。用户目录下安装的副本可将 `/Applications` 换成 `"$HOME/Applications"`。

```bash
mkdir -p dist/macos/backups
./scripts/install-macos.sh \
  "$PWD/apps/xl_music/build/macos/Build/Products/Release/XLMusic.app" \
  /Applications \
  "$PWD/dist/macos/backups" &&
./scripts/verify-macos.sh /Applications/XLMusic.app &&
test -f "$PWD/dist/macos/backups/XLMusic-0.3.4-11.zip"
```

本版验包和安装后校验均应返回 `0.3.5+12`。将实际结果和验收范围写入 `dist/macos/verification-0.3.5/verification.txt`。

脚本先用 `verify-macos.sh` 验输入包，拒绝把包安装到它自身。升级时额外检查目标包的 bundle ID、主程序名和签名。若目标副本正在运行，先自行退出再重试。判断依据是正在运行的可执行文件路径及文件身份，同名的其他副本可以继续运行。脚本以当前用户权限在后台执行。

脚本用 `ditto` 在安装目录内的独立临时目录复制和验证新包。提供备份目录时，脚本会用 `ditto -c -k --keepParent` 生成 `XLMusic-<旧版版本号>-<旧版构建号>.zip`，解包后检查签名和内容，再以独占方式发布备份。同名 ZIP 已存在时，升级会停止，可指定另一个备份目录重试。临时目录中的旧包用于安装失败时自动回滚，两种安装方式均支持。

目标文件系统须支持 macOS 原子交换和独占重命名，备份文件系统须支持独占重命名。升级通过 `renameatx_np` 在已打开的目录描述符上执行 `RENAME_SWAP`，随后复验最终路径并比较文件内容、权限和符号链接。复验失败时脚本恢复原包，已验证的 ZIP 保留在备份目录。若外部变动阻止回滚，错误输出会列出保留的工作目录和备份路径。

若验收中需要手动回退，先退出应用，用 `ditto -x -k` 将 `XLMusic-0.3.4-11.zip` 解到独立目录。核对解包后的 `Info.plist` 中版本号 `0.3.4` 和构建号 `11`，用 `codesign --verify --deep --strict --all-architectures -R='identifier "com.xinglanzhenke.xlMusic"'` 检查解包后应用的签名。若要运行完整的 `verify-macos.sh`，使用 0.3.4+11 版源码中的脚本，版本基准取自其所在源码的 `pubspec.yaml`。保留 0.3.5+12 应用副本后，将验过的旧包恢复到原安装路径，在隔离测试用户中核对启动、已有曲库及本地播放，并记录实际回退结果。

## 本机候选版验收

2026-12-18 在同一台 Mac 和原网易云登录会话下复测。修复前，三首样本取得整曲授权后，首选 AAC 和刷新后的 MP3 均被音频服务器拒绝。单独在取址请求中声明本机平台后，原先连官方备用地址也不可用的样本首次取址即能播放。新版五首样本各请求一次播放地址，全部取得完整 AAC，文件长度、MD5 和整曲解码时长均符合平台返回值。

测试使用与 Release 一致的业务源码和包内 libmpv，关闭系统媒体接管并使用静音空输出。检查了进度推进、跳转、尾段自然结束与临时文件回收，另用 FFmpeg 逐帧解码。未测试扬声器出声或其他账号。QQ 使用离线用例回归。

本机已正常退出旧版并安装 0.3.5+12，未自动重启。已验证 0.3.4+11 备份 ZIP、DMG 校验和及签名，Release、只读挂载的 DMG 与安装目录内容一致。脱敏结果见 `dist/macos/verification-0.3.5/verification.txt`。

以下场景留作前台验收。

1. 优先用此前报 HTTP `403` 的网易云账号、网络和曲目复测。先在官方客户端确认账号有完整播放权限，再从 XLMusic 的「我喜欢的」、歌单详情或「每日推荐」点播。核对选中的曲目与实际出声的音频，并检查能否播放至自然结束。另选一首有完整播放权限的曲目复查。若失败，记录界面提示和失败阶段，并记下可确认的单曲授权、取址结果、音频请求的 HTTP 状态及实际播放结果。
2. 用上版已能播放的 QQ 账号和曲目复查出声及自然结束，记录使用的登录和点播入口。若失败，记录阶段和提示。
3. 保持「原始封面」开启，分别选取 QQ 和网易云在官方客户端有封面的曲目，检查曲库、歌单详情和推荐页面的缩略图，以及播放条、队列和歌词页的封面。能定位到此前显示占位图的网易云曲目时，优先复查这些曲目。若仍显示占位图，记录曲目、页面及能确认的封面加载结果。另复查关闭「原始封面」和无图时的占位图。

将实际执行结果写入 `dist/macos/verification-0.3.5/verification.txt`，标明未覆盖的场景，省略凭据及带签名的音频地址。

## 对外分发

1. 在分发环境中使用 `Developer ID Application` 为应用和嵌套代码签名，为 Runner 和两个 helper 启用 Hardened Runtime，并确认签名含安全时间戳。按从内到外的顺序签名，同时保留主程序的 Release 权限及两个 helper 的沙盒继承权限。保持 `com.xinglanzhenke.xlMusic`，并用实际分发身份验证升级时的容器和文件访问。[Apple 公证要求](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)
2. 在分发环境中签名最终 DMG，用 `notarytool` 获得 `Accepted`，用 `stapler staple` 装订票据，再运行 `stapler validate`、Gatekeeper 评估及 `verify-macos.sh`。签名和装订改变 DMG 字节，需在全部步骤成功后重新生成同名 `.sha256`，并复跑 `shasum -a 256 -c`。[Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
3. 在隔离的测试用户中用 0.3.4+11 建立曲库，导入外部目录，保存歌词偏好与缓存、收藏、歌单和插件设置。覆盖安装 0.3.5+12 后，检查备份文件 `XLMusic-0.3.4-11.zip`、曲库条目、文件授权恢复和播放、歌词与已有设置，分别验证 Intel 和 Apple Silicon 上的启动及两个子进程。用签名插件及被篡改的样本确认发布者验签仍然生效。实际执行后，将结果记录在 `dist/macos/verification-0.3.5/verification.txt`。
4. 用最终分发签名的 0.3.5+12 分别验收网易云音乐 App、应用内直连手机 QQ、微信、酷狗和汽水的抖音扫码。记录扫码、手机确认、本人资料核验、钥匙串写入及歌单和曲目读取。网易云、直连手机 QQ 和微信各验一次同一二维码的手动查询。复验安装前及仅安装时无账号网络请求，并检查重开、停用、退出、过期和账号隔离。 [真实账号通过标准](macos-roadmap.md#真实账号设备与发布验收) · [汽水预研记录](account-sessions.md#汽水音乐的抖音扫码)
5. 核对 QQ 音乐快捷入口和账号卡片的「应用内扫码」默认取手机 QQ 码，切换微信会开启新一轮。遇到 Q02 时，核对临时窗口的样式与授权控件，由用户亲自确认。若 QQ 要求重新登录，由用户点「继续 QQ 登录」并在原授权窗口按提示操作，核对沿用本轮回跳及 `state`，随后核验本人资料并写入钥匙串。用无账号样本复查静态资源的加载限制和系统 TLS 校验。单独从「官方 QQ 扫码」验收回跳后的限时本人查询、通过核验后的自动读取及官网会话与 API 授权的独立性。失败时核对提示阶段、分类和脱敏。另验网易云 `8821` 的用户主动验证、同码续查和取消或过期，以及 `-462` 等限制下的官网入口。核对网易云官网会话与扫码 API 授权独立。升级时复查旧版官网会话与官方汽水客户端的独立性。 [两站登录验收步骤](macos-roadmap.md#真实账号设备与发布验收)
6. 按实际可用的平台和账号权限验证「我喜欢的」与「歌单」的来源切换。分别选用喜欢歌曲、个人歌单或单个歌单内曲目超过 100 项的样本，对照平台曲库检查是否能逐页读到末页，核对总数、漏项和重复项。验证后续页失败时保留已读条目，点「重试」续读失败页，刷新从第一页读取。对受限内容，记录受影响的范围及提示。复查 QQ 公开精选及精选详情的匿名读取，以及普通官网手动同步的当前页范围。退出或换号后检查旧账号的内存数据已清除，并复核本地收藏、歌单和曲库没有被远端数据改写。 [平台账号说明](accounts.md)
7. 使用默认设置进入曲库、歌单详情及推荐页面，检查符合校验要求的封面自动加载缩略图。复查播放条、队列及歌词页的临时曲目封面，以及关闭「原始封面」、无封面或加载失败时的生成封面。
8. 在「歌单」下分别打开「每日推荐」和「推荐歌单」，核对前者展示 QQ 音乐或网易云音乐当天返回的歌曲，后者展示歌单并标明推荐类型。记录每日推荐的数据可用范围，以及空列表或读取失败时的提示。
9. 用有播放权限的账号从喜欢歌曲、歌单详情和每日推荐点播云端曲目，核对选中曲目、实际音频、播放状态及 QQ 和网易云的临时缓冲回收。核对网易云按账号和单曲权限请求最高可用档位，上限为 `exhigh`，平台在授权范围内降档时仍可播放完整音频。再选仅可试听、无完整播放权限或暂不可用的曲目，复查提示及播放状态。平台明确拒绝播放授权时应直接结束该曲目的点播。
10. 用最终分发签名包复查本机候选版验收项目。优先复测网易云报 HTTP `403` 的场景，按实际结果记录音频请求与播放情况，核对 CDN 拒绝提示和平台拒绝授权时的权限提示。 [本机候选版验收](#本机候选版验收)

## 历史版本

2026-12-18 在本机由 0.3.3+10 升级到 0.3.4+11，旧版 ZIP 已验证，构建产物、DMG 和安装副本逐项一致。QQ 两首公开样本、网易云三首公开样本，以及其中两首模拟首次 HTTP `403` 后重新申请的真实 MP3，均通过整文件解码、实包 libmpv 静音播放、拖动至尾段后自然结束和临时文件清理。网易云《月半小夜曲》和《五百》的封面已在合成账号的离屏列表中显示。详细记录见 `dist/macos/verification-0.3.4/verification.txt`。

0.3.3+10 的用户实测曾确认 QQ 登录已解决，但 QQ 点播仍提示无权，网易云音频服务器仍返回 HTTP `403`，部分网易云曲目仍显示占位图。随后安装 0.3.4+11 的用户确认 QQ 已能播放，网易云点播仍报 HTTP `403`。

0.3.3+10 的验收重点包括应用内手机 QQ 的同轮继续授权、独立官方窗口回跳后的本人核验，以及网易云按权限取址和音频 CDN 拒绝后的恢复。2026-12-18，本机从 0.3.2+9 覆盖升级，核验了 ad hoc 签名通用包 `XLMusic-0.3.3-10-macos-universal.dmg` 的 SHA-256、安装目录和旧版备份 `XLMusic-0.3.2-9.zip`。升级与回退使用临时曲库，Flutter 应用测试记录为 725 项通过。该记录中的 QQ 授权验证使用匿名或模拟样本，网易云公开音频样本只检查响应头。Intel 实机和公证列为待验。 [本机验收记录](../dist/macos/verification-0.3.3/verification.txt)

0.3.2+9 的验收重点是 QQ 互联继续授权页的样式与控件，以及 CDN 拒绝音频请求后的单次取址重试。2026-12-18，本机将 0.3.1+8 覆盖升级至 0.3.2+9，核验了 ad hoc 签名通用包 `XLMusic-0.3.2-9-macos-universal.dmg` 的 SHA-256、安装目录及旧版备份 `XLMusic-0.3.1-8.zip`。Flutter 应用测试记录为 665 项通过。QQ 授权页使用匿名 WebKit 样本对照，音频拒绝和重新取址使用模拟响应及本地回环验证。匿名网易云样本的响应头显示 HTTP `200`、音频类型和完整长度，未实际播放。真实账号端到端、Intel 实机和公证仍待验。 [本机验收记录](../dist/macos/verification-0.3.2/verification.txt)

0.3.2+9 的后续用户实测中，网易云音乐音频 CDN 返回 HTTP `403`。另有反馈显示独立 QQ 官方窗口已回到官网，但 XLMusic 未能核验本人资料。现有反馈可定位音频请求和官网资料核验两个失败阶段，无法确认网易云当时的单曲授权结果或 QQ 官网本人接口的具体回包。 [QQ 官网反馈范围](account-sessions.md#qq-音乐的官方窗口自动会话)

0.3.1+8 加入默认使用手机 QQ 的应用内扫码、同轮继续授权、曲库自动分页及失败页重试、默认封面、「每日推荐」和按权益点播。本机 ad hoc 签名包通过验包、安装和备份核验，Flutter 应用测试记录为 648 项通过。该版 DMG 名为 `XLMusic-0.3.1-8-macos-universal.dmg`，从 0.3.0+7 升级时的备份名为 `XLMusic-0.3.0-7.zip`。本机记录位于 `dist/macos/verification-0.3.1/verification.txt`。真实账号、第三方歌曲实际播放和 Intel 实机运行在该记录中列为待验。

0.3.0+7 加入平台曲库浏览和「推荐歌单」。QQ 音乐以手机 QQ 官方窗口扫码为主入口，验收范围包括授权后自动读取本人页面可见的喜欢曲目和个人歌单，以及公开歌单详情和平台精选的匿名读取。备用官网手动同步只读取当前页可见内容。该版 DMG 名为 `XLMusic-0.3.0-7-macos-universal.dmg`，从 0.2.4+6 升级时的备份名为 `XLMusic-0.2.4-6.zip`。当时的安装核验记录保存在本机 `dist/macos/verification-0.3.0/verification.txt`。

0.2.4+6 的手机 QQ 互联授权验收范围包括非授权附加信息、固定 HTTPS 回调目标、单次 `state` 绑定及分类脱敏提示。更新专项 5 项通过，真实账号端到端待验。该版 DMG 名为 `XLMusic-0.2.4-6-macos-universal.dmg`，从 0.2.3+5 升级时的备份名为 `XLMusic-0.2.3-5.zip`。 [旧版截图与回调范围](account-sessions.md#qq-音乐的互联授权回调)

0.2.3+5 加入网易云音乐扫码安全验证和手机 QQ 回调解析调整。从 0.2.2+4 升级时的备份名为 `XLMusic-0.2.2-4.zip`。 [0.2.3+5 手机 QQ 反馈](account-sessions.md#qq-音乐的互联授权回调)

0.2.2+4 的本机签名通用包为 `XLMusic-0.2.2-4-macos-universal.dmg`。从 0.2.1+3 升级时的备份名为 `XLMusic-0.2.1-3.zip`。当时的版本核验、自动回归和升级记录保存在本机 `dist/macos/verification-0.2.2/verification.txt`。
