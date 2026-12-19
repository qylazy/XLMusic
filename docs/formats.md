# macOS 本地音频格式

曲库从文件内容判断容器和音频流。扫描文件夹时先按常见音频扩展名筛选候选文件。直接选择文件时也可以识别扩展名缺失或写错的音频。AAC 和 ALAC 可以共用 `.m4a` 扩展名，实际由容器中的音轨区分。

能读取标签时，曲库使用音频中的曲名、歌手和专辑。缺少曲名时显示文件名。部分格式只读取文件名及头部可计算的时长。时长未知时曲库保存为 0，打开后由播放器提供。裸 AAC 的 ADTS 时长按各帧的采样数计算，超过 131,072 帧或遇到无法识别的流布局时交给播放器。

## macOS 实测

测试环境为 Apple Silicon、macOS 27.2.1、FFmpeg 9.0.1 及 `media_kit_libs_macos_audio 1.1.4` 打包的 libmpv。样本均在本地生成，时长约 4 秒。静音解码检查验证解码器、采样率、时长、暂停、拖动到 2 秒及恢复后的进度。24-bit 样本同时用 FFprobe 检查源文件位深。

| 样本 | 入库验证 | 打包的 libmpv |
| --- | --- | --- |
| WAV PCM 16-bit/48 kHz、24-bit/192 kHz | 标签和时长 | 通过 |
| FLAC 24-bit/96 kHz、M4A ALAC 24-bit/96 kHz | 标签和时长 | 通过 |
| MP3、M4A AAC、Ogg Opus、Ogg Vorbis | 标签和时长 | 通过 |
| AIFF PCM，带 ID3 标签、WavPack | 标签和时长 | 通过 |
| MP2、裸 AAC ADTS | 文件名和时长 | 通过 |
| ASF 内 WMA v2、TTA、AU PCM | 文件名和时长 | 通过 |
| Matroska 内 FLAC、WebM 内 Opus、裸 AC-3、DTS core | 文件名，播放时取得时长 | 通过 |
| DSF，立体声 DSD64 | 文件名和时长 | 通过。封装采样率 2.8224 MHz，解码后的 PCM 为 352.8 kHz |
| CAF PCM、裸 E-AC-3 | 分别读取文件名与时长、文件名 | 当前构建返回“无法识别格式” |
| RealMedia 内 RealAudio 14.4 | 文件名 | 未验证 |

在 XLMusic 的 macOS 播放器中，打包的 libmpv 打不开 `.caf` 中的线性 PCM 或裸 `.eac3` 时，播放器用 macOS AudioToolbox 解码为临时 PCM WAV，再交给 libmpv。队列保留源文件路径，播放进度沿用源文件的时间轴。合成样本通过静音打开、暂停、拖动到 2 秒、恢复和跨曲切换。测试验证了切歌、清空队列和关闭播放器时会清理临时 WAV。

以上是样本兼容范围。APE、Musepack、Ogg Speex、DSDIFF 和其他变体仍由内容探测与解析决定。AMR、TAK 和旧版 RealAudio 有头部检查，本次未验证它们的解码和拖动。TAK 和 RealMedia 探测参考了 FFmpeg 的格式读取实现。 [TAK](https://raw.githubusercontent.com/FFmpeg/FFmpeg/master/libavformat/takdec.c) [RealMedia 和 RealAudio](https://ffmpeg.org/doxygen/trunk/rmdec_8c_source.html)

测试使用 libmpv 的空音频与空视频输出。采样率是解码器报告的音频参数，验证范围止于解码和播放进度。

## 异常文件

- 单独导入空文件、伪装成音频的文本、截断的 WAV 与 DSF 或无音轨的 MP4 与 Matroska，会收到导入错误。在文件夹导入中，这些文件会被跳过，其余歌曲继续索引。
- 导入验证检查容器边界和能确认的音频数据。标签解析最多读取 32 MiB，每个入库标签字段最多保存 16 KiB。扫描时跳过封面和整曲解码。保有可识别头部的后段损坏文件仍可能在播放或拖动时失败。
- 文件在入库后被替换、截断或移走时，已有曲目记录仍可搜索。队列回归分别用被替换的 WAV 和被截断的 CAF 检查解码错误提示及下一首的播放恢复。

## 复现

从仓库根目录运行。使用已配置的 Flutter、Rust 和带 MP3、Opus、DTS、E-AC-3 编码器的 FFmpeg。FFprobe 随 FFmpeg 提供。

```sh
CARGO_BUILD_JOBS=2 cargo test --locked -p xl-library -- --include-ignored
CARGO_BUILD_JOBS=2 cargo build --locked -p xl_core
dart apps/xl_music/tool/check_decoder.dart
export FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR="${CARGO_TARGET_DIR:-$PWD/target}/debug"
cd apps/xl_music
flutter test --no-pub -j1 --reporter expanded tool/format_test.dart tool/deck_test.dart
```

如果 Rust 使用了自定义构建目录，设置桥接库路径时使用该目录的绝对路径。`check_decoder.dart` 验证打包的 libmpv 原生支持。`deck_test.dart` 验证 XLMusic 队列的播放路径，包括 macOS 系统解码补充。播放测试使用临时目录中的媒体和 libmpv，启用空音频、空视频输出和静音，禁用系统媒体会话。测试结束后删除样本及临时数据库。
