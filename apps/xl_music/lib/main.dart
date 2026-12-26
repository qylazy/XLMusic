import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'src/app_language.dart';
import 'src/appearance.dart';
import 'src/artwork_disk_cache.dart';
import 'src/design.dart';
import 'src/diagnostic_log.dart';
import 'src/desktop_controls.dart';
import 'src/desktop_platform.dart';
import 'src/player_preferences.dart';
import 'src/home.dart';
import 'src/sense/page.dart' show SenseOverlayHost;
import 'src/library.dart';
import 'src/playback.dart';
import 'src/sources.dart';
import 'src/updates.dart';
import 'src/windows_verification.dart';

final _root = getApplicationSupportDirectory();
const _window = MethodChannel('com.xinglanzhenke.xlmusic/window');
final _titlebarInset = ValueNotifier<double>(0);

Future<void> main([List<String> arguments = const []]) async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows &&
      arguments.length == 1 &&
      arguments.single == '--verify-package') {
    return verifyWindowsPackage((library, deck, sources) {
      runApp(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (ref) async => (library: library, deck: deck, sources: sources),
            ),
          ],
          child: MusicApp(
            preferences: PlayerPreferences(),
            desktop: DesktopControls(),
          ),
        ),
      );
    });
  }
  appLanguage.observeSystem(binding);
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    diagnosticLog.record(
      DiagnosticEvent.frameworkError,
      error: details.exception,
      stack: details.stack,
    );
    previousFlutterError?.call(details);
  };
  final dispatcher = binding.platformDispatcher;
  final previousUnhandledError = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.unhandledError,
      error: error,
      stack: stack,
    );
    return previousUnhandledError?.call(error, stack) ?? false;
  };
  diagnosticLog.record(DiagnosticEvent.appStarted, version: Updates.version);
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString(
      'assets/licenses/qmweb-sign.txt',
    );
    yield LicenseEntryWithLineBreaks(['qmweb-sign'], license);
    yield LicenseEntryWithLineBreaks([
      'rime-cantonese',
      'python-pinyin',
    ], await rootBundle.loadString('assets/licenses/lyric-readings.txt'));
    yield LicenseEntryWithLineBreaks([
      'Symphonia',
    ], await rootBundle.loadString('assets/licenses/mpl-2.0.txt'));
    yield LicenseEntryWithLineBreaks([
      'RustFFT',
    ], await rootBundle.loadString('assets/licenses/rustfft.txt'));
  });
  final preferences = PlayerPreferences();
  final desktop = hasDesktopWorkspace ? DesktopControls() : null;
  try {
    final root = await _root;
    diagnosticLog.configure(root);
    await appearance.restore(root);
    await appLanguage.restore(root);
    await preferences.restore(root);
    artworkDiskCache.configure(root);
  } on Exception catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.startupFailed,
      error: error,
      stack: stack,
    );
    // The service provider reports application directory errors in the UI.
    debugPrint('读取本机设置失败 · $error');
  }
  if (hasDesktopWorkspace) {
    _window.setMethodCallHandler((call) async {
      if (call.method == 'titlebarInset') {
        _updateTitlebarInset(call.arguments);
      }
    });
    _applyWindowTheme();
    appearance.addListener(_applyWindowTheme);
    if (windowsDesktop) {
      _applyWindowLanguage();
      appLanguage.addListener(_applyWindowLanguage);
    }
  }
  runApp(
    ProviderScope(
      child: MusicApp(preferences: preferences, desktop: desktop),
    ),
  );
}

Future<void> _applyWindowLanguage() async {
  try {
    await _window.invokeMethod<String>(
      'language',
      appLanguage.value.locale.languageCode,
    );
  } on PlatformException catch (error) {
    debugPrint('Window language unavailable · ${error.code}');
  } on MissingPluginException {
    // Older hosts use the system language for the tray.
  }
}

