import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/classifier.dart';
import 'package:xl_music/src/classifier_page.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/playback_popover.dart';

import 'review_frame.dart';

const _genre = ClassificationMode('genre', '曲风', [
  '流行',
  '摇滚',
  '爵士',
  '古典',
  '电子',
  '嘻哈',
  '节奏蓝调',
  '民谣',
  '乡村',
  '金属',
  '原声',
  '钢琴',
  '纯音乐',
]);
const _unlabelled = LibraryTrack(
  path: '/hidden/private.ogg',
  title: 'Drift',
  artist: 'Mira',
  album: '',
  durationMs: 91000,
);

/// No AI requests or file access in this page fixture.
class _Classifier extends ChangeNotifier implements MusicClassifier {
  @override
  Future<void> initialize() async {}
  @override
  String name = '本地歌曲 AI 分类';
  @override
  ClassificationStage stage = ClassificationStage.ready;
  @override
  List<ClassificationMode> modes = const [
    _genre,
    ClassificationMode('mood', '情绪', ['平静', '怀旧']),
    ClassificationMode('scene', '场景', ['学习', '通勤']),
    ClassificationMode('language', '语种', ['中文', '法语']),
  ];
  @override
  ClassificationMode? mode = _genre;
  @override
  Map<String, String> scopes = const {
    'all': '本地音乐',
    'favorites': '本地喜欢',
    'playlist:3': '旅途收藏',
  };
  @override
  String scope = 'all';
  @override
  int total = 157;
  @override
  int processed = 0;
  @override
  int get batches => ((total - reused) / 24).ceil();
  @override
  int reused = 48;
  @override
  bool useAi = true;
  @override
  String? aiProvider = 'Example AI';
  @override
  bool aiAvailable = true;
  @override
  String? model = 'Lumen';
  @override
  bool cancelled = false;
  @override
  bool saveFailed = false;
  @override
  String? error;
  @override
  Map<String?, List<LibraryTrack>> groups = {
    '爵士': [
      const LibraryTrack(
        path: '/a.wav',
        title: '夜曲',
        artist: 'Chris',
        album: 'Jazz Session',
        durationMs: 92000,
      ),
      const LibraryTrack(
        path: '/b.wav',
        title: '夜雨',
        artist: '张也',
        album: '午夜蓝调',
        durationMs: 92000,
      ),
    ],
    '摇滚': [
      const LibraryTrack(
        path: '/rock.wav',
        title: '风的方向',
        artist: 'Grey',
        album: 'Rock',
        durationMs: 92000,
      ),
    ],
    null: [_unlabelled],
  };
  @override
  Set<String> selected = {'爵士', '摇滚'};
  @override
  int savedCount = 0;
  bool? refreshFlag;
  int settings = 0, playlists = 0, saves = 0, retries = 0;
  void changeStage(ClassificationStage value) {
    stage = value;
    notifyListeners();
  }

  @override
  void selectScope(String key) {
    scope = key;
    total = scope == 'all' ? 157 : 1;
    reused = 0;
    notifyListeners();
  }

  @override
  void selectMode(String id) {
    mode = modes.singleWhere((m) => m.id == id);
    notifyListeners();
  }

  @override
  void setUseAi(bool enabled) {
    useAi = enabled;
    notifyListeners();
  }

  @override
  Future<void> start({bool refresh = false}) async {
    refreshFlag = refresh;
    processed = 4;
    changeStage(ClassificationStage.running);
  }

  @override
  void cancel() {
    cancelled = true;
    changeStage(ClassificationStage.preview);
  }

  @override
  Future<void> retry() async {
    retries++;
    cancelled = false;
    error = null;
    changeStage(ClassificationStage.running);
  }

  @override
  void reset() => changeStage(ClassificationStage.ready);
  @override
  void setSelected(String label, bool include) {
    if (include) {
      selected.add(label);
    } else {
      selected.remove(label);
    }
    notifyListeners();
  }

