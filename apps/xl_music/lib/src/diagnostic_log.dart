import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

final diagnosticLog = DiagnosticLog();

enum DiagnosticEvent {
  appStarted,
  appExit,
  stateFlushFailed,
  startupFailed,
  windowAppearanceFailed,
  frameworkError,
  unhandledError,
  actionFailed,
  senseSelectionFailed,
  accountOperationFailed,
  accountQrFailed,
  lyricsSourceFailed,
  lyricsCacheWriteFailed,
  playbackLoad,
  playbackReady,
  playbackFileMissing,
  playbackDecodeFailed,
  playbackOutputFailed,
  playbackInterrupted,
  streamGrantRequested,
  streamGrantAccepted,
  streamGrantRetry,
  streamGrantFailed,
  streamHttpResponse,
  streamMediaFailed,
  streamMediaReady,
}

enum DiagnosticResult {
  local,
  cloud,
  direct,
  website,
  standardMp3,
  invalidGrant,
  deniedGrant,
  missingGrant,
  cdnDenied,
  invalidMedia,
  timeout,
  network,
  storage,
}

/// A local two-segment log. Each segment is limited to half the total budget.
final class DiagnosticLog {
  DiagnosticLog({int maxBytes = sizeLimit}) : _segmentBytes = maxBytes ~/ 2 {
    if (_segmentBytes < 512) throw ArgumentError.value(maxBytes, 'maxBytes');
  }

  static const sizeLimit = 1024 * 1024;
  static const _maxPending = 256;
  final int _segmentBytes;
  final _pending = ListQueue<List<int>>();
  Directory? _directory;
  Future<void> _tail = Future.value();
  bool _scheduled = false;
  static final _errorType = RegExp(r'^[a-zA-Z0-9_]{1,64}$');
  static final _release = RegExp(
    r'^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}(?:\+[0-9]{1,8})?$',
  );
  static final _frame = RegExp(
    r'\(package:(xl_music|xl_lyrics|xl_core_bridge)/([a-zA-Z0-9_./-]{1,128}\.dart:[0-9]{1,6}:[0-9]{1,5})\)',
  );

  void configure(Directory root) {
    _directory = Directory(p.join(root.path, 'diagnostics'));
    _schedule();
  }

  /// Fields describe a code path. Do not write exception messages, requests,
  /// track metadata, account identifiers or other user data to this log.
  void record(
    DiagnosticEvent event, {
    Enum? source,
    Enum? result,
    Enum? stage,
    int? operation,
    int? status,
    String? version,
    Object? error,
    StackTrace? stack,
  }) {
    final type = error?.runtimeType.toString();
    final frame = stack == null ? null : _frame.firstMatch(stack.toString());
    final fields = [
      DateTime.now().toUtc().toIso8601String(),
      event.name,
      if (source != null) 'source=${source.name}',
      if (result != null) 'result=${result.name}',
      if (stage != null) 'stage=${stage.name}',
      if (operation != null) 'operation=$operation',
      if (status != null) 'status=$status',
      if (type != null && _errorType.hasMatch(type)) 'error=$type',
      if (frame != null) 'at=${frame[1]}/${frame[2]}',
      if (version != null && _release.hasMatch(version)) 'version=$version',
    ];
    final line = utf8.encode('${fields.join(' ')}\n');
    if (line.length > _segmentBytes) return;
    if (_pending.length == _maxPending) _pending.removeFirst();
    _pending.add(line);
    _schedule();
  }

  void _schedule() {
    if (_scheduled || _directory == null || _pending.isEmpty) return;
    _scheduled = true;
    unawaited(
      _serial(() async {
        try {
          await _drain();
        } on FileSystemException {
          // Diagnostics must never interrupt playback or prevent startup.
        } finally {
          _scheduled = false;
          _schedule();
        }
      }),
    );
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> flush() => _serial(() async {
    try {
      await _drain();
    } on FileSystemException {
      // Exiting the app must not depend on logging.
    }
  });

  /// Export a consistent snapshot in chronological order.
  Future<Uint8List> snapshot() => _serial(() async {
    final directory = _directory;
    if (directory == null) {
      return Uint8List.fromList(_pending.expand((line) => line).toList());
    }
    await _drain();
    if (!await _logDirectoryExists(directory)) return Uint8List(0);
    final bytes = BytesBuilder(copy: false);
    for (final name in ['previous.log', 'current.log']) {
      final file = File(p.join(directory.path, name));
      if (await _regularFile(file)) {
        await for (final chunk in file.openRead(0, _segmentBytes)) {
          bytes.add(chunk);
        }
      }
    }
    return bytes.takeBytes();
  });

  Future<bool> _regularFile(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw FileSystemException('Diagnostics entry is not a file');
    }
    return true;
  }

  Future<bool> _logDirectoryExists(Directory directory) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.directory) return true;
    if (type == FileSystemEntityType.notFound) return false;
    throw FileSystemException('Diagnostics location is not a directory');
  }

  Future<void> _drain() async {
    final directory = _directory;
    if (directory == null || _pending.isEmpty) return;
    final batch = _pending.toList();
    _pending.clear();
    if (!await _logDirectoryExists(directory)) await directory.create();

    final current = File(p.join(directory.path, 'current.log'));
    final previous = File(p.join(directory.path, 'previous.log'));
    var used = await _regularFile(current) ? await current.length() : 0;
    final output = BytesBuilder(copy: false);

    Future<void> append() async {
      if (output.isNotEmpty) {
        await current.writeAsBytes(
          output.takeBytes(),
          mode: FileMode.append,
          flush: true,
        );
      }
    }

    for (final line in batch) {
      if (used + output.length + line.length > _segmentBytes) {
        await append();
        await _regularFile(previous);
        await current.rename(previous.path);
        used = 0;
      }
      output.add(line);
    }
    await append();
  }
}
