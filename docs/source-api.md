# macOS 播放源接口

UI 从 `apps/xl_music/lib/src/sources.dart` 导入。已有 `SourceStore(root, workerPath: ...)`、`inspect`、`install`、`list`、`setEnabled`、`uninstall` 和 `fetch(info, title, artist, quality)` 可继续使用。旧 `fetch` 只解析传入的音源，返回本地 `File`。

## 读取安装状态

- `SourceInfo.qualities` 是有序、不可变的 `List<String>?`。非空列表是插件声明的档位，UI 可按顺序展示。为 `null` 时可继续显示 `standard`、`high`、`lossless` 等现有选项，插件可自行处理。UI 应向宿主传入档位原值。
- `SourceInfo.permissions` 是不可变的权限列表。音源 v1 的权限为 `audio.resolve`，联网范围由 `hosts` 列出。
- `SourceInfo.signatureStatus` 取值为 `SourceSignatureStatus.unsigned`（未签名）、`verified`（签名有效，发布者未知）或 `trusted`（签名有效，发布者可信）。`publisherKey` 是签名使用的 Base64 Ed25519 公钥，未签名时为 `null`。签名损坏会产生检查失败。安装前仍需展示权限并征得用户同意。
- `SourceStore(..., trustedPublishers: {id: publicKey})` 接受应用配置中的发布者公钥，默认空。请通过独立可信渠道配置。安装过签名包的标识与公钥绑定，卸载会保留此绑定。
- 首次使用新版音源管理时，宿主为旧版已安装包记录现有文件摘要。迁移完成后，新放进安装目录的文件需要通过安装流程批准。
- `await store.inventory()` 返回 `SourceInventory`，内含 `sources`（可用的安装项，含停用）和 `issues`（单个损坏或无法检查的安装项）。`SourceIssue` 有 `id`、`enabled` 和中文 `message`。`store.uninstallBroken(issue)` 在重新确认文件仍是当时发现的故障项后卸载并清理其缓存。旧 `list()` 仍返回可用安装项。

## 按用户选择获取音频

```dart
final result = await store.fetchTrack(
  sources: [primary, ...userApprovedFallbacks],
  title: title,
  artist: artist,
  quality: quality,
  allowFallback: userEnabledFallback,
  useSystemProxy: userEnabledSystemProxyForThisRequest,
);
```

- 调用方按优先级传入已经选择的 `SourceInfo` 快照。默认只试第一项。只有 `allowFallback: true` 才逐个尝试后续项；宿主逐项校验已安装、已启用、批准的包未改变、域名已授权及所选音质受支持。重复 ID 只考虑首次出现。宿主沿用同一档位，不自动降档。
- 当曲目来自平台插件且带独有 ID 时，传入可选的 `trackId: SourceTrackId(sourceId, value)`。只有同 ID 的源可接收它；其他候选会跳过。跨源只适用仅含曲名和歌手的独立请求。
- `useSystemProxy` 默认为 `false`，应仅在用户明确同意本次操作时传入 `true`。macOS 和 Windows 上，只有已批准的 HTTPS 域名的 DNS 结果全部落在 `198.18.0.0/15` 时，宿主才使用系统为该 URL 启用的静态 `127.0.0.1` HTTP CONNECT 代理。代理必须使用合法端口。系统绕过规则仍然生效，未找到符合条件的代理时返回错误。宿主不执行 PAC、不读取代理凭据。
- 公网地址仍使用经过验证的直连，混合地址、其他内网和保留地址一律拒绝。CONNECT 后仍验证原 HTTPS 域名的证书，应用原有权限、重定向、音频格式和大小检查。代理授权只用于本次 `fetchTrack` 的网络请求，不保存为插件设置。旧 `fetch` 不使用代理。
- `SourceFetchResult` 公开 `file`、实际成功的 `source`、请求的 `quality`、`fromCache` 和尝试记录 `attempts`。UI 以 `result.source.name` 标注来源。音质值表示传给插件的请求档位。
- `SourceAttempt` 提供 `source`、`status`（`succeeded`、`skipped` 或 `failed`）和中文 `message`。所有候选都未成功时抛出 `SourceFetchException`，其 `message` 可直接显示，`attempts` 可用于逐项展示。每次回退前都有一次独立的权限检查。

## 缓存

- `await store.cacheStats()` 返回 `List<SourceCacheStats>`，每项有 `sourceId`、`files` 和 `bytes`。统计完整的音频文件。
- `await store.clearCache(sourceId: id)` 清理单个来源。省略参数清理所有音源缓存。卸载也会清理该来源的缓存。
- 每插件默认最多保存 64 项、共 256 MiB。缓存按获准的插件包、歌曲元数据、来源专用 ID 和音质隔离，写入完成后才发布。超限时优先删除最久未使用的缓存。音源缓存空间独立于本地曲库。

## 验证 macOS 系统代理

准备好本地 Dart SDK 和仓库的 Dart 依赖后，在仓库根目录运行以下命令。脚本复制 Release 包内的已签名 `xl-source-worker` 和仓库的 `sdk/examples/bach.xlplugin`，由带 Release 权限的临时沙盒宿主运行。默认离线验证示例包的检查、安装、加载与卸载。若系统没有 `timeout`，脚本使用 `gtimeout`。

```sh
./scripts/test-macos-proxy.sh /absolute/path/to/XLMusic.app
./scripts/test-macos-proxy.sh /absolute/path/to/XLMusic.app --online
```

显式传入 `--online` 时，`upload.wikimedia.org` 的 DNS 结果须全部属于 Fake-IP。本机须为该地址配置受支持的系统 HTTP CONNECT 代理，脚本通过它下载 Wikimedia Commons 的 CC0 巴赫示例（BWV 1007）。

0.2.0+2 候选 Release 包内的 worker 已用同一 Dart 测试入口在上述沙盒宿主中完成联调。默认请求拒绝 Fake-IP，开启代理后经 macOS CONNECT 下载了 8,025,732 字节的 Ogg 音频。第二次请求命中缓存，卸载清除了示例包和缓存。实测范围为这一个 CC0 示例与当时的 DNS、代理配置。
