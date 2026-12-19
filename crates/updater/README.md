# GitHub Releases 更新校验

客户端构建时固定 GitHub 仓库名和 Ed25519 公钥。公钥是 32 字节原始值的标准带填充 Base64，须独立于下载渠道配置。仓库和公钥尚未配置时应禁用更新。

1. 用 `manifest_url("owner/repo")` 构造 [GitHub 最新正式发布的附件地址](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases)。网络层限制响应为 256 KiB。
2. 调用 `check(manifest, public_key, current, target, repo)`，验证签名后再解析版本、纯文本公告与附件。版本采用 SemVer，不含前缀 `v`。只有比本机版本新的清单会返回 `Some(Update)`。缺少当前平台安装包或校验失败均返回错误。
3. 按 `Update.url` 下载到受控临时目录，在交给安装器之前调用 `update.verify_package(file)`。跨进程时保留原清单并重新执行 `check`，只传展示字段会丢失签名上下文。本库不下载或安装软件，不替代系统代码签名，也无法检测服务端持续返回旧清单的情况。

## 受保护的 CI 发布任务

先在无密钥的构建步骤中运行 `cargo build --locked -p xl-updater --example sign_release`。随后仅在受信任的发布步骤中设置 `XL_RELEASE_PUBLIC_KEY` 和受保护的 `XL_RELEASE_SEED`。后者是 32 字节 Ed25519 签名种子的标准 Base64，禁止进入应用、仓库、命令行参数或日志。

以下示例假设已准备好本次公告与完成系统签名的安装包，脚本在工作区根目录执行。

```bash
set -euo pipefail
set +x
printf '%s' "$XL_RELEASE_SEED" | target/debug/examples/sign_release \
  "$GITHUB_REPOSITORY" "${GITHUB_REF_NAME#v}" RELEASE-NOTES.md \
  macos-arm64=dist/XLMusic-macos-arm64.dmg \
  windows-x64=dist/XLMusic-windows-x64.exe \
  linux-x64=dist/XLMusic-linux-x64.AppImage \
  > xlmusic-update.json
```

将清单和原安装包按原文件名一起附加至 `v<版本号>` 对应的 GitHub Release，再发布为最新正式版。每个目标仅有一个安装包，例如 `macos-x64`、`android-arm64`。文件名限 ASCII 字母、数字、短横线、下划线和点，不以点开头或结尾。

清单外层包含 `payload` 字符串和 `signature`。签名覆盖 `XLMusic/manifest/v1\n` 加原始 payload 的 UTF-8 字节。payload 内的每个安装包另有独立签名，覆盖 `XLMusic/package/v1\n` 加 64 位小写十六进制 SHA-256 文本。两个前缀末尾均为单个 LF，签名均为标准 Base64。签名工具在输出前会使用预设公钥逐平台复核。

## Mac 私有发布

[私有发布指南](../../docs/private-releases.md) 包含密钥初始化、Flutter 和 Xcode 配置、Sparkle 2.11.0 打包、离线验签与显式发布步骤。设置正整数 `XL_RELEASE_BUILD` 时，签名器为 Mac 资产附加构建号、字节数和直接覆盖整个 ZIP 的 Ed25519 签名。客户端可通过 `Update::sparkle()` 读取已验证清单中的附加信息。旧清单继续使用已有校验流程。