Future<void> _applyWindowTheme() async {
  try {
    _updateTitlebarInset(
      await _window.invokeMethod<num>('appearance', appearance.value.name),
    );
  } on PlatformException catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.windowAppearanceFailed,
      error: error,
      stack: stack,
    );
    debugPrint('窗口外观设置失败 · ${error.message}');
  } on MissingPluginException {
    // A hot reload may still be running the previous native host.
  }
}

void _updateTitlebarInset(Object? value) {
  if (value is num && value.isFinite && value >= 0) {
    _titlebarInset.value = value.toDouble();
  }
}

typedef Services = ({Library library, Deck deck, SourceStore sources});

final servicesProvider = FutureProvider<Services>((ref) async {
  final Directory root;
  final NativeDeck deck;
  try {
    await initializeBundledCore();
    root = await _root;
    deck = await NativeDeck.create(root: root);
  } catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.startupFailed,
      error: error,
      stack: stack,
    );
    rethrow;
  }
  final lifecycle = hasDesktopWorkspace
      ? AppLifecycleListener(
          onExitRequested: () async {
            try {
              await deck.prepareForExit();
            } finally {
              diagnosticLog.record(DiagnosticEvent.appExit);
              await diagnosticLog.flush();
            }
            return AppExitResponse.exit;
          },
        )
      : null;
  ref.onDispose(() {
    lifecycle?.dispose();
    deck.dispose();
  });
  return (library: LocalLibrary(root), deck: deck, sources: SourceStore(root));
});

class MusicApp extends ConsumerWidget {
  const MusicApp({
    super.key,
    this.lyricProviders = lyricCatalog,
    this.preferences,
    this.desktop,
  });
  final PlayerPreferences? preferences;
  final DesktopControls? desktop;
  final List<LyricProvider> lyricProviders;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startup = ref.watch(servicesProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([appearance, preferences]),
      child: startup.when(
        data: (s) => Home(
          key: ObjectKey(s.deck),
          library: s.library,
          deck: s.deck,
          sources: s.sources,
          lyricProviders: lyricProviders,
          preferences: preferences,
          desktop: desktop,
        ),
        loading: () => const Scaffold(body: Center(child: Mark())),
        error: (e, _) => Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(30),
                child: SingleChildScrollView(
                  child: Builder(
                    builder: (context) => SelectableText(
                      tr(
                        context,
                        'XLMusic 启动失败\n\n$e',
                        'XLMusic could not start\n\n$e',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      builder: (context, home) => ValueListenableBuilder<AppLanguage>(
        valueListenable: appLanguage,
        builder: (context, language, _) => MaterialApp(
          title: 'XLMusic',
          debugShowCheckedModeBanner: false,
          theme: musicTheme(
            Brightness.light,
            preferences?.accent ?? ThemeAccent.sky,
          ),
          darkTheme: musicTheme(
            Brightness.dark,
            preferences?.accent ?? ThemeAccent.sky,
          ),
          themeMode: appearance.value,
          themeAnimationDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 260),
          themeAnimationCurve: Curves.easeInOutCubic,
          locale: language.locale,
          supportedLocales: AppLanguage.values.map((item) => item.locale),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) {
            final dark = Theme.of(context).brightness == Brightness.dark;
            final style = dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark;
            return AppLanguageScope(
              language: language,
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: style.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Theme.of(context)
                      .scaffoldBackgroundColor,
                  systemNavigationBarIconBrightness: dark
                      ? Brightness.light
                      : Brightness.dark,
                ),
                child: Platform.isMacOS
                    ? ValueListenableBuilder<double>(
                        valueListenable: _titlebarInset,
                        child: child,
                        builder: (context, inset, content) {
                          final media = MediaQuery.of(context);
                          return ColoredBox(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            child: Padding(
                              padding: EdgeInsets.only(top: inset),
                              child: MediaQuery(
                                data: media.copyWith(
                                  size: Size(
                                    media.size.width,
                                    math.max(0, media.size.height - inset),
                                  ),
                                ),
                                child: SenseOverlayHost(child: content!),
                              ),
                            ),
                          );
                        },
                      )
                    : SenseOverlayHost(child: child!),
              ),
            );
          },
          home: home,
        ),
      ),
    );
  }
}
