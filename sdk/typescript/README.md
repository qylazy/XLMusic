# XLMusic 桌面插件 SDK

| 想做的事 | 打包函数 | 直接试用 |
| --- | --- | --- |
| 新增音乐平台，将来源标识、歌单、推荐、搜索和点播接入播放器 | [`packagePlatform`](platform.ts) | [弦音示例](../examples/strings.xlplugin) |
| 在侧栏、歌单页签、歌曲菜单中新增、修改或移除入口 | [`packageWorkspace`](platform.ts) 或手写 JSON | [精简工作区](../examples/studio.xlplugin) |
| 增加本地歌曲分类入口，定义维度与离线规则，可结合用户批准的 AI 建议 | [`packageClassifier`](classifier.ts) | [本地歌曲 AI 分类](../examples/classifier.xlplugin) |
| 为本地推荐和智能续播提供匿名排序 | [`packageRecommender`](recommend.ts) | [XL Sense](../../apps/xl_music/assets/plugins/sense.xlplugin) |
| 根据手动输入的曲名和歌手解析音频 | [`packageSource`](index.ts) | [巴赫前奏曲](../examples/bach.xlplugin) |

前四项使用 v2。平台也可以同时声明界面改动，参见[平台与界面插件开发指南](../../docs/platform-plugins.md)。分类插件有独立的权限和入口，参见[本地歌曲 AI 分类开发与试用](../../docs/classifier-plugin.md)。推荐插件只接收本批候选的分数、歌手组号与熟悉度、近期标记，参见 [XL Sense 示例与验证](../../docs/sense.md#开发和离线验证)。在「插件中心 → 本地插件」安装，核对权限后启用。

直接编写 JSON 时，按[编辑器配置示例](../../docs/platform-plugins.md#编辑器补全与校验)将 `*.xlplugin` 关联到 [xlplugin.schema.json](xlplugin.schema.json)。请勿在包内添加 `$schema` 字段。发布前用本机插件进程检查最终文件。

### 离线检查

使用 Node.js 24，无需安装 npm 依赖。在仓库根目录执行以下命令。SDK 测试会在临时目录生成签名包，调用本机插件进程校验并模拟请求，全程不安装插件、不访问包内网址。

```sh
cargo build --locked -p xl-source-worker
node sdk/typescript/check-plugin.mjs sdk/examples/studio.xlplugin
node sdk/typescript/check-plugin.mjs sdk/examples/strings.xlplugin '{"action":"catalog","operation":"playlists","offset":0,"limit":20}'
node sdk/typescript/check-plugin.mjs sdk/examples/classifier.xlplugin '{"action":"describe"}'
node sdk/typescript/check-plugin.mjs sdk/examples/classifier.xlplugin '{"action":"classify","mode":"genre","tracks":[{"title":"夜曲","artist":"A","album":"Jazz Session"}]}'
node --test sdk/typescript/platform.test.mjs sdk/typescript/classifier.test.mjs sdk/typescript/schema.test.mjs
```

若已安装可选测试工具 Ajv 8，最后一步还会对照编辑器 Schema 和插件进程的校验结果。

## v1 音源

桌面端的 `.xlplugin` 是一个 UTF-8 JSON 文件。插件接收公开曲名、歌手和音质，在一次同步调用中返回音频直链。播放、下载和用户授权由宿主处理。运行时只接受 XLMusic 协议。

### 试用

在应用中选择 [bach.xlplugin](../examples/bach.xlplugin)，核对域名 `upload.wikimedia.org` 后安装。曲名输入 `BWV 1007`，歌手可留空或填 `Chris`。该示例只匹配这一首曲目，所有音质档返回同一录音。解析可离线测试，首次试听需要访问该域名。命令行验证方式见 [macOS 播放源接口](../../docs/source-api.md#验证-macos-系统代理)。

巴赫《第一号大提琴组曲》前奏曲由 Chris 演奏，Fopseh 在 [Wikimedia Commons](https://commons.wikimedia.org/wiki/File%3ABach_Cello_Suite_1_Prelude_%28BWV_1007%29_Played_by_Chris.ogg) 以 [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) 发布。包内只包含链接。

### 开发和测试

参考 [bach.mts](../examples/bach.mts)，使用 [packageSource](index.ts) 将清单和独立函数打包。在项目根目录运行以下命令，示例使用 Node.js 24 的 TypeScript 支持，无需安装 npm 依赖。

```sh
node sdk/examples/bach.mts > sdk/examples/bach.xlplugin
cargo test -p xl-plugin-runtime -p xl-source-worker
cargo build -p xl-source-worker
```

- 插件包最多 256 KiB。普通包包含 `manifest` 与 `code`，签名包使用下述外层封装。SDK 自动写入 `apiVersion: 1` 和唯一权限 `permissions: ["audio.resolve"]`。
- 清单需有反向域名式 `id`（小写 ASCII 字母开头，可用数字、点和短横线，最多 128 字节）、显示名称 `name`（最多 64 字符）、SemVer `version` 和 `hosts`。只允许 1 至 8 个互不重复的小写 ASCII 完整域名。子域名须分别声明。
- `code` 是一个 JavaScript 函数表达式。所有逻辑及常量须放在函数体内，不支持闭包捕获、模块加载、Node API、文件、网络和异步返回值。曲名与歌手各限 1024 个 UTF-8 字节，歌手可空。音质限 1 至 32 个 ASCII 字母、数字、短横线或下划线。
- 清单可用 `qualities` 声明 1 至 16 个互不重复的音质档位，列表顺序用于展示。宿主以区分大小写的原值检查和传递 `quality`，会拒绝未声明的档位。省略该字段时，宿主继续接收符合格式的音质值。
- `trackId` 是可选的来源专用曲目 ID，最多 1024 个 UTF-8 字节。它仅在调用方明确提供且目标源匹配时传给解析器。其它音源可通过独立的曲名和歌手请求解析。
- 返回值必须是原始字符串，最多 8192 字节，形如 `https://域名/路径`。不可附带用户信息、端口、片段或重定向。未匹配到歌曲时抛出异常。插件没有凭据访问权，避免将个人信息写入请求 URL。
- 桌面宿主检查域名和 DNS 地址，默认只使用校验过的公网地址直连。macOS 和 Windows 上，如果用户为本次获取明确启用系统代理，且已批准的 HTTPS 域名仅解析到 `198.18.0.0/15`，宿主可通过适用于该 URL 的 `127.0.0.1` 静态系统代理建立 HTTP CONNECT 隧道。插件无法选择代理。宿主仍验证原域名的 HTTPS 证书，拒绝重定向、混合地址和其他内网或保留地址，仅接受 64 MiB 以内的 Ogg Vorbis/Opus、FLAC、WAV、MP3 单曲。

### v1 进程协议

`xl-source-worker` 每个进程只处理一个请求。将一个最多 540 KiB 的 JSON 对象写入标准输入后关闭输入流。检查使用 `{action: "inspect", package}`，解析使用 `{action: "resolve", package, title, artist, quality}`，可按需添加 `trackId`。`package` 为整个插件文件的字符串。进程返回一行 JSON，`result` 是清单摘要或 URL，失败时返回 `error`。摘要还会返回 `permissions`、已声明的 `qualities`，以及验签后取得的 `publisherKey`。

检查只读取清单和代码字段，不运行脚本。每次解析创建一个 QuickJS 实例，堆上限 8 MiB，栈上限 256 KiB，150 ms 协作中断，宿主在 4 秒后强制终止进程。进程隔离不能代替操作系统沙箱，请只安装可信来源的插件。

## 发布者签名

签名封套同时适用于 v1 和 v2。两者都使用下述域前缀，版本号在已签名的 `manifest.apiVersion` 中区分。

[bach-signed.xlplugin](../examples/bach-signed.xlplugin) 声明了 `standard` 档位，可离线验证和解析。示例使用独立的插件标识和演示公钥。

用 Node.js 24 和保存在项目之外的发布者私钥生成签名包。若还没有密钥，可用 `openssl genpkey -algorithm ED25519 -out /secure/location/source-key.pem` 创建，再单独备份并限制文件权限。

```sh
node sdk/examples/sign-source.mjs unsigned.xlplugin /secure/location/source-key.pem > signed.xlplugin
```

签名包为 `{"payload":"…","signature":{"publicKey":"…","value":"…"}}`。`payload` 是原普通包的 JSON 文本字符串。签名消息是 UTF-8 编码的 `XLMusic/source-plugin/v1\n` 加上解码后的 `payload` 字符串，包含其中的原始空白。`publicKey` 是 32 字节原始 Ed25519 公钥，`value` 是 64 字节签名，两者均用标准 Base64 编码。发布时经独立可信渠道发布插件标识和公钥。

宿主在检查、安装及运行签名插件时离线验签，并区分签名有效和应用配置中明确受信任的发布者。安装签名包后，本机按插件标识保留发布者公钥，后续安装要求使用该公钥。旧版无签名插件仍可安装，界面可以显示其签名状态。
