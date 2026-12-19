import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

enum AppLanguage {
  chinese('简体中文', Locale('zh', 'CN')),
  english('English', Locale('en'));

  const AppLanguage(this.label, this.locale);
  final String label;
  final Locale locale;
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

String tr(BuildContext context, String chinese, String english) =>
    context.dependOnInheritedWidgetOfExactType<AppLanguageScope>()?.language ==
        AppLanguage.english
    ? english
    : chinese;

final appLanguage = AppLanguagePreference();

final class AppLanguagePreference extends ValueNotifier<AppLanguage> {
  AppLanguagePreference() : super(AppLanguage.chinese);

  File? _file;
  Future<void> _pending = Future.value();

  Future<void> restore(Directory root) async {
    final file = _file = File(p.join(root.path, 'interface-language.txt'));
    try {
      final saved = (await file.readAsString()).trim();
      value = AppLanguage.values.asNameMap()[saved] ?? AppLanguage.chinese;
    } on FileSystemException {
      // A fresh install uses Chinese.
    } on FormatException {
      // Keep the default for invalid locally edited settings.
    }
  }

  Future<void> select(AppLanguage language) {
    value = language;
    final file = _file;
    if (file == null) return Future.value();
    final write = _pending.then((_) async {
      final staged = File('${file.path}.tmp');
      await staged.writeAsString(language.name, flush: true);
      await staged.rename(file.path);
    });
    _pending = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }
}
