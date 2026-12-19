# 汽水音乐账号接入调研

2026-12-18 · XLMusic · macOS

开源项目已有两种扫码入口。手机上该用哪个 App，取决于平台为本次登录签发的二维码。本次在 Mac 上直连汽水服务，返回的提示要求用已登录的 **抖音 App** 扫码。仅有汽水账号的用户能否通过这个入口登录，尚未验证。

## 可以参考哪些实现

| 项目 | 登录方式和证据 | 对 XLMusic 的意义 |
| --- | --- | --- |
| [Qipao](https://github.com/williamcachamwri/Qipao/blob/8fc2c23b84cc90c657a2325f9bb2ecc6276622c2/Docs/qr-authentication.md) | [Swift 实现](https://github.com/williamcachamwri/Qipao/blob/8fc2c23b84cc90c657a2325f9bb2ecc6276622c2/Packages/QipaoCore/Sources/QipaoCore/Auth/QipaoPassportQRController.swift)管理二维码、手机确认、过期和额外验证。 | 参考原生 Mac 会话的生命周期，保留平台下发的原始扫码地址。 |
| [MyGo Music 汽水插件](https://github.com/lane128/mygo-music-qishui/blob/dfdc0083f90d668947bb9f83fb1f2f6cb356863e/README.md#登录与使用) | 用汽水音乐 App 扫码。其 [macOS 修复](https://github.com/lane128/mygo-music-qishui/pull/5)说明了用户同意后仍可能遇到额外安全验证。 | 把扫码与授权成功分开。平台若要求验证，应交给用户操作官方验证界面。 |
| [SodaM](https://github.com/sodahub-org/sodam/blob/6895b29ac7ad6c83ef66d0ffe65d69a1be5fd057/crates/sodam/src/views/login.rs) 和 [libresoda](https://github.com/sodahub-org/libresoda/blob/b60422e7f49b28ba9d9851e73aa92d79661d9c72/docs/QR-LOGIN.md) | 前者使用汽水音乐 App 扫码，后者记录了手机确认、限流和额外验证的实测差异。 | 收到扫码事件后仍有可能登录失败，不能提前保存会话或显示个人信息。 |
| [guowenye/qishui-api](https://github.com/guowenye/qishui-api/blob/e409c10fe7441a10d370da7da61d62bbc1e5126c/src/qishuiClient.js#L498-L559) | [项目说明](https://github.com/guowenye/qishui-api#登录态与敏感信息)记录抖音扫码。源码提供取码、状态、本人资料和个人歌单的分步请求。 | 参考请求和结果判断。XLMusic 采用本机直连，无需架设该项目的 Node 服务或上传凭据。 |
| [Folia 早期实现](https://github.com/chthollyphile/folia-major/pull/760) | 提交者记录了抖音扫码及 macOS 上的恢复和曲库试用。[v0.7.22](https://github.com/chthollyphile/folia-major/releases/tag/v0.7.22) 内置该功能。[原上游](https://github.com/GSQZ/qishui-music-api)归档后，Folia 从 [v0.8.3](https://github.com/chthollyphile/folia-major/releases/tag/v0.8.3) 起移除了内置汽水音源。 | 可参考交互与账号隔离。旧版实测不能代表当前主线的支持范围。 |

另外两份独立的源码可用于核对边界条件。[music-lib 的 Go 实现](https://github.com/guohuiyuan/music-lib/blob/1a25445d111f9d7605f5131a42001a9b977873d1/soda/login.go)按次管理轮询间隔。[meting-api 的汽水实现](https://github.com/myedunote/meting-api/blob/d21ac706f96a84ff8baa659f7d21092416bdb897/src/providers/qishui/qr.js)区分了临时限流和二维码过期。两者均只做源码对照。

## 本机实测与验收边界

- 未读取用户账号。向汽水官方域名请求一次登录二维码后，首次查询状态为 `new`，表示等待扫码。另一次在内存中比对图像，Apple Vision 从原图、136 像素和 180 像素三种尺寸解出的地址都与平台返回的原始地址相同。未展示或保存真实二维码。
- 未携带登录会话读取本人资料和个人歌单，两项都得到 HTTP 200 和业务错误码 `1000016`。资料接口指明需要重新登录。客户端必须检查业务结果，不能只判断 HTTP 状态。
- 真实账号验收须覆盖手机确认、本人资料校验、歌单与歌曲读取、重启恢复和退出清理。额外验证、网络中断和取消都不能产生新的已登录状态。能登录账号也不代表获得音频播放权限。

操作和其他平台的差异见[账号使用说明](accounts.md)。
