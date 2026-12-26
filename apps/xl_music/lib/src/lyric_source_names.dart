import 'package:flutter/widgets.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'app_language.dart';

extension LocalizedLyricSource on LyricSource {
  String labelFor(BuildContext context) => tr(context, label, switch (this) {
    LyricSource.netease => 'NetEase Cloud Music',
    LyricSource.qq => 'QQ Music',
    LyricSource.soda => 'Soda Music',
    LyricSource.kugou => 'KuGou Music',
    LyricSource.lrclib || LyricSource.amll => label,
  });
}