  @override
  void correct(LibraryTrack track, String? label) {
    for (final list in groups.values) {
      list.remove(track);
    }
    groups.removeWhere((_, songs) => songs.isEmpty);
    groups.putIfAbsent(label, () => []).add(track);
    notifyListeners();
  }

  @override
  Future<void> save() async {
    saves++;
    savedCount = selected.length;
    changeStage(ClassificationStage.saved);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder _key(String key) => find.byKey(ValueKey('classifier-$key'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _pick(WidgetTester tester, String key, String label) async {
  await _tap(tester, _key(key));
  final option = find.descendant(
    of: find.byType(MusicMenuList),
    matching: find.text(label),
  );
  await _tap(tester, option);
}

Future<GlobalKey> _show(
  WidgetTester tester,
  _Classifier c, {
  Size size = const Size(1100, 740),
  Brightness brightness = Brightness.light,
  bool reduced = false,
  AppLanguage language = AppLanguage.chinese,
}) async {
  addTearDown(c.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: musicTheme(brightness),
      builder: (context, child) => AppLanguageScope(
        language: language,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
      home: Scaffold(
        body: Padding(
          padding: EdgeInsets.fromLTRB(size.width >= 640 ? 90 : 0, 24, 0, 86),
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: brightness == Brightness.dark
                  ? Colors.black
                  : Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ClassifierPage(
                  controller: c,
                  onAiSettings: () => c.settings++,
                  onPlaylists: () => c.playlists++,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  for (final (size, brightness, reduced) in [
    (const Size(640, 460), Brightness.dark, true),
    (const Size(1100, 740), Brightness.light, false),
    (const Size(320, 640), Brightness.light, true),
  ]) {
    testWidgets('inspect, run, correct and save with review at $size', (
      tester,
    ) async {
      final c = _Classifier();
      final frame = await _show(
        tester,
        c,
        size: size,
        brightness: brightness,
        reduced: reduced,
      );
      final width = size.width.toInt();
      expect(find.textContaining('Example AI'), findsOneWidget);
      expect(find.textContaining('5 次请求'), findsOneWidget);
      expect(find.textContaining('歌名、歌手和专辑'), findsOneWidget);
      expect(c.refreshFlag, isNull);
      expect(
        tester.getBottomRight(_key('start')).dy,
        lessThanOrEqualTo(tester.getBottomRight(find.byKey(frame)).dy),
        reason: 'The primary action should be visible without scrolling',
      );
      await captureReviewFrame(tester, frame, 'classifier-ready-$width');
      await _tap(tester, _key('refresh'));
      expect(find.textContaining('7 次请求'), findsOneWidget);
      await _tap(tester, _key('start'));
      expect(c.refreshFlag, isTrue);
      expect(find.text('4 / 157'), findsOneWidget);
      await _tap(tester, _key('stop'));
      expect(find.textContaining('已停止'), findsOneWidget);
      expect(c.saves, 0);
      await _tap(tester, _key('retry'));
      expect(c.retries, 1);
      c.total = 4;
      c.changeStage(ClassificationStage.preview);
      await tester.pumpAndSettle();
      expect(find.text('Drift'), findsOneWidget);
      expect(find.textContaining('private.ogg'), findsNothing);
      await _pick(tester, 'correct-0', '爵士');
      expect(c.groups[null], isNull);
      expect(c.groups['爵士'], contains(_unlabelled));
      expect(find.text('夜曲'), findsOneWidget);
      await captureReviewFrame(tester, frame, 'classifier-preview-$width');
      await _tap(tester, _key('include-爵士'));
      if (width < 800) {
        await _pick(tester, 'groups', '摇滚 · 1');
      } else {
        await _tap(tester, _key('group-摇滚'));
      }
      await _tap(tester, _key('include-摇滚'));
      expect(c.selected, isEmpty);
      expect(tester.widget<FilledButton>(_key('save')).onPressed, isNull);
      await _tap(tester, _key('include-摇滚'));
      await _tap(tester, _key('save'));
      expect(c.saves, 1);
      expect(find.text('已创建 1 个本地歌单'), findsOneWidget);
      await _tap(tester, _key('playlists'));
      expect(c.playlists, 1);
    });
  }

  testWidgets('an all-cached run stays local unless refreshed explicitly', (
    tester,
  ) async {
    final c = _Classifier()..reused = 157;
    await _show(tester, c, reduced: true);
    expect(find.textContaining('无需调用 AI'), findsOneWidget);
    await _tap(tester, _key('refresh'));
    expect(find.textContaining('7 次请求'), findsOneWidget);
    expect(find.textContaining('可能产生费用'), findsOneWidget);
    await _tap(tester, _key('refresh'));
    expect(find.textContaining('无需调用 AI'), findsOneWidget);
    await _tap(tester, _key('start'));
    expect(c.refreshFlag, isFalse);
  });

  testWidgets(
    'unassigned songs are visible first and last correction follows its destination',
    (tester) async {
      final c = _Classifier()..stage = ClassificationStage.preview;
      await _show(tester, c);
      expect(
        tester.getTopLeft(_key('review')).dy,
        lessThan(tester.getTopLeft(_key('group-爵士')).dy),
      );
      await _pick(tester, 'correct-0', '摇滚');
      expect(find.text('风的方向'), findsOneWidget);
      expect(find.text('Drift'), findsOneWidget);
      expect(find.text('夜曲'), findsNothing);
      expect(c.saves, 0);
    },
  );

  testWidgets('scopes and modes change the plan without starting a request', (
    tester,
  ) async {
    final c = _Classifier();
    await _show(tester, c);
    await _tap(tester, _key('mode-mood'));
    expect(c.mode?.id, 'mood');
    expect(find.textContaining('平静'), findsOneWidget);
    await _pick(tester, 'scope', '旅途收藏');
    expect(c.scope, 'playlist:3');
    expect(find.text('1 首'), findsOneWidget);
    expect(_key('refresh'), findsNothing);
    await _tap(tester, _key('ai'));
    expect(find.textContaining('不联网'), findsOneWidget);
    expect(find.textContaining('Example AI'), findsNothing);
    expect(c.refreshFlag, isNull);
    await _tap(tester, _key('start'));
    expect(c.refreshFlag, isFalse);
    expect(c.useAi, isFalse);
  });

  testWidgets('no AI setup, empty scope and long plugin labels are safe', (
    tester,
  ) async {
    final c = _Classifier()
      ..total = 0
      ..reused = 0
      ..aiProvider = null
      ..useAi = false
      ..modes = const [
        _genre,
        ClassificationMode('style', 'An extended mode', ['Smooth', 'Loud']),
      ];
    await _show(
      tester,
      c,
      size: const Size(320, 460),
      language: AppLanguage.english,
    );
    expect(tester.widget<FilledButton>(_key('start')).onPressed, isNull);
    await _tap(tester, _key('connect'));
    expect(c.settings, 1);
    expect(c.refreshFlag, isNull);
    await _pick(tester, 'mode', 'An extended mode');
    expect(c.mode?.id, 'style');
    expect(find.textContaining('Smooth'), findsOneWidget);
  });

  testWidgets(
    'failed batches retry classification and failed saves retry saving',
    (tester) async {
      final c = _Classifier()
        ..stage = ClassificationStage.failed
        ..error = '服务暂不可用';
      await _show(tester, c);
      expect(find.text('服务暂不可用'), findsOneWidget);
      await _tap(tester, _key('retry'));
      expect(c.retries, 1);
      c
        ..saveFailed = true
        ..error = '无法写入歌单'
        ..changeStage(ClassificationStage.preview);
      await tester.pumpAndSettle();
      expect(find.text('无法写入歌单'), findsOneWidget);
      expect(_key('retry'), findsNothing);
      await _tap(tester, _key('save'));
      expect(c.saves, 1);
      expect(c.retries, 1);
    },
  );
}
