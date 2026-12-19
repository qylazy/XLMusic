# 开发一个本地歌曲 AI 分类插件

[本地歌曲 AI 分类](../sdk/examples/classifier.xlplugin) 是一份可以直接安装的 v2 桌面插件。它新增「AI 分类」入口，按曲风、情绪、场景或语种整理本地歌曲。分类先生成预览，用户可以逐首纠正，再选择要创建的本地歌单。

想先看效果，可以直接跳到[安装与试用](#安装与试用)。想自己开发，从[完整源码](../sdk/examples/classifier.mts)或下方的最小示例开始。所有命令均在 XLMusic 仓库根目录执行。

## 1. 分清播放器和插件各自做什么

| 阶段 | 播放器负责 | 插件负责 |
| --- | --- | --- |
| 安装 | 检查包、权限与签名，用户确认后注册一个入口 | 声明名称、图标和位置 |
| 展示维度 | 调用 `describe`，按返回内容渲染界面 | 给出维度和候选标签 |
| 开始分类 | 由用户选择本地范围、维度和是否使用 AI，按每批最多 24 首处理 | 接收每首的歌名、歌手、专辑和可选建议，返回一个标签或 `null` |
| 审核与创建 | 展示预览、允许改分类，按用户选择新建本地歌单 | 无写入操作 |

分类插件独立打包，权限固定为 `ui.extend`、`library.metadata`、`ai.classify`、`playlists.create`，顺序不限。清单的 `hosts` 为 `[]`，省略 `platform` 和 `qualities`。`contributes` 只能有一条 `navigation` 的 `add` 声明，命令固定为 `open.classifier`。这些字段均由 [`packageClassifier`](../sdk/typescript/classifier.ts) 生成。普通平台和纯界面插件不能调用这条命令。

脚本没有网络、文件或播放器控制权，拿不到路径、音频、账户、API Key、原始模型回复或其他歌单的内容。离线模式只在本机运行规则。

开启「AI 辅助」并主动开始后，播放器按选定维度和候选标签，向已配置的 AI 服务提交需要处理的歌曲资料。使用远程服务时，歌名、歌手和专辑会离开本机，可能产生费用或消耗模型额度。请先核对服务、范围和预计请求次数。插件无法指定模型地址、填写任意提示词或自行调用 AI。

已完成的分类按插件、维度、歌曲资料和 AI 配置在当前会话内复用，最多保存 50,000 项。更改分类维度或切换模型会重新计算相应项目。停用、卸载或退出应用后清除这份内存缓存。已保存的歌单独立保留。

## 2. 写一个最小插件

将以下内容保存为仓库根目录的 `editions.mts`。它添加「版本分类」入口，区分现场和录音室版本。改成自己的 ID 后即可与完整示例同时安装。

```ts
import { packageClassifier } from './sdk/typescript/index.ts'

console.log(packageClassifier({
  id: 'org.example.editions',
  name: '按版本分类',
  version: '1.0.0',
  entry: { id: 'editions', label: '版本分类', icon: 'album', position: 2 },
}, request => {
  if (request.operation === 'describe') {
    return { modes: [{ id: 'edition', title: '版本', labels: ['现场', '录音室'] }] }
  }
  if (request.mode !== 'edition') throw new Error('Unknown mode')
  const labels = request.tracks.map(({ title, album }, index) => {
    const guess = request.predictions?.[index]
    if (guess != null) return guess
    const metadata = title + ' ' + album
    const live = /现场版|演唱会|\blive\b/i.test(metadata)
    const studio = /录音室版|\bstudio version\b/i.test(metadata)
    if (live === studio) return null
    return live ? '现场' : '录音室'
  })
  return { labels }
}))
```

打包函数把处理函数的源码写入 JSON。函数每次在新的 QuickJS 环境中同步执行，请把所需常量和辅助函数放进函数体，避免依赖外部变量、导入或上次调用的状态。不要把密钥或私人数据写入包内。

### 接口约定

- **`describe`** 收到 `{operation: "describe"}`，返回 `{modes: [{id, title, labels}]}`。声明 1 至 6 个维度，各维度的 ID 和标题分别唯一。ID 匹配 `[a-z][a-z0-9_-]{0,31}`。每个维度有 2 至 16 个互不重复的标签。标题及标签长度为 1 至 16 个字符，首尾不留空白。请保留「待确认」「未分类」供宿主表达没有可靠结果的情况。
- **`classify`** 收到 `{operation: "classify", mode, tracks, predictions?}`。`mode` 取前述 ID。`tracks` 含 1 至 24 个对象，每个对象仅有 `title`、`artist`、`album` 三个字符串。各字段允许空串，最长 256 个 UTF-8 字节，禁止控制字符与双向格式控制符。
- **建议和结果** 如果提供 `predictions`，它与歌曲列表等长，逐项为当前维度中的精确标签或 `null`。返回 `{labels: [...]}`，长度、顺序与歌曲一一对应。不要过滤空值、排序、增加解释字段或返回自定义的占位字符串。无法决定就填 `null`。插件进程会在每次分类前重新读取该包的维度声明，再校验建议和输出。
- **完整示例的规则** 优先采纳通过验证的非空 AI 建议。没有建议时只检查歌名和专辑，恰好命中一个标签才采用。只有 Live 标记的歌曲不会被当成某种曲风。语种依据明确标注，例如 Cantonese 和 English Version，歌手姓名和歌名所用的文字不作为语种依据。不同维度可以对同一线索采用不同规则。

## 3. 打包并离线验证

使用 Node.js 24 和本机 Rust 工具链。只运行自己编写或已查看的打包脚本。已有编译好的插件进程时，可以略过 Cargo 命令。

```sh
cargo build --locked -p xl-source-worker
node editions.mts > editions.xlplugin
node sdk/typescript/check-plugin.mjs editions.xlplugin
node sdk/typescript/check-plugin.mjs editions.xlplugin '{"action":"describe"}'
node sdk/typescript/check-plugin.mjs editions.xlplugin '{"action":"classify","mode":"edition","tracks":[{"title":"版本 A [Live]","artist":"A","album":""},{"title":"版本 B","artist":"B","album":""}]}'
```

只传文件时，检查命令调用 `inspect` 检查清单和签名，不执行插件。模拟请求使用 `action` 字段，工具自动加入包内容，插件进程把动作转为函数参数中的 `operation`。最后一条应返回 `{"labels":["现场",null]}`。

下面复现完整示例并模拟 AI 建议。第一批未提供建议，第二批在相同位置传入一个空值和一个合法建议。

```sh
node sdk/examples/classifier.mts > classifier.xlplugin
node sdk/typescript/check-plugin.mjs classifier.xlplugin
node sdk/typescript/check-plugin.mjs classifier.xlplugin '{"action":"describe"}'
node sdk/typescript/check-plugin.mjs classifier.xlplugin '{"action":"classify","mode":"genre","tracks":[{"title":"夜曲","artist":"A","album":"Jazz Session"},{"title":"无标签","artist":"B","album":""}]}'
node sdk/typescript/check-plugin.mjs classifier.xlplugin '{"action":"classify","mode":"genre","tracks":[{"title":"夜曲","artist":"A","album":"Jazz Session"},{"title":"无标签","artist":"B","album":""}],"predictions":[null,"流行"]}'
node --test sdk/typescript/classifier.test.mjs sdk/typescript/schema.test.mjs
```

预期分别返回 `{"labels":["爵士",null]}` 和 `{"labels":["爵士","流行"]}`。把第二个建议改成场景标签「通勤」，插件进程应拒绝整个请求。这些操作不会安装插件、读取真实曲库、连接模型或创建歌单。

## 安装与试用

1. 在「设置 → 插件中心 → 本地插件 → 安装插件」选择 [classifier.xlplugin](../sdk/examples/classifier.xlplugin) 或自己打包的文件。仓库示例未签名，请核对来源、四项权限及将要增加的入口，再点「安装并启用」。
2. 打开侧栏「AI 分类」，选择分类范围和一个维度。先关闭「AI 辅助」，点击「开始离线分类」。离线规则遇到无标签、线索冲突等情况会留下「待确认」，这是预期结果。
3. 如需使用模型，在分类页点「连接 AI」，或在「设置 → AI 服务」[配置并测试服务](player-settings.md#连接-ai-服务)。回到分类页，打开「AI 辅助」，检查预估请求数后点「开始 AI 分类」。有缓存时可勾选「重新分析已缓存的 X 首」。处理时可点「停止分类」，之后点「继续分类」。
4. 在「分类预览」点击分组查看曲目，用歌曲旁的下拉菜单纠正标签，特别留意「待确认」中的歌曲。窄窗口可从顶部切换分组。
5. 勾选想保存的分组，点「创建歌单」。完成后点「查看歌单」，也可在「歌单 → 本地歌单」查看结果，例如「AI · 爵士」。原音频文件和云端收藏保持不变。

## 发布、停用与卸载

发布前检查最终的 `.xlplugin`，包括签名封套在内最多 256 KiB。第三方发布建议使用[发布者签名](../sdk/typescript/README.md#发布者签名)。更新同一 ID 前先卸载旧版，已绑定的签名公钥继续生效。

回到「设置 → 插件中心 → 本地插件」停用时，分类入口消失。重新启用可恢复入口。卸载会移除插件，已创建的本地歌单仍由用户管理。
