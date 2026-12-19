| Before | After | Why |
| --- | --- | --- |
| 快切页面时，多个旧页面可以同时留在界面上 | [页面切换](../apps/xl_music/lib/src/motion.dart#L252) 最多保留一个退场页，移交焦点后立即停用旧页的点击和读屏。常规切换向上平移 6 px 并淡入，搜索入口直接聚焦 | 连续切换时可立刻操作新页面 |
| 侧栏跨组移动容易产生长距离拖影 | [侧栏](../apps/xl_music/lib/src/home.dart#L1786) 中选中和悬停各自独立，鼠标离开后重置轨迹。搜索和插件页共用[单个滑块](../apps/xl_music/lib/src/motion.dart#L48) | 当前所在页面始终清楚 |
| 歌单页签逐帧改变布局，封面按钮在隐去时仍可触发 | [歌单页签](../apps/xl_music/lib/src/cloud_collection.dart#L226) 只平移、拉伸底色。[专辑和歌手](../apps/xl_music/lib/src/collection_page.dart#L4170) 封面悬停放大至 1.025 倍，隐藏的播放按钮停止接收点击，键盘和触屏仍可访问 | 移动过程中点击范围固定 |
| 当前歌曲变化时，操作项数量影响列宽 | [统一列宽](../apps/xl_music/lib/src/collection_page.dart#L3662) 预留 36 px 操作位，让标题、专辑和时长对齐。最近播放和队列重排用平移与缩放 | 切歌、收藏或置为下一首时可追踪同一行 |
| 歌词与歌曲悬停颜色不同，默认封面风格不一致 | [歌词行](../apps/xl_music/lib/src/lyrics_stream.dart#L659) 与曲目行共用主题悬停色，跨行即时交接。缺图时使用[双色封套](../apps/xl_music/lib/src/design.dart#L1097)，黑胶中心复用封面 | 减少双高亮，保留当前句和当前曲的辨识度 |
| 音量改变会重新布局，菜单贴边时从面板中心弹出 | [音量](../apps/xl_music/lib/src/transport.dart#L403) 点击时从当前值过渡 220 ms，拖动立即跟手。[菜单](../apps/xl_music/lib/src/playback_popover.dart#L189) 沿实际触发点展开，可上下翻转、中途反向 | 滑动不滞后，菜单来源清晰 |
| 队列两个入口的节奏不同，封套的伸缩重复布局 | [播放页入口](../apps/xl_music/lib/src/home.dart#L581) 和[底栏入口](../apps/xl_music/lib/src/home.dart#L720) 均为 220 ms 渐显、160 ms 渐隐。[黑胶](../apps/xl_music/lib/src/lyrics_sleeve.dart#L188) 只移动绘制位置，保留旋转与反光 | 保持上滑展开、下拖收起和沿边进度条的既有操作 |
| 连续切歌时队列仍向旧曲目滚动，隐藏的曲库也在刷新 | [队列跟随](../apps/xl_music/lib/src/queue_page.dart#L299) 可以打断旧动画，近距离平滑移动，跨屏切歌等一帧后直接定位最后一首。手动滚动优先。[本地曲库](../apps/xl_music/lib/src/home.dart#L2421) 在队列关闭时恢复监听并同步 | 跳过中间屏的封面加载，返回曲库时显示当前播放状态 |
| 插件、关于页重复标题和多层阴影，加载时操作区跳动 | [插件中心](../apps/xl_music/lib/src/plugin_hub.dart#L68) 和[关于页](../apps/xl_music/lib/src/extensions.dart#L43) 共用标题与返回按钮。窄窗保留四个页签名称，音源加载预留固定高度 | 精简非交互装饰，稳定操作位置 |

## Verdict

**性能**　[播放状态图标](../apps/xl_music/lib/src/motion.dart#L358) 在暂停和减少动态效果时停止监听时钟。音量、黑胶、滑块和行移动使用绘制变换。离屏测试检查位置与状态，尚未测量真机 GPU 帧耗时。

**大曲库**　[12,000 首离屏专项](../apps/xl_music/tool/mac_performance_test.dart#L526) 通过 6 项检查。在 1440×900 的测试窗口中，队列最多挂载 21 行。连续 5 次指定曲目跳转时，曲目行构建从 67 次降至 4 次，隐藏曲库的曲目行没有重建。测试分别核对队首和队列中段的节点数量，并检查手动拖动、自动跟随中断与歌词回位。

**时序和中断**　[统一参数](../apps/xl_music/lib/src/motion_tokens.dart#L5) 采用 140 ms 悬停、160 ms 按压、120 ms 退出，控件切换 180–220 ms，长距离移动 340–380 ms。普通控件采用 `Cubic(.23, 1, .32, 1)`，长距离展开采用 `Cubic(.32, .72, 0, 1)`。队列保留双向淡化。

**无障碍**　减少动态效果关闭空间位移和缩放。搜索与音源加载使用带语义的静态提示，不显示虚构进度。键盘开启菜单时直接定位焦点。

**离屏验收**　隔离副本通过 109 项定向测试，覆盖 320×640、393×852、640×460、810×480、1100×740 和 1440×900 的亮暗主题，并单独检查减少动态效果。新增[切页、菜单反向、列对齐](../apps/xl_music/test/ui_motion_test.dart)和[窄窗插件导航](../apps/xl_music/test/plugin_hub_test.dart#L190)回归。测试使用离线曲库和模拟账号。

**Approve**　以上范围通过离屏交互与布局检查。
