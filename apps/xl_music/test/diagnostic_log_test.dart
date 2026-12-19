import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_music/src/accounts/connection.dart' show QrStage;
import 'package:xl_music/src/accounts/models.dart' show AccountPlatform;
import 'package:xl_music/src/diagnostic_log.dart';

void main() {
  test(
    'QR export distinguishes exchange from session restore without the payload',
    () async {
      final log = DiagnosticLog();
      for (final stage in [QrStage.exchange, QrStage.restore]) {
        log.record(
          DiagnosticEvent.accountQrFailed,
          source: AccountPlatform.soda,
          stage: stage,
          error: const FormatException('sessionid=must-not-leak'),
        );
      }
      final exported = utf8.decode(await log.snapshot());
      expect(exported, contains('accountQrFailed source=soda stage=exchange'));
      expect(exported, contains('accountQrFailed source=soda stage=restore'));
      expect(exported, isNot(contains('sessionid')));
      expect(exported, isNot(contains('must-not-leak')));
    },
  );
  test(
    'rotates under the byte limit and keeps the newest records after reopen',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-diagnostics-');
      addTearDown(() => root.delete(recursive: true));
      const budget = 1024;
      final log = DiagnosticLog(maxBytes: budget)..configure(root);
      for (var i = 0; i < 70; i++) {
        log.record(
          DiagnosticEvent.streamHttpResponse,
          operation: i,
          status: 403,
        );
      }
      final bytes = await log.snapshot();
      expect(bytes.length, lessThanOrEqualTo(budget));
      final entries = const LineSplitter().convert(utf8.decode(bytes));
      final ids = entries
          .map(
            (line) => int.parse(
              RegExp(r' operation=([0-9]+) ').firstMatch(line)![1]!,
            ),
          )
          .toList();
      expect(ids.first, greaterThan(0));
      expect(ids, List.generate(ids.length, (i) => 70 - ids.length + i));
      final files = Directory(p.join(root.path, 'diagnostics'))
          .listSync()
          .whereType<File>();
      expect(files.length, 2);
      expect(
        files.fold<int>(0, (sum, file) => sum + file.lengthSync()),
        bytes.length,
      );

      final reopened = DiagnosticLog(maxBytes: budget)..configure(root);
      expect(await reopened.snapshot(), orderedEquals(bytes));
      reopened.record(DiagnosticEvent.appStarted, version: '0.4.4+17');
      await reopened.flush();
      expect(
        utf8.decode(await reopened.snapshot()),
        contains('appStarted version=0.4.4+17'),
      );
    },
  );

  test('keeps typed diagnostics and package frames without private exception text', () async {
    final log = DiagnosticLog();
    log.record(
      DiagnosticEvent.streamMediaFailed,
      operation: 4,
      status: 403,
      error: StateError(
        'Cookie=private https://example.test/a?vkey=secret /Users/me/song.mp3',
      ),
      stack: StackTrace.fromString(
        '#0 method (file:///Users/me/project/lib/main.dart:5:6)\n'
        '#1 method (package:xl_music/src/cloud_playback.dart:12:3)\n',
      ),
    );
    final export = utf8.decode(await log.snapshot());
    expect(
      export,
      contains('streamMediaFailed operation=4 status=403 error=StateError'),
    );
    expect(export, contains('at=xl_music/src/cloud_playback.dart:12:3'));
    for (final secret in ['private', 'https:', 'secret', '/Users/me']) {
      expect(export, isNot(contains(secret)));
    }
  });

  test(
    'refuses to export logs through a substituted diagnostics directory',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-diagnostics-');
      final outside = await Directory.systemTemp.createTemp('xl-external-');
      addTearDown(() => root.delete(recursive: true));
      addTearDown(() => outside.delete(recursive: true));
      await File(p.join(outside.path, 'current.log')).writeAsString('private');
      await Link(p.join(root.path, 'diagnostics')).create(outside.path);
      final log = DiagnosticLog()..configure(root);
      await expectLater(log.snapshot(), throwsA(isA<FileSystemException>()));
    },
    skip: Platform.isWindows,
  );
}
