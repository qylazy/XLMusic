# 平台图标

账号卡片、安装确认、扫码登录、曲库筛选、歌单与歌曲标题共用 [AccountPlatformIcon](../apps/xl_music/lib/src/account_ui.dart)。内置平台从 [assets/platforms](../apps/xl_music/assets/platforms/) 加载本地图标。查看界面时无需联网获取标识。默认封面不叠加来源角标，来源放在标题旁，悬停可查看名称。

## 素材来源

2026 年 12 月 20 日核对。下列图标仅用于标明音乐服务和内容来源，商标与图像归相应权利人所有。

| 平台 | 核对入口 | 项目文件 | 原图 |
| --- | --- | --- | --- |
| 网易云音乐 | [Mac App Store](https://apps.apple.com/cn/app/id944848654) | [netease-music.png](../apps/xl_music/assets/platforms/netease-music.png) | [100 × 100](https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/70/94/86/7094863e-100e-bd48-d801-6338d6f56be6/163Music.png/100x100bb.png) |
| QQ 音乐 | [Mac App Store](https://apps.apple.com/cn/app/id595615424) | [qq-music.png](../apps/xl_music/assets/platforms/qq-music.png) | [100 × 100](https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/58/d1/f3/58d1f34b-3c48-b75e-8659-91145472ae03/AppIcon-0-0-85-220-0-5-0-2x.png/100x100bb.png) |
| 酷狗音乐 | [App Store](https://apps.apple.com/cn/app/id472208016) | [kugou-music.png](../apps/xl_music/assets/platforms/kugou-music.png) | [100 × 100](https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/88/4c/c7/884cc736-acb8-a199-f111-814f8f41e209/AppIcon-0-0-1x_U007epad-0-1-85-220.png/100x100bb.png) |
| 汽水音乐 | [官网](https://www.qishui.com/) | [soda-music.png](../apps/xl_music/assets/platforms/soda-music.png) | [165 × 165](https://lf-luna.qishui.com/obj/music-luna-fe/luna/home/1.0.0.310/favicon.png) |
| Apple Music | [App Store](https://apps.apple.com/us/app/id1108187390) | [apple-music.png](../apps/xl_music/assets/platforms/apple-music.png) | [100 × 100](https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/ef/cf/1e/efcf1ef2-c20a-0363-c9eb-4f1de6bad7ec/musicValkyrie-0-0-1x_U007epad-0-1-0-85-220.png/100x100bb.png) |
| Spotify | [App Store](https://apps.apple.com/us/app/id324684580) | [spotify-music.png](../apps/xl_music/assets/platforms/spotify-music.png) | [100 × 100](https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/b6/7e/e9/b67ee97c-2d08-5e8d-b010-730e05436421/AppIcon-0-0-1x_U007epad-0-1-0-0-85-220.png/100x100bb.png) |

## 维护

- App Store 图标采用对应条目的 `artworkUrl100`，向同一地址请求 PNG 版本。汽水音乐采用官网的 `rel="icon"`。如原图链接变化，可从对应条目再次核对名称、开发者与图标。
- 网易云音乐和 QQ 音乐的 macOS 图标四周各有 10 像素透明边距，显示时放大至 1.25 倍，再统一裁切圆角。换图时需重新检查留白与深浅色对比。
- 外部平台插件继续使用自身的 `iconPng`。图标缺失或不可用时，显示插件声明的文字徽标和底色。详见[平台插件说明](platform-plugins.md)。
- 在 `apps/xl_music` 运行 `flutter test --no-pub test/account_ui_icons_test.dart` 检查本地图片、实际显示尺寸、来源提示和插件回退。设置 `XL_FRAME_DIR` 可导出深浅色图标对照图。
