# 平台与界面插件开发指南

桌面版 XLMusic 接受 UTF-8 JSON 格式的 `.xlplugin` 文件。v2 可以通过 `platform` 接入一个音乐平台，通过 `contributes` 增删或调整已有功能入口，也可以在同一个包中组合这两种扩展。原有 [v1 音源](../sdk/typescript/README.md#v1-音源) 继续使用独立的点歌流程。

要给本地曲库增加自动分类，请参阅[本地歌曲 AI 分类插件开发指南](classifier-plugin.md)。可直接安装[分类示例](../sdk/examples/classifier.xlplugin)试用。分类插件独立打包，专用的 `open.classifier` 命令和分类权限仅用于该类型。

## 先试两份插件

进入「设置 → 插件中心 → 本地插件 → 安装插件」，选择下表中的文件，核对来源、权限和界面改动后点「安装并启用」。这两份示例均未签名，建议直接使用本仓库的文件。

| 示例 | 启用后怎样检查 |
| --- | --- |
| [精简工作区](../sdk/examples/studio.xlplugin) | 侧栏新增「专辑」、隐藏「最近播放」。有个人歌单时，其页签改为「我的歌单」。打开歌曲菜单可选「搜索歌手」。停用后检查原来的入口和历史记录。 |
| [弦音示例](../sdk/examples/strings.xlplugin) | 在「歌单」选蓝色 **ST** 标识，打开「大提琴独奏」。可以从「推荐歌单」「每日推荐」「我喜欢的」或全局搜索 `Chris` 找到同一录音，点歌曲菜单的「同一演奏者」查看相关歌曲。 |

「弦音示例」只收录一首《前奏曲 · BWV 1007》。喜欢、推荐等均为包内演示数据，不连接真实账号。目录、搜索和菜单可离线使用。首次播放需访问 `upload.wikimedia.org`。录音由 Chris 演奏，来源和 CC0 授权见[原录音说明](../sdk/typescript/README.md#试用)。

## 只改界面

用文本编辑器保存以下内容为 `albums.xlplugin`，即可添加一个直达本地专辑的侧栏入口。纯界面插件只声明 `ui.extend`，必须保留空的 `hosts` 数组和空的 `code` 字符串。

```json
{
  "manifest": {
    "apiVersion": 2,
    "id": "org.example.albums",
    "name": "专辑入口",
    "version": "1.0.0",
    "hosts": [],
    "permissions": ["ui.extend"],
    "contributes": [
      {
        "slot": "navigation",
        "op": "add",
        "id": "albums",
        "label": "专辑",
        "icon": "album",
        "command": "open.albums",
        "position": 1
      }
    ]
  },
  "code": ""
}
```

若使用 TypeScript，可调用 [`packageWorkspace({ id, name, version, contributes })`](../sdk/typescript/platform.ts) 生成上述格式。平台插件也能在同一份清单中声明 `ui.extend` 和 `contributes`。

每个包最多声明 16 项改动。每个 `(slot, id)` 组合只能出现一次。显示名称最多 16 个字符。位置 `position` 为 0 至 31 的整数，0 表示第一项。

### 多个插件如何一起生效

播放器从当前可用的内置入口开始，按插件 ID 的字典升序、包内声明顺序逐条应用改动。安装先后不影响顺序。停用或卸载一个插件后，播放器重新应用其余插件的规则。

- 修改只覆盖填写的字段。两个插件修改同一字段时，后者生效。移除优先于修改。若目标入口当前不可用，播放器跳过对应的修改和移除。
- 位置按操作时的列表计算。省略位置时，新增项追加到末尾，修改项保留原位置。位置超过当前列表长度时追加到末尾。连续向位置 0 插入两项，后插入的排在最前。
- 不同插件可以使用相同的新增 ID。宿主以 `插件ID:新增ID` 区分它们。插件不能修改或移除其他插件新增的入口。

| 操作 | 必填字段 | 作用 |
| --- | --- | --- |
| `add` | `slot`、`op`、`id`、`label`、`icon`、`command` | 新增入口。可选 `position`。新 ID 匹配 `[a-z][a-z0-9_-]{0,31}`，不能占用同一位置的内置 ID。不同插件的新增项按插件 ID 隔离。 |
| `modify` | `slot`、`op`、内置 `id`，再提供 `label`、`icon`、`position` 中至少一项 | 改名称、图标或排序，保留原功能。 |
| `remove` | 仅 `slot`、`op`、内置 `id` | 移除功能入口，保留用户数据。停用或卸载后撤销该包的改动。 |

| 扩展位置 `slot` | 可调整或移除的内置 ID | 可新增的命令 `command` |
| --- | --- | --- |
| `navigation` 侧栏 | `library`、`favorites`、`playlists`、`history`、`search` | `open.albums`、`open.artists`、`open.queue`、`open.player`、`play.shuffle`、`open.platformPlaylists`、`open.platformFavorites` |
| `playlistTabs` 歌单页签 | `playlists`、`daily`、`recommendations`、`local` | 只支持调整和移除。新增平台内容使用下文的 `library.*` 权限。 |
| `trackMenu` 歌曲菜单 | `playNext`、`addToPlaylist`、`moveUp`、`moveDown` | `copy.title`、`copy.artist`、`copy.track`、`search.artist`、`search.title`、`search.album` |

`play.shuffle` 会在用户点击时随机播放本地曲库并替换队列。`open.platformPlaylists` 和 `open.platformFavorites` 只允许用于本包声明的 `library.playlists` 和 `library.favorites`。复制、搜索、导航等命令由播放器执行，界面插件不能读取剪贴板或捕获点击事件。设置和插件管理始终保留。

图标 `icon` 可选 `album`、`artist`、`music`、`heart`、`playlist`、`history`、`search`、`queue`、`play`、`shuffle`、`star`、`clock`、`copy`、`sparkles`、`radio`、`next`、`folder`。

## 接入音乐平台

从 [strings.mts](../sdk/examples/strings.mts) 开始，使用 [`packagePlatform(info, handler)`](../sdk/typescript/platform.ts) 输出一个 v2 包。一个包注册一个平台。修改 `info.id`、`name` 和 `platform`，再按需声明权限。编辑时用 TypeScript 类型提示，发布前用下面的离线命令校验实际生成的包。

| 字段 | 要求 |
| --- | --- |
| `id` | 稳定且唯一的反向域名式标识，最多 128 字节，首字符为小写字母。每段由小写 ASCII 字母、数字和段内短横线组成。与 v1 音源共用安装标识。 |
| `name`、`version` | 平台显示名最多 64 字符，版本用 SemVer。 |
| `platform.badge`、`platform.color` | 必填的 1 至 3 位大写字母或数字，以及 `#RRGGBB` 颜色，用于来源识别。 |
| `platform.iconPng` | 可选。静态正方形 PNG 的标准 Base64 字符串，无 data URL 前缀。边长 16 至 256 像素，图片最多 12 KiB。解码失败时显示缩写。 |
| `platform.actions` | 可选。1 至 4 个 `{id, title}`，与 `track.actions` 一同声明。ID 格式同新增入口，标题最多 16 字符。ID 和标题各自唯一。 |
| `hosts` | 声明了 `catalog.fetch`、`artwork.fetch` 或 `audio.resolve` 时填 1 至 8 个互不重复的小写 ASCII 完整域名，逐个声明子域名。其余情况用 `[]`。 |
| `qualities` | 仅 `audio.resolve` 可选填。1 至 16 个不同档位，各含 1 至 32 个 ASCII 字母、数字、短横线或下划线。平台点播默认请求 `standard`，若所列档位中没有 `standard` 则使用首项。 |

### 账号插件与外部平台

播放器内置的六个账号适配器与外部平台使用相同的 v2 功能名、查询和来源展示规则。[账号清单](../apps/xl_music/lib/src/account_plugins.dart)声明平台信息、绑定方式和权限。[平台目录](../apps/xl_music/lib/src/platform_catalog.dart)在实际授权允许时才分发对应请求。可用范围见[平台对照表](accounts.md#平台范围)。例如，汽水可以出现在个人歌单、我喜欢的和推荐歌单中，酷狗直连显示个人歌单，两者都不会出现在不支持的每日推荐中。

账号插件随应用编译，在「插件中心 → 平台账号」安装、启停、登录和卸载。内置标识依次为 `org.xlmusic.account.apple`、`org.xlmusic.account.spotify`、`org.xlmusic.account.netease`、`org.xlmusic.account.qq`、`org.xlmusic.account.kugou`、`org.xlmusic.account.soda`。外部包不能占用这些标识、读取已登录的账号、复用原生授权或直接接管其他平台的请求。新平台请用自己的 ID、域名和图标，从下表选择已实现的能力。可在[图标对照](platform-icons.md)中查看原生资源与外部图标的展示规则。

### 功能与权限

平台至少声明一项 `library.*` 或 `search.tracks`。权限不能重复。只实现浏览时无需声明播放权限。这里的喜欢、歌单和推荐是该插件提供的只读内容。插件没有内置平台的登录信息，也不接管已有账号。

| 权限 | 请求 `operation` | 返回内容 |
| --- | --- | --- |
| `library.playlists` | `playlists`，以及 `section: "playlists"` 的 `tracks` | 个人歌单和详情歌曲 |
| `library.recommendations` | `recommendations`，以及 `section: "recommendations"` 的 `tracks` | 推荐歌单和详情歌曲 |
| `library.favorites` | `favorites` | 喜欢的歌曲 |
| `library.daily` | `daily` | 每日推荐歌曲 |
| `search.tracks` | `search` | 按全局搜索词匹配的歌曲 |
| `search.artists` | `artists` | 按全局搜索词匹配的歌手，须同时声明 `search.tracks` |
| `track.actions` | `action` | 本平台曲目自定义菜单项返回的歌曲 |
| `audio.resolve` | `resolve` | 本平台曲目的 HTTPS 音频直链字符串 |
| `catalog.fetch` | 适用于上述曲库操作，排除 `resolve` | 允许每页一次公开 JSON 请求 |
| `artwork.fetch` | 可在条目里设置 `coverUrl` | 允许宿主从已批准域名获取 JPEG 或 PNG 封面 |

### 请求与结果

除 `resolve` 外，每次调用都收到 `operation`、`offset` 和 `limit`。偏移量为 0 至 10000，每页为 1 至 50 项。歌单详情额外收到 `section` 和 `playlistId`，歌曲或歌手搜索收到 `query`，自定义曲目操作收到 `trackId` 和 `actionId`。搜索词非空，最多 1024 个 UTF-8 字节。只传该操作要求的字段。

返回一个对象 `{items, nextOffset?, personalized?}`。每页最多 128 KiB，条目数不得超过 `limit`。下一页用大于当前偏移且不超过 10000 的整数，最后一页省略 `nextOffset` 或赋值 `null`。没有匹配项可返回 `{items: []}`。仅在确有个性化推荐时设置 `personalized: true`。

- 每个条目都要有非空的 `id` 和 `name`。ID 为最多 256 个 UTF-8 字节的字符串，同一首歌应在所有栏目中使用相同的 ID。
- `name`、`subtitle`、`album` 各限 512 个 UTF-8 字节，文本不允许控制字符或双向格式控制符。歌曲用 `subtitle` 填写歌手。缺少专辑或时长时省略可选字段。
- `durationMs` 使用毫秒整数，范围 0 至 2147483647。`coverUrl` 限 2048 字节。
- 解析音频时，参数为 `{operation: "resolve", title, artist, quality, trackId?}`。请求不含分页和网络响应。平台点播只向原插件传递该曲目的 ID，不跨平台回退。按曲目 ID 严格匹配，无法提供时抛出异常。直链限 8192 字节，格式和大小限制见 [v1 音源说明](../sdk/typescript/README.md#开发和测试)。

### 从公开 JSON 读取歌曲

[catalog.mts](../sdk/examples/catalog.mts) 演示将 `{songs: [{key, title, artist}], hasMore}` 转成一页搜索结果。示例域名 `music.example.org` 仅作占位。接入时将清单、函数中的域名和响应字段一起改成获准使用的公开服务。

1. 第一次调用按搜索词和分页信息生成 `{url: "https://…"}`。全局搜索词可能包含私人信息，启用此类插件前请确认域名和用途。
2. 播放器核对 `catalog.fetch` 和域名，代发一次匿名 HTTPS GET。服务应返回 HTTP 200 和 `application/json` 或 `application/*+json`，响应最多 256 KiB。
3. 播放器重新调用同一函数，并附上 `response` 字段。用 `JSON.parse(request.response)` 解析原始 UTF-8 JSON 字符串，返回页面。第二次调用不能再申请网址。

## 编辑器补全与校验

[xlplugin.schema.json](../sdk/typescript/xlplugin.schema.json) 是独立的 JSON Schema Draft 7 文件，覆盖 v1 音源、v2 平台、纯界面插件、组合插件、本地音乐分类插件和签名封套。以仓库根目录作为 VS Code 工作区时，可将下面两项合并进 `.vscode/settings.json`。在独立项目中使用时，复制 Schema 并按实际位置调整 `url`。

```json
{
  "files.associations": { "*.xlplugin": "json" },
  "json.schemas": [
    { "fileMatch": ["*.xlplugin"], "url": "./sdk/typescript/xlplugin.schema.json" }
  ]
}
```

请在编辑器中关联文件。直接给插件增加 `$schema` 字段会被宿主拒绝。编辑器可在保存前标记无效版本、未知字段、命令与扩展位置不符、权限缺失等问题。例如，在纯界面插件中将 `open.albums` 改成 `open.platformPlaylists` 会失败，因为该命令需要本包提供歌单平台和 `library.playlists` 权限。

签名之前先检查普通包。Schema 只能检查封套的形状和编码格式，无法校验文本中的清单或签名。文件的 UTF-8 字节数、重复 JSON 键、重复的 `(slot, id)`、操作标题冲突、PNG 尺寸和签名有效性等以 `xl-source-worker` 检查为准。

## 离线开发与验证

在仓库根目录使用 Node.js 24 和本机 Rust 工具链。先构建插件进程。可以跳过生成步骤直接使用仓库中的现成插件。仅运行自己编写或已审阅的打包脚本，检查陌生 `.xlplugin` 时直接用下面的检查命令。

```sh
cargo build --locked -p xl-source-worker
node sdk/examples/strings.mts > strings.xlplugin
node sdk/typescript/check-plugin.mjs sdk/examples/studio.xlplugin
node sdk/typescript/check-plugin.mjs strings.xlplugin '{"action":"catalog","operation":"playlists","offset":0,"limit":20}'
node sdk/typescript/check-plugin.mjs strings.xlplugin '{"action":"catalog","operation":"tracks","section":"playlists","playlistId":"cello","offset":0,"limit":20}'
node sdk/typescript/check-plugin.mjs strings.xlplugin '{"action":"resolve","title":"前奏曲 · BWV 1007","artist":"Chris","quality":"standard","trackId":"bwv1007-prelude-chris"}'
node --test sdk/typescript/platform.test.mjs sdk/typescript/schema.test.mjs
```

只传文件名时，[检查命令](../sdk/typescript/check-plugin.mjs) 读取清单并验签，不执行插件函数。追加请求时，工具先检查包，再用新的 `xl-source-worker` 进程模拟调用。可在文件名前加 `--worker /path/to/xl-source-worker` 指定本机可信的程序。请求写为 `-` 时从标准输入读取。工具会加入 `package` 字段，不安装插件，不访问任何返回的网址。

打包、验包和模拟调用均无需安装 npm 依赖。测试始终用插件进程检查有效包和错误包。若本机能解析 `ajv` 模块，测试还会对同一批样例执行 Draft 7 校验。建议维护 Schema 时使用 Ajv 8。

下列命令先打印准备请求的地址，再模拟服务器回复。第二条调用应返回曲目 `BWV 1007` 和 `nextOffset: 1`。

```sh
node sdk/examples/catalog.mts > feed.xlplugin
node sdk/typescript/check-plugin.mjs feed.xlplugin '{"action":"catalog","operation":"search","query":"Bach","offset":0,"limit":1}'
node sdk/typescript/check-plugin.mjs feed.xlplugin - <<'JSON'
{
  "action": "catalog", "operation": "search", "query": "Bach", "offset": 0, "limit": 1,
  "response": "{\"songs\":[{\"key\":\"1\",\"title\":\"BWV 1007\",\"artist\":\"Chris\"}],\"hasMore\":true}"
}
JSON
```

## 发布、更新和停用

- **打包**　`code` 保存独立同步函数的源码。每次调用使用新的 QuickJS 上下文。把常量和辅助函数写在函数体内。脚本没有导入、文件、套接字、Node API、定时器或异步任务队列。堆上限 8 MiB，栈上限 256 KiB，150 ms 协作中断，宿主进程超时为 4 秒。
- **网络**　域名必须与清单完全一致。拒绝用户信息、显式端口、地址片段、重定向和非公网目的地址。安装时列出的域名覆盖整个插件，发布前请核对所有请求。包内代码和清单可被查看，请勿写入 API Key、Cookie 或私有访问地址。
- **签名**　普通包和签名包均不得超过 256 KiB。运行 `node sdk/examples/sign-source.mjs strings.xlplugin /secure/location/source-key.pem > strings-signed.xlplugin`。私钥保存在工程之外。签名封套沿用 [Ed25519 发布者签名](../sdk/typescript/README.md#发布者签名)，签名域仍为 `XLMusic/source-plugin/v1\n`。签名有效只表示包与公钥相符。建议独立发布插件 ID 和公钥供用户核对。
- **安装与更新**　用户确认后，播放器保存已批准文件的摘要、扩展权限记录和签名包的发布者公钥。更新时先卸载旧版，再选择新版并核对改动。卸载保留公钥绑定。直接替换已安装文件或沿用旧版音源的批准记录不能授权新权限。
- **停用与卸载**　停用后撤销本包的命令和界面改动，移除其平台来源并丢弃失效的在途结果。重新启用时重新注册。卸载还会清理该包的音频缓存。移除历史或歌单入口不会删除本地记录、歌单或原文件。
