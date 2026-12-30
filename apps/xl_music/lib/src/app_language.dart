import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

enum AppLanguage {
  chinese('简体中文', Locale('zh', 'CN')),
  english('English', Locale('en'));

  const AppLanguage(this.label, this.locale);
  final String label;

  String text(String chinese, String english) =>
      this == AppLanguage.english ? english : chinese;
  final Locale locale;

  static AppLanguage resolve(List<Locale>? locales) {
    for (final locale in locales ?? const <Locale>[]) {
      for (final language in values) {
        if (locale.languageCode == language.locale.languageCode) {
          return language;
        }
      }
    }
    return english;
  }
}

class AppLanguageScope extends InheritedWidget {
  const AppLanguageScope({
    required this.language,
    required super.child,
    super.key,
  });

  final AppLanguage language;

  @override
  bool updateShouldNotify(AppLanguageScope oldWidget) =>
      language != oldWidget.language;
}

AppLanguage languageOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<AppLanguageScope>()?.language ??
    AppLanguage.chinese;

String tr(BuildContext context, String chinese, String english) =>
    languageOf(context).text(chinese, english);

/// For regular count nouns used in library summaries.
String englishCount(int count, String noun) =>
    count == 1 ? '1 $noun' : '$count ${noun}s';

final appLanguage = AppLanguagePreference();

final class AppLanguagePreference extends ChangeNotifier
    with WidgetsBindingObserver
    implements ValueListenable<AppLanguage> {
  File? _file;
  Future<void> _pending = Future.value();
  Future<void> get saved => _pending;
  WidgetsBinding? _binding;
  AppLanguage _system = AppLanguage.chinese;

  /// null follows the system. Only concrete languages reach the app and
  /// Material localizations, including when the platform locale changes.
  AppLanguage? get selection => _selection;
  AppLanguage? _selection;

  @override
  AppLanguage get value => _selection ?? _system;
  set value(AppLanguage language) => _setSelection(language);

  void observeSystem(WidgetsBinding binding) {
    _binding?.removeObserver(this);
    _binding = binding..addObserver(this);
    didChangeLocales(binding.platformDispatcher.locales);
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    final next = AppLanguage.resolve(locales);
    if (_system == next) return;
    _system = next;
    if (_selection == null) notifyListeners();
  }

  void _setSelection(AppLanguage? language) {
    if (_selection == language) return;
    _selection = language;
    // The menu must reflect a change even if the visible language is the same.
    notifyListeners();
  }

  Future<void> restore(Directory root) async {
    final file = _file = File(p.join(root.path, 'interface-language.txt'));
    AppLanguage? selection;
    try {
      final saved = (await file.readAsString()).trim();
      selection = AppLanguage.values.asNameMap()[saved];
    } on FileSystemException {
      // No explicit choice on a fresh install.
    } on FormatException {
      // Ignore malformed preferences.
    }
    _setSelection(selection);
  }

  Future<void> select(AppLanguage? language) {
    _setSelection(language);
    final file = _file;
    if (file == null) return Future.value();
    final write = _pending.then((_) async {
      final staged = File('${file.path}.tmp');
      await staged.writeAsString(language?.name ?? 'system', flush: true);
      await staged.rename(file.path);
    });
    _pending = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  @override
  void dispose() {
    _binding?.removeObserver(this);
    super.dispose();
  }
}
