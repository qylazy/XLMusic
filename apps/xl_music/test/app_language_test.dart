import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/app_language.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'uses the first supported system language across regions and scripts',
    () {
      expect(
        AppLanguage.resolve(const [
          Locale('ja'),
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          Locale('en', 'GB'),
        ]),
        AppLanguage.chinese,
      );
      expect(
        AppLanguage.resolve(const [Locale('en', 'AU'), Locale('zh', 'CN')]),
        AppLanguage.english,
      );
      expect(AppLanguage.resolve(const [Locale('de')]), AppLanguage.english);
      expect(AppLanguage.resolve(null), AppLanguage.english);
    },
  );

  test(
    'new installs follow system changes without writing a fixed language',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-language-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/interface-language.txt');
      final platform = binding.platformDispatcher;
      platform.localesTestValue = const [Locale('en', 'US')];
      addTearDown(platform.clearLocalesTestValue);
      final preference = AppLanguagePreference()..observeSystem(binding);
      addTearDown(preference.dispose);
      await preference.restore(root);
      expect(preference.selection, isNull);
      expect(preference.value, AppLanguage.english);
      platform.localesTestValue = const [Locale('zh', 'TW')];
      expect(preference.value, AppLanguage.chinese);
      expect(await file.exists(), isFalse);

      await preference.select(AppLanguage.chinese);
      platform.localesTestValue = const [Locale('en')];
      expect(preference.value, AppLanguage.chinese);
      expect(await file.readAsString(), 'chinese');
      await preference.select(null);
      expect(preference.value, AppLanguage.english);
      expect(await file.readAsString(), 'system');
      platform.localesTestValue = const [Locale('zh', 'CN')];
      final restarted = AppLanguagePreference()..observeSystem(binding);
      addTearDown(restarted.dispose);
      await restarted.restore(root);
      expect(restarted.selection, isNull);
      expect(restarted.value, AppLanguage.chinese);
      expect(await file.readAsString(), 'system');
    },
  );

  test(
    'keeps both legacy choices and follows the system for malformed data',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-language-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/interface-language.txt');
      final preference = AppLanguagePreference();
      addTearDown(preference.dispose);
      for (final choice in AppLanguage.values) {
        await file.writeAsString('${choice.name}\n');
        await preference.restore(root);
        expect(preference.selection, choice);
        preference.didChangeLocales(const [Locale('en')]);
        preference.didChangeLocales(const [Locale('zh')]);
        expect(preference.value, choice);
      }
      await file.writeAsBytes([0xff]);
      await preference.restore(root);
      expect(preference.selection, isNull);
      expect(preference.value, AppLanguage.chinese);
    },
  );
}
