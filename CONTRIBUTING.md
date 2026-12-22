# 参与 XLMusic

请先搜索已有问题。报告故障时，写明应用版本、操作系统、重现步骤和预期结果。提出新功能时，说明具体使用场景，以及现有操作在哪里遇到困难。涉及安全或隐私的问题请走[私下报告流程](SECURITY.md)。

## 找到代码

| 修改内容 | 位置 |
| --- | --- |
| 播放、设置、界面与平台集成 | [Flutter 应用](apps/xl_music/) |
| 音乐记忆、推荐与互动 | [XL Sense](apps/xl_music/lib/src/sense/) |
| 歌词解析与匹配 | [歌词包](packages/lyrics/) |
| 曲库、插件运行时与更新工具 | [Rust 工作区](crates/) |
| 插件接口和示例 | [SDK](sdk/typescript/README.md) |

## 本地验证

按[环境说明](README.md#开始使用)准备工具链。从仓库根目录安装依赖并运行检查。

```sh
./scripts/xl deps
./scripts/xl check
```

开发时可以先跑相关测试。例如，修改设置页后可从仓库根目录运行以下命令。

```sh
cd apps/xl_music
flutter test --no-pub test/settings_transition_test.dart
```

涉及 macOS 原生集成时，从仓库根目录运行 `./scripts/xl mac-check`。修改 Rust 桥接接口后使用 `./scripts/xl bridge` 重新生成绑定，工具版本见[开发与测试](README.md#开发与测试)。

## 提交变更

- 从最新的 `main` 创建分支，每次提交聚焦一个改动。修复缺陷时加入能重现原问题的测试。
- 界面改动请检查窄窗口、深浅主题及中英文布局。附截图时遮盖个人资料。
- 使用模拟账号和合成数据。不要提交令牌、签名密钥、私人歌单、音乐文件或构建产物。
- 在合并请求中说明用户可见的变化、验证命令、未覆盖的平台以及数据迁移影响。新增依赖或素材请注明来源和许可证。

## 代码与素材许可

请确认你有权按 [GPL-3.0-only](LICENSE) 提交原创代码。引入第三方代码或素材时，保留原声明，注明上游版本和来源，并更新[第三方声明](THIRD_PARTY_NOTICES.md)。请勿上传未经授权的录音、歌词或封面。

发布修改版请注明变更及日期，并遵守[品牌使用说明](BRANDING.md)。应用通过 Flutter 自动收录[应用许可文件](apps/xl_music/LICENSE)，其中的 GPL 正文应与仓库根目录一致。
