import 'api.dart';
import 'providers/amll.dart';
import 'providers/kugou.dart';
import 'providers/lrclib.dart';
import 'providers/netease.dart';
import 'providers/qq.dart';
import 'providers/soda.dart';

/// Precompiled adapters, registered only after an explicit local install.
const lyricCatalog = <LyricProvider>[
  NeteaseProvider(),
  QqProvider(),
  LrclibProvider(),
  SodaProvider(),
  KugouProvider(),
  AmllProvider(),
];
