# macOS 音乐平台账号

[Android 版](android.md#在同一部手机上登录)可保存本轮二维码并打开对应应用，返回后复查同一个码。官网隔离窗口、本机播放器授权和凭据存储都由 Android 单独管理。

Windows 用户请参阅 [Windows 使用与验证](windows.md)。两端共用账号入口。Windows 使用 WebView2、当前用户凭据保护和系统媒体会话，以下钥匙串、自动化授权和 MusicKit 步骤适用于 macOS。

打开「设置 → 插件中心 → 平台账号」。可先看[各平台能读取哪些内容](#平台范围)，再选连接方式。账号、歌词源和音源插件分别管理。

每个平台只占一行，已连接的账号排在前面。点「扫码登录」或「连接本机」可以直接开始授权。点击平台名或右侧箭头，查看其他登录方式、权限、启用开关、退出与卸载。点「所有平台」返回列表。

## Apple Music 与 Spotify 快速连接

1. 在 Mac 的「音乐」或 Spotify 桌面客户端登录。点对应卡片的「连接本机」，首次使用按 macOS 提示允许自动化。无需输入 Client ID 或密钥。
2. Apple「音乐」可读取本机资料库歌单、曲目并控播。Spotify 桌面连接可查看当前曲目和控播。播放器关闭时可重新连接，重启 XLMusic 不会自动拉起外部应用。权限被拒后可到「系统设置 → 隐私与安全性 → 自动化」恢复。
3. 如需平台目录搜索或云端数据，未连接时点「云端接入 → 启用并连接」。已连接本机播放器时先断开。Apple Music 在支持的构建中使用 [MusicKit 授权](https://developer.apple.com/documentation/musickit/using-automatic-token-generation-for-apple-music-api)，不可用时还可以从官网手动同步。Spotify 已配置公开 Client ID 时直接打开授权页，未配置时按[说明](#spotify-配置与使用)完成一次配置。

本机方式参考 [AMOS 的免密钥桌面联动](https://github.com/askck/amos) 和 [spmeta 的桌面接口调研](https://github.com/bkuberek/spmeta/blob/main/docs/research/macos-applescript.md)。XLMusic 直接通过 Apple Events 调用固定的播放器指令，只在用户明确连接时请求权限。

## 扫码连接自己的音乐账号

从顶部选择网易云音乐、QQ 音乐、酷狗音乐或汽水音乐，也可以从各自的卡片进入。安装前和仅安装时，账号插件均不发起网络请求。

1. 在平台卡片主动取码。QQ 音乐点「应用内扫码」，默认用手机 QQ，也可选「微信扫码」并用微信扫一扫。网易云音乐点「扫码登录」并用已登录的网易云音乐 App 扫码。酷狗用酷狗音乐 App 扫码。汽水二维码由抖音授权，请在已登录的抖音 App 内使用「扫一扫」。手机提示无法访问时，请重新取码后在抖音里扫描。仅有汽水音乐账号的用户可能无法使用此入口。
2. 在手机上确认登录。等待时二维码保持不动，后台按平台间隔查询。手机已确认但界面仍在等待时，可点「我已确认，检查结果」查询当前有效二维码。刷新二维码会开启新一轮，过期后须重新取码。
3. 平台确认后，XLMusic 核验本人资料并将会话写入 macOS 钥匙串，两步完成后才显示「登录成功」。核对昵称，再按平台可用能力查看自己的歌单和曲目。

直连扫码由本地 Dart 客户端访问平台官方 HTTPS 端点，无需部署额外服务。XLMusic 不接收用户粘贴的 Cookie。停用插件会断开当前访问并保留钥匙串会话，重新启用或重开应用后会重新核验已保存的会话。退出该平台授权或卸载插件会清理对应本机会话。本机已用现有网易云会话复测点播，其他平台与重新扫码须分别验收。 [Mac 验收清单](macos-roadmap.md#真实账号设备与发布验收)

### 手机 QQ 扫码与确认

1. 在 QQ 音乐账号卡片点「应用内扫码」，或在未连接时点上方 QQ 音乐快捷入口。用手机 QQ 的「扫一扫」扫应用中的二维码并在手机上确认。
2. 如果 QQ 互联要求继续授权（Q02），扫码窗会提示「请在官方窗口确认授权」。在打开的临时窗口亲自确认。若授权窗口弹出「QQ 互联要求重新登录」，点「继续 QQ 登录」，在原窗口按 QQ 提示操作，可能需要再扫一次。应用仍在本轮等待原授权请求的回跳。关闭、拒绝、取消或超时会结束本轮，可重新取码。
3. 应用核对本轮授权回调、核验 QQ 音乐本人账号并成功写入钥匙串后才显示登录成功。登录后核对昵称和曲库。微信扫码会独立取码，成功后请核对它对应的 QQ 音乐账号。

旧版反馈中的无样式、缺少授权控件发生在 Q02 临时窗口。该页所需的样式、脚本和图片须按允许范围加载，连接由 macOS 验证 TLS。若遇到类似问题，请记录临时窗口显示的阶段和现象。 [QQ 互联授权页定位](account-sessions.md#qq-音乐的互联授权回调)

也可以在账号卡片选「官方 QQ 扫码」，或在应用内扫码窗切换到这个入口。用手机 QQ 扫新窗口里的官方二维码并按提示操作。官网回跳后，应用在限时内查询本人资料，通过核验后自动读取受支持的曲库。若资料未能核验，界面会显示对应的提示。网页凭据由 WebKit 保管，官网会话与 QQ API 授权各自独立。本版手机确认、继续授权、官网回跳和不同账号的可读范围待实测。反馈时记录界面阶段和固定错误分类，省略二维码、回调地址及参数、凭据。 [QQ 官网自动会话](account-sessions.md#qq-音乐的官方窗口自动会话) · [直连回调与旧版记录](account-sessions.md#qq-音乐的互联授权回调) · [真实账号验收](macos-roadmap.md#真实账号设备与发布验收)

### 网易云音乐要求安全验证

扫码后如果出现「开始安全验证」，点开隔离窗口并亲自在网易易盾控件中完成验证。XLMusic 随后查询当前仍有效的二维码。验证期间保持未授权，平台确认登录、本人资料核验及钥匙串写入仍需依次完成。若先关闭验证窗口，可在原码有效期内再次打开。旧码过期或取消扫码后，重新取码再扫。

如果显示 `-462` 等平台限制，或本轮安全验证无法完成，使用「改用官网登录」，按网易云音乐官网的提示操作。回到平台卡片点「同步官网状态」。如需读取歌单曲目，打开官网歌单并等页面加载后点「同步当前页曲目」。官网同步读取当前页面已展示的内容，扫码授权单独核验。 [扫码与验证范围](account-sessions.md#网易云音乐的安全验证) · [官网会话范围](account-sessions.md#隔离官网会话)

## 在曲库页切换来源

连接账号后，「我喜欢的」和「歌单 → 个人歌单」默认汇总所有可用来源，点平台图标可单独筛选。可分别用「本地喜欢」和「本地歌单」切回本地内容。平台来源随当前连接及可读能力出现，显示可用的账号昵称，同平台每次显示当前连接的账号。

进入支持分页的喜欢曲目、歌单列表或歌单详情后，应用自动逐页显示平台返回的条目，并按条目去重。后续页读取失败时，已读内容可继续浏览，点错误提示旁的「重试」从失败页续读。页面的刷新操作从第一页重新读取。远端列表只保存在内存中，停用、退出或换账号时移除旧列表。支持写入的网易云、QQ 音乐曲目可同步收藏或取消收藏，歌单编辑保留在本地。

在「歌单 → 每日推荐」选择已连接且支持该栏目的 QQ 音乐或网易云音乐来源，查看平台为当前账号返回的当天歌曲。没有当日结果时显示空列表，读取失败时可重试。「歌单 → 推荐歌单」展示平台精选或个性化推荐歌单，打开歌单可浏览曲目。QQ 公开精选及其歌单详情通过匿名请求读取。

在支持点播的喜欢列表、歌单详情或每日推荐中，点击曲目或该行播放按钮。QQ 和网易云由当前来源会话核定单曲权限并取得完整、可解码音频。QQ 直连和官网自动会话都用单个媒体编号请求 `M500` 标准 MP3，并在同一批请求中查询 CDN 调度。遇到缺音源时提示平台未返回播放地址，只有明确的权益信息才用于判断播放权限。网易云按账号和单曲权限请求音质，最高为 `exhigh`，接受平台在授权范围内返回的较低音质及受支持的 MP3 或 AAC/M4A。应用对实际播放的曲目逐首准备临时缓冲，切歌、停止或会话失效时回收。仅可试听、缺少完整播放权限、受地区或版权限制、加密或受 DRM 保护的音频会显示播放失败。Apple Music 交由 MusicKit 和系统播放器按权益控播，Spotify 交由符合订阅与设备条件的 Spotify Connect。酷狗、汽水扫码账号可请求完整直连音频。普通官网快照仅供浏览。 [各平台能力](#平台范围)

已获授权的音频下载收到 CDN HTTP `401` 或 `403` 时，应用沿用同一账号和来源，为同一首曲目重新取址一次。网易云先请求 AAC，AAC/M4A 下载被拒后可按适配器能力重新申请完整的标准 MP3。若适配器支持官方备用地址，首次下载 `m704` 或 `m804` 上的 MP3 返回 `403` 时也会续取标准 MP3。macOS 和 Android 仅在通过授权核验后的 `player/url/v1` 请求中声明本机系统（分别为 `os=osx` 和 `os=android`），两种取址共用这项设置，已保存的凭据保持原样。下载保留网易云签发的主机、路径和查询参数，只走 HTTPS。

若网易云续取的地址直接返回 `403`，签名路径有效且官方确认 `m701` 与 `m801` 同组，可保留签名路径和查询参数，对未尝试过的同组地址再请求一次。若适配器支持官方备用地址，只有首次下载返回 `403`，且续取的完整标准 MP3 在 `m704` 或 `m804` 也直接返回 `403`，才额外核验同账号同曲的完整标准 MP3，尝试一次网易云官方 `song/media/outer/url` 的 `302` 目标。文件名与实际下载内容的 MD5 均须匹配。Android 若在官方备用地址收到 403，仅当该地址为 `m701` 或 `m801` 且网易云确认两者同组时才再试一次未访问过的同组地址，并核验整文件摘要。没有可用备用音源时保留 CDN `403` 提示。平台拒绝授权、仅提供试听或返回加密或 DRM 音频时终止点播。 [网易云取址与重试条件](architecture.md#账号曲库浏览)

曲库默认加载 QQ、网易云、Apple Music 和 Spotify 提供并通过校验的封面缩略图。播放条、队列和歌词页复用封面缓存。网易云 `p1` 至 `p4` 的图片地址符合完整图片键规则且将静态 PNG 误标为 `image/jpg` 时，通过内容校验后仍可显示。支持缩放的图片超出大小或尺寸限制时，会以 150 像素规格重试一次。点列表或歌单详情的「刷新」，可重试当前尚未加载成功且没有在途请求的封面。图片请求独立匿名发出，不带账号标识、Cookie 或令牌，也不跟随重定向。关闭、无图、地址未通过校验或加载失败时使用生成封面。

「官方 QQ 扫码」确认本人后，选择「QQ 音乐 官网」来源，可在本轮会话支持的范围内自动分页读取喜欢、个人歌单、歌单曲目和每日推荐。官网详情以当前账号的原生读取结果为准，访问被拒绝或平台未找到时直接显示错误。仅原生端返回不支持分页详情时，才可对本轮已见且地址有效的歌单尝试匿名读取公开详情。通过普通「打开官网」主动浏览时，在账号卡片点「同步官网状态」或「同步当前页曲目」，也可在曲库的官网来源点「手动同步当前页」。每类快照最多读取页面已展示的 100 项。导航或关窗会使快照失效。 [隔离官网会话](account-sessions.md#隔离官网会话)

## 界面接口

界面从 `apps/xl_music/lib/src/accounts.dart` 导入。生产宿主通过 `AccountController(root)` 传入本地曲库的应用支持目录，调用 `await load()`，监听 `ChangeNotifier`，离开宿主时同步调用 `dispose()`。省略目录时，设置仅保留在内存，原生账号服务停用。离屏测试可通过 `withDependencies` 注入模拟服务。加载与启用可复核已保存会话，新的登录由用户主动发起。

`AccountPlatform` 的值按顺序为 `apple, spotify, netease, qq, kugou, soda`。以下方法的 `platform` 参数均为该类型。

| API | 行为 |
| --- | --- |
| `state(platform)`、`states`、`loaded` | 返回状态快照、六项状态列表及配置是否已加载。 |
| `install(platform)`、`setEnabled(platform, bool)`、`uninstall(platform)` | 安装、启停、卸载。停用关闭活动连接，保留本机授权供下次启用。卸载清理授权。 |
| `login(platform)`、`cancelLogin(platform)`、`logout(platform)` | 用户可发起相应平台的授权，取消扫码或 PKCE 登录，或清除本机授权。停用时仍可清除授权。 |
| `qrMethods(platform)`、`startQrLogin(platform, {method})` | 读取平台支持的扫码方式并启动新一轮扫码。QQ 音乐可选 `qq` 或 `wechat`。 |
| `qrLogin(platform)`、`recheckQrLogin(platform)` | 读取当前轮次的 `QrLoginView`，或重新核验已保存会话。 |
| `requestQrCheck(platform)` | 请求尽早查询当前轮次的二维码状态，沿用该轮二维码和轮询上下文。等待安全验证时普通查询暂停。 |
| `requestQrVerification(platform)` | 用户点击「开始安全验证」时调用。仅当前网易云扫码轮次正在等待验证时才打开窗口。`QrLoginView.needsVerification` 标记等待验证，`verificationOpen` 标记窗口打开后等待结果，两者默认 `false`。 |
| `openWebsite(platform)` | 用户点击后打开原生隔离官网窗口。官网浏览不会改变授权状态。 |
| `signInQqWindow()`、`cancelQqWindow()` | 发起或取消独立的 QQ 官方窗口流程。识别本轮官网本人会话后发布快照，并在平台支持时提供自动曲库读取。 |
| `hasAutomaticQqLibrary`、`qqLibraryPage(section, {offset = 0, limit = 20, playlistId})`、`qqWebsitePlaylistTracks(url, {offset = 0, limit = 20})` | 查询 QQ 官网自动会话，以及读取喜欢、个人歌单、详情和每日歌曲。详情仅接受本轮已见的有效歌单地址，优先使用原生官网读取。原生详情返回 `unsupported` 且地址可解析为公开歌单时可尝试匿名读取。 |
| `openSodaClient()` | 仅在汽水音乐插件已安装并启用时，由用户点击后打开经签名验证的官方 macOS 客户端。 |
| `webSnapshot(platform)` | 返回当前官网会话的只读内存快照。尚未读取、快照已失效或已切换平台时返回 `null`。 |
| `syncWebsite(platform)` | 用户点击后读取当前官网。调用开始时呈现 `loading`，完成后通过控制器监听器刷新界面。用户可在报错或页面加载完成后重新同步。 |
| `navigateWebsite(platform, destination)` | 用户点击后导航至官网的 `library`、`login`，或当前快照中的官方歌单、曲目 `id`。入口命令可直接打开官网窗口。导航会使当前快照失效，待页面加载后可手动同步。 |
| `connectPlayer(platform)`、`playerStatus(platform)`、`controlPlayer(platform, action)` | 连接 Apple「音乐」或 Spotify，读取当前曲目信息，刷新或切换上下曲。播放和暂停复用播放接口。 |
| `spotifyClientId`、`setSpotifyClientId(String?)`、`openSpotifyDashboard()`、`openSpotifyAccessSettings()` | 读取有效的公开 Client ID，保存或清除覆盖值，或打开 Spotify 官网的应用访问管理。 |
| `playlists(platform, {offset = 0, limit = 20})`、`tracks(platform, playlistId, {offset = 0, limit = 20, fromRecommendations = false})` | 返回 `AccountPage`，含 `items` 和可空的 `nextOffset`（也可读 `hasMore`）。每个 `AccountItem` 含 `id`、`name`、`subtitle` 以及可空的 `sourceUrl`、`coverUrl`。 |
| `supportsLikes(platform)`、`supportsRecommendations(platform)` | 查询适配器是否提供喜欢或推荐读取入口，实际读取需启用插件并拥有可用授权。 |
| `likes(platform, {offset = 0, limit = 20})`、`recommendations(platform, {offset = 0, limit = 20})` | 按平台能力分页读取喜欢的曲目或推荐歌单。推荐结果的 `AccountPage.personalized` 为 `true` 时表示个性化推荐，为 `false` 时表示平台精选。 |
| `supportsDaily(platform, {web = false})`、`daily(platform, {offset = 0, limit = 20, web = false})` | 查询能力，并按当前账号及来源读取每日推荐歌曲。 |
| `supportsStream(platform, {web = false})`、`streamUri(platform, trackId, {web = false, preferStandardMp3 = false})` | 查询 QQ 与网易云的来源播放能力，点播时按当前会话解析获准曲目的临时 HTTPS 音频地址。`preferStandardMp3` 供支持该能力的网易云适配器在符合上述 CDN 拒绝条件时重新申请标准 MP3。单曲播放仍须通过平台核定。 |
| `playbackDevices(platform)` | 对 Spotify 返回有 ID、可用的 Connect 设备。每个 `AccountDevice` 含 `id`、`name`、`type`、`active`。 |
| `play(platform, trackId, {deviceId})`、`pause(platform, {deviceId})`、`resume(platform, {deviceId})` | Apple 交给系统播放器。Spotify 优先用显式选中的可控设备，否则用当前活动设备。 |

`AccountState` 含 `platform`、`installed`、`enabled`、`busy`、`authorization`、`profile`、`desktop`、`capabilities`，可用 `authorized` 查询连接状态。授权枚举为 `signedOut`、`authorizing`、`authorized`、`denied`、`restricted`、`unavailable`。Spotify 和扫码平台的本人资料为 `AccountProfile(id, name)`。Spotify 优先使用[账号资料接口](https://developer.spotify.com/documentation/web-api/reference/get-current-users-profile)提供的稳定标识 `account_id`，旧响应兼容 `id`。Apple 授权不返回账号标识。能力含 `name`、`description`、`hosts`、`website`、`canOpenWebsite`、`canAuthorize`、`canReadPlaylists`、`canControlPlayback`。能力描述允许的集成，界面还应以安装、启用和授权状态决定何时显示或启用操作。错误为 `AccountException`，`message` 可直接显示，`code` 供分支，限流时有 `retryAfter`。

## 平台范围

以下是当前 XLMusic 接入后实际提供的范围。曲目可包含歌名、歌手、专辑、时长、封面或平台链接，字段完整度取决于服务返回。账号未授权或缺少相应权益时，平台可能限制读取或播放。

| 平台与方式 | 可以查看 | 歌曲及歌手搜索 | 播放与收藏 |
| --- | --- | --- | --- |
| 网易云音乐扫码 | 账号、喜欢、歌单与曲目、每日歌曲、个性化推荐歌单或公开精选 | 支持 | 授权曲目可在应用内播放、收藏或取消收藏 |
| QQ 音乐扫码或自动连接官网 | 账号、喜欢、歌单与曲目、每日歌曲、公开精选 | 支持 | 授权曲目可在应用内播放、收藏或取消收藏 |
| 酷狗音乐扫码 | 账号、每日推荐、云收藏歌单及曲目 | 支持，歌手来自歌曲署名 | 平台返回完整直连音频时可播放，收藏保存在本机 |
| 汽水音乐抖音扫码 | 账号、个人歌单及曲目、喜欢、个性化推荐歌单 | 支持，歌手来自歌曲署名 | 仅可播放平台提供的完整未加密直连音频，收藏保存在本机 |
| Apple「音乐」本机 | 当前曲目和播放状态、本机资料库歌单及曲目 | 暂无 | 控制本机「音乐」，可从资料库选曲播放 |
| Apple Music 云端 | 资料库歌单、曲目、个性化混合歌单 | 支持 | MusicKit 按订阅控播，未接入喜欢列表与写入 |
| Spotify 本机 | 当前歌曲、歌手、专辑、时长、可用封面及播放状态 | 暂无 | 暂停、继续、上一曲、下一曲 |
| Spotify 云端 | 个人资料、喜欢、可访问的歌单及曲目、Connect 设备 | 支持 | 通过可控的 Connect 设备播放，喜欢列表只读 |

全局搜索的「歌单」分段按歌单名或创建者查找。网易云音乐、QQ 音乐直连账号及 Spotify 云端账号启用并授权后，可向对应平台查询公开歌单。官网会话、其余平台和外接插件按各自提供的歌单目录在本机匹配。歌单搜索词只发给支持该能力的已授权直连平台。结果按来源和歌单标识去重，不会合并不同平台上的同名歌单。打开详情或点击播放时才读取该歌单的曲目。

「最近播放」记录在 XLMusic 内产生的播放历史，不会导入各平台在其他设备上的全部听歌记录。账号页中的歌单读取结果不包含第三方歌词授权，也不会自动交给 AI 服务。酷狗、汽水等平台即使提供了同名歌词源，账号接入也不会因此获得音频权限。

账号模块和独立歌词源分别安装、启停。原生宿主负责官网的站点范围及存储隔离。官网调用仅传平台标识和已验证的导航目标，读取页面显示的昵称和条目。官网凭据由 WebKit 保存，扫码凭据由 macOS 钥匙串保存。

`AccountWebSnapshot` 含 `state`、`name`、`message`、只读的 `playlists` 和 `tracks`，以及标记明确喜欢页的 `showsFavorites`。网页状态为 `signedIn`、`signedOut`、`unknown` 或 `loading`，独立于 MusicKit、Spotify 及 `AccountState.authorization`。每类最多 100 项。`AccountItem.id` 和 `sourceUrl` 均使用该平台原生读取器返回并通过校验的官网条目地址。Apple Music 的快照功能仅在没有已连接的 MusicKit 授权时使用。 [macOS 官网账号会话](account-sessions.md)

官网数据只留在内存。切换平台、重新打开官网、导航、窗口关闭、停用、注销、卸载和销毁控制器都会清除当前快照。原生检测到页面变化时使快照失效。再次读取可发现官网登出或会话过期，并替换上次的昵称和曲库。重复读取采用最新请求的结果。读取失败会清除旧数据，可重新发起扫码或在普通官网浏览中重试同步。

## Spotify 配置与使用

1. 仅连接 Spotify 桌面端时可跳过本节。需要云端曲库且构建未配置时，点击「打开 Spotify 开发者面板」，在自己的开发者账号下创建 Web API 应用。配置回调地址后，在 XLMusic 输入公开 Client ID，点「保存并连接」。无需输入 Client Secret。可从界面保存，也可在构建或运行 Flutter 时传入 `--dart-define=SPOTIFY_CLIENT_ID=<公开 Client ID>`。界面值优先，清空后回退到构建值。应用只使用公开的 Client ID。 [Spotify PKCE](https://developer.spotify.com/personal/documentation/web-api/concepts/authorization-code-pkce-flow)
2. 在 Dashboard 注册 `http://127.0.0.1:8000/callback`。Dashboard 要求 loopback URI 带端口。XLMusic 为 PKCE 回调临时分配本机端口，Spotify 允许该端口与注册值不同，仍使用 `127.0.0.1` 和 `/callback`。点击连接后，系统浏览器打开授权页，三分钟内可返回一次有效的授权结果。 [Spotify 回调 URI](https://developer.spotify.com/personal/documentation/web-api/concepts/redirect_uri)
3. 首次连接会验证 `GET /v1/me`。重启时从钥匙串恢复授权状态，需要更新个人资料时，界面调用 `readSpotifyProfile()`。歌单使用 `GET /v1/me/playlists` 和 `GET /v1/playlists/{id}/items`。Spotify 对非自有歌单的条目可能拒绝访问，页内还可能包含平台不可播的项目。Spotify 歌单和曲目提供 `AccountItem.sourceUrl`，供 UI 提供 Spotify 归属和内容链接。 [2026 Web API 变更](https://developer.spotify.com/personal/documentation/web-api/references/changes/february-2026) · [歌单条目及归属要求](https://developer.spotify.com/personal/documentation/web-api/reference/get-playlists-items)
4. 新授权请求四项权限。`playlist-read-private` 读取私有歌单，`user-read-playback-state` 和 `user-modify-playback-state` 用于 Connect 设备查询和控播，新增的 `user-library-read` 用于 `GET /v1/me/tracks` 只读获取喜欢的曲目。播放需要 Spotify Premium 和可控的 Spotify Connect 设备。个人开发模式另有 Premium、Client ID 和授权用户数量限制。 [Spotify 权限](https://developer.spotify.com/personal/documentation/web-api/concepts/scopes) · [播放控制](https://developer.spotify.com/personal/documentation/web-api/tutorials/control-playback) · [开发模式限制](https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security)
5. 应用在执行 Spotify 操作时按需刷新访问令牌。首次授权满六个月、刷新返回 `invalid_grant` 或刷新后 API 仍返回 `401` 时，清理本机授权并等待用户重新连接。注销及卸载会清除本地令牌。要撤回 Spotify 账号上的应用访问权限，请通过「管理 Spotify 应用访问」进入 Spotify 的应用页面并选择移除访问。 [刷新令牌期限](https://developer.spotify.com/blog/2026-06-18-refresh-token-expiration) · [撤回应用访问](https://support.spotify.com/ph-en/article/spotify-on-other-apps/)

从旧版恢复的有效授权继续用于已获准的资料、歌单和 Connect 操作。如果旧授权缺少 `user-library-read`，读取「我喜欢的」可能收到 `403`。这次失败会保留现有连接。需要读取喜欢的曲目时，可在 Spotify 平台卡片退出并重新连接，允许读取曲库后再切回「我喜欢的」复查。

## 本机数据与原生边界

- `accounts-v1/` 各平台的 JSON 保存安装、启用、连接方式、是否已连接与 Spotify 公开 Client ID。Spotify 令牌、原始授权时间和各扫码平台的会话凭据由原生 Keychain 按平台保存。停用只关闭此应用的访问和官网窗口，已在 Spotify Connect 外部设备开始播放的音乐由 Spotify 设备继续管理。
- Apple Music 本机注销会退出 XLMusic 的应用授权状态并清除隔离网页会话。系统媒体授权可在 macOS 系统设置管理。Dart 在停用时停止提交新请求，丢弃已失效的原生结果，并暂停从此适配器启动的 Apple Music 播放。原生频道当前没有取消单个在途 MusicKit 请求的方法。 [MusicKit](https://developer.apple.com/documentation/musickit)
- 原生频道为 `com.xinglanzhenke.xlmusic/accounts`。`openSodaClient` 使用空频道载荷，平台账号方法传入 `provider: platform.name`。本机播放器使用 `desktopConnect`、`desktopStatus`、`desktopPlaylists`、`desktopTracks` 和固定的播放指令。AI 连接使用独立的服务名和钥匙串条目，见 [AI 服务连接](player-settings.md#连接-ai-服务)。Keychain 使用 `secretRead`、`secretWrite(value)`、`secretDelete`。官网会话使用 `webOpen`、`webClose`、`webClear`、`webSnapshot`、`webNavigate(destination)`，宿主通过 `webClosed` 和 `webInvalidated` 发送会话事件。`web_closed` 会转换为提示重新打开窗口的 `AccountErrorCode.webClosed`。Spotify 系统浏览器仅使用 `openExternal(url)` 发起 PKCE 和打开 Spotify 应用访问管理页。Apple 使用 `appleStatus`、`appleAuthorize`、`applePlaylists(offset, limit)`、`appleTracks(id, offset, limit)`、`appleLikes(offset, limit)`、`appleRecommendations(offset, limit)`、`applePlay(id)`、`applePause`、`appleResume`。喜欢与推荐入口的可用性由宿主和平台能力决定。
- QQ 独立官方窗口通过 `qqWebSignIn` 等待官网本人会话，通过 `qqWebSignInCancel` 取消同一轮。两个方法传入 `provider: qq` 和本次 `attempt`。自动会话的原生分页和音频解析分别使用 `qqLibraryPage` 和 `qqStreamUri`。手机 QQ 直连的临时确认窗使用独立的 `com.xinglanzhenke.xlmusic/qq-consent` 原生频道。关窗、取消或过期后，对应轮次的结果失效。 [QQ 回调和官网会话](account-sessions.md)
- 网易云原生验证使用 `neteaseVerify` 与 `neteaseVerifyCancel`，两者传入 `provider: netease` 和同一窗口请求的 `attempt`。验证成功时回传本次结果，关闭或匹配取消时返回 `null`。原生加载或交互超时可返回 `verification_unavailable`，由控制器转成官网提示。验证窗口独立于 `webOpen` 管理的官网窗口。
- 汽水客户端由 `NSWorkspace` 按 bundle ID `com.soda.music` 定位。macOS Security 校验代码签名、Apple 证书链和 Team ID `3JTPEA4UU7`，通过后只打开该安装位置的副本。启动请求不附带路径参数、网址或账号数据。客户端会话、资料和曲库留在客户端，XLMusic 通过自己的扫码会话读取平台数据。插件未启用、客户端未安装、签名验证失败和系统打开失败分别返回可显示的中文 `AccountException`，对应 `inactive`、`notFound`、`forbidden` 和 `native`。
- 同一平台的交互期间，其他账号读取操作可返回 `busy`。新一轮扫码会取消同平台的上一轮，新的官网操作可以取代正在读取的官网快照。停用、注销和卸载可以打断操作。Dart 等待官网同步和导航最多五秒，Apple Music 授权最多三分钟。歌单分页每页最大值为 Apple 100、Spotify 和扫码平台 50。

## 复查与实机验收

- 在 `apps/xl_music` 中运行 `CARGO_BUILD_JOBS=2 flutter test --no-pub -j1 test/accounts_test.dart test/account_library_api_test.dart`，使用模拟频道、钥匙串和响应复查四项 PKCE 权限、旧授权的 `403`、分页与账号会话。`test/accounts_loopback_test.dart` 检查本机回调套接字，`test/accounts_qr_test.dart` 检查扫码控制器。
- `test/account_desktop_player_test.dart` 覆盖本机连接、歌单、控播、重开恢复及拒绝授权。`test/kugou_qr_test.dart`、`test/soda_qr_test.dart` 和 `test/accounts_qr_integration_test.dart` 通过模拟响应检查手机确认、同账号校验及会话续期。`dart tool/kugou_qr_check.dart` 和 `dart tool/soda_qr_check.dart --online` 只在线检查取码和等待状态，不会完成登录。
- `test/cloud_playback_test.dart` 用模拟响应复查音频 CDN 拒绝、同曲标准 MP3 续取、同组重试、双 `403` 后官方备用 MP3 的文件名和 MD5 校验，以及平台明确拒绝播放等分支。 [点播验收](macos-roadmap.md#真实账号设备与发布验收)
- 其他真实账号场景待验。分别复查直连手机 QQ 的普通回调和平台要求继续授权的分支、微信独立扫码、QQ 官方窗口回到本人页后的自动读取，以及普通官网的手动快照。用跨页歌单和中途失败核对续读，按平台核对每日歌曲、推荐歌单、封面开关、可播曲目与受限曲目。用仍有效的旧 Spotify 授权验证喜欢页受限时歌单仍可读，再重新授权并复查喜欢页。
- 用两个自有账号依次登录同一平台，核对昵称及内容，确认停用和退出后旧列表消失。复查重新启用能否恢复有效会话，以及退出后是否需要重新授权。另复查本地收藏、歌单和其他平台账号各自独立。 [Mac 真实账号验收清单](macos-roadmap.md#真实账号设备与发布验收)
