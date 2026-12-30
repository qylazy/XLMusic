import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'import_file.dart';

const _scope = MethodChannel('com.xinglanzhenke.xlmusic/library');
bool get desktop => Platform.isLinux || Platform.isWindows || Platform.isMacOS;

enum MusicImport { pick, scan, rescan }

class MusicImportError extends StateError {
  MusicImportError(this.code, super.message);
  final String code;
}

enum LibraryOrder { defaultOrder, title, artist, album, duration }

typedef MusicFolder = ({String name, String uri, bool unavailable});
typedef ImportProgress = ({int count, int? checked});

abstract interface class Library {
  Future<List<LibraryTrack>> search(String query, int offset, int limit);
  Future<int?> pick({required bool folder});
  Future<void> remove(LibraryTrack track);
}

abstract interface class SortableLibrary implements Library {
  Library ordered(LibraryOrder order);
}

class LocalLibrary implements SortableLibrary {
  LocalLibrary(this.root, {this.order = LibraryOrder.defaultOrder});
  final Directory root;
  final LibraryOrder order;
  String get db => p.join(root.path, 'library.sqlite');

  @override
  Library ordered(LibraryOrder order) => LocalLibrary(root, order: order);

  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) =>
      findTracks(
        dbPath: db,
        query: query,
        limit: limit,
        offset: offset,
        order: order.name,
      );

  @override
  Future<void> remove(LibraryTrack track) =>
      removeTrack(dbPath: db, path: track.path);

  @override
  Future<int?> pick({required bool folder}) async {
    if (Platform.isAndroid) return importAndroid(MusicImport.pick, folder);
    final paths = <String>[];
    if (folder) {
      final dir = await FilePicker.pickDirectory();
      if (dir != null) paths.add(dir.toFilePath());
    } else {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'mp3',
          'mp2',
          'mp1',
          'm4b',
          'aifc',
          'webm',
          'eac3',
          'dts',
          'amr',
          'au',
          'ra',
          'adts',
          'flac',
          'wav',
          'm4a',
          'aac',
          'aif',
          'aiff',
          'ape',
          'ogg',
          'opus',
          'oga',
          'wv',
          'mp4',
          'mka',
          'mpc',
          'wma',
          'caf',
          'ac3',
          'spx',
          'dsf',
          'dff',
          'alac',
          'tak',
          'tta',
        ],
      );
      for (final file in files) {
        if (desktop) {
          if (file.path != null) paths.add(file.path!);
        } else {
          final target = await persistAudio(
            root,
            file.name,
            file.readAsByteStream(),
          );
          paths.add(target.path);
        }
      }
    }
    if (paths.isEmpty) return null;
    if (Platform.isMacOS) {
      try {
        await _scope.invokeMethod<void>('remember', paths);
      } on PlatformException {
        throw StateError('无法保存音乐文件的访问权限，请重新选择文件或文件夹');
      } on MissingPluginException {
        throw StateError('无法保存音乐文件的访问权限，请重启应用后重新选择');
      }
    }
    return importTracks(dbPath: db, paths: paths);
  }

  Future<int?> importAndroid(
    MusicImport action,
    bool folder, {
    ValueChanged<ImportProgress>? onProgress,
  }) async {
    const captureTiming = bool.fromEnvironment('XL_PROFILE_IMPORT');
    final clock = captureTiming ? (Stopwatch()..start()) : null;
    _scope.setMethodCallHandler((call) async {
      if (call.method == 'progress' && call.arguments is int) {
        onProgress?.call((count: call.arguments as int, checked: null));
      }
    });
    try {
      final paths = await _scope.invokeListMethod<String>(action.name, {
        'folder': folder,
      });
      if (paths == null) return null;
      if (paths.isEmpty) return 0;
      if (captureTiming) {
        debugPrint('XL-IMPORT listing=${clock!.elapsedMilliseconds}ms');
        clock.reset();
      }
      onProgress?.call((count: paths.length, checked: 0));
      int? updated;
      await for (final step in importMusicFiles(dbPath: db, paths: paths)) {
        onProgress?.call((count: paths.length, checked: step.checked));
        updated = step.updated;
      }
      if (updated == null) throw MusicImportError('interrupted', '歌曲导入中断，请重试');
      if (captureTiming) {
        debugPrint('XL-IMPORT indexing=${clock!.elapsedMilliseconds}ms');
      }
      return updated;
    } on PlatformException catch (error) {
      throw MusicImportError(error.code, error.message ?? '无法访问音乐文件');
    } finally {
      _scope.setMethodCallHandler(null);
    }
  }

  Future<List<MusicFolder>> folders() async {
    if (!Platform.isAndroid) return const [];
    final result = await _scope.invokeListMethod<Object?>('folders');
    return [
      for (final entry in result ?? const [])
        if (entry case {'name': final String name, 'uri': final String uri})
          (name: name, uri: uri, unavailable: entry['unavailable'] == true),
    ];
  }

  Future<void> forgetFolder(MusicFolder folder) =>
      _scope.invokeMethod<void>('forgetFolder', {'uri': folder.uri});
}

/// A newer search, playback request, or library edit replaced this request.
class CatalogRequestCancelled implements Exception {
  const CatalogRequestCancelled();
}

class Catalog extends ChangeNotifier {
  Catalog(this.library);
  final Library library;
  late Library _pages = library;
  LibraryOrder _order = LibraryOrder.defaultOrder;
  LibraryOrder get order => _order;
  bool get canSort => library is SortableLibrary;

  Future<void> orderBy(LibraryOrder order) async {
    final source = library;
    if (_disposed || order == _order || source is! SortableLibrary) return;
    _debounce?.cancel();
    cancelAllTracks();
    _order = order;
    _pages = source.ordered(order);
    _loadedQuery = null;
    await reload();
  }

  static const pageSize = 100;
  List<LibraryTrack> tracks = [];
  bool hasMore = false;
  bool importing = false;
  // Keep high-frequency work local to visible progress cards. Rebuilding
  // playlists, search results and the home feed for each file is expensive.
  final _progress = ValueNotifier<ImportProgress>((count: 0, checked: null));
  ValueListenable<ImportProgress> get importProgress => _progress;
  int get importCount => _progress.value.count;
  bool loading = false;
  String query = '';
  String? error;
  int? matchCount;
  int _countGeneration = 0;
  int _generation = 0;
  int _allTracksGeneration = 0;
  int _edits = 0;
  String? _loadedQuery;
  Timer? _debounce;

  void filter(String value) {
    final next = value.trim();
    if (_disposed || next == query) return;
    query = next;
    matchCount = null;
    _countGeneration++;
    cancelAllTracks();
    _generation++;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), reload);
  }

  Future<void> reload({bool append = false}) async {
    if (_disposed ||
        (append && (loading || !hasMore || _loadedQuery != query))) {
      return;
    }
    final ticket = ++_generation;
    final term = query;
    final countTicket = append ? _countGeneration : ++_countGeneration;
    if (!append) matchCount = null;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final found = await _pages.search(
        term,
        append ? tracks.length : 0,
        pageSize + 1,
      );
      if (ticket != _generation) return;
      _loadedQuery = term;
      hasMore = found.length > pageSize;
      tracks = [if (append) ...tracks, ...found.take(pageSize)];
      if (!hasMore) {
        matchCount = tracks.length;
      } else if (!append && term.isNotEmpty) {
        unawaited(_countMatches(term, countTicket));
      }
    } catch (e) {
      if (ticket == _generation) error = e.toString();
    } finally {
      if (ticket == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _countMatches(String term, int ticket) async {
    var offset = pageSize;
    try {
      while (!_disposed && ticket == _countGeneration) {
        final page = await _pages.search(term, offset, pageSize);
        offset += page.length;
        if (page.length == pageSize) continue;
        if (!_disposed && ticket == _countGeneration) {
          matchCount = offset;
          notifyListeners();
        }
        return;
      }
    } catch (_) {
      // Keep the paginated results usable if the separate count fails.
    }
  }

  /// Cancel a pending play-all request when another playback action takes over.
  void cancelAllTracks() => _allTracksGeneration++;

  /// Fetch the complete result of the current query, independent of scroll
  /// pagination. A superseded request throws instead of returning partial data.
  Future<List<LibraryTrack>> allTracks() async {
    final term = query;
    final ticket = ++_allTracksGeneration;
    void checkCurrent() {
      if (_disposed ||
          _edits != 0 ||
          query != term ||
          ticket != _allTracksGeneration) {
        throw const CatalogRequestCancelled();
      }
    }

    return readAllMatches(_pages, term, checkCurrent);
  }

  /// Local play-all uses the same stable page boundaries in the library and
  /// in global search. The caller owns the lifetime of the query.
  static Future<List<LibraryTrack>> readAllMatches(
    Library library,
    String term,
    void Function() checkCurrent,
  ) async {
    final byPath = <String, LibraryTrack>{};
    var offset = 0;
    String? boundary;
    while (true) {
      checkCurrent();
      List<LibraryTrack> page;
      try {
        page = await library.search(term, offset, pageSize + 1);
      } catch (_) {
        checkCurrent();
        rethrow;
      }
      checkCurrent();
      // Re-read the first row of each new page to detect a shifted offset.
      if (boundary != null && (page.isEmpty || page.first.path != boundary)) {
        throw const CatalogRequestCancelled();
      }
      for (final track in page.take(pageSize)) {
        byPath.putIfAbsent(track.path, () => track);
      }
      if (page.length <= pageSize) return List.unmodifiable(byPath.values);
      boundary = page[pageSize].path;
      offset += pageSize;
    }
  }

  Future<int?> add(bool folder, {MusicImport action = MusicImport.pick}) async {
    if (_disposed || importing) return null;
    cancelAllTracks();
    _edits++;
    importing = true;
    _progress.value = (count: 0, checked: null);
    notifyListeners();
    try {
      final local = library;
      if (Platform.isAndroid && local is LocalLibrary) {
        return await local.importAndroid(
          action,
          folder,
          onProgress: (progress) {
            if (!_disposed) _progress.value = progress;
          },
        );
      }
      return await library.pick(folder: folder);
    } finally {
      _edits--;
      importing = false;
      if (!_disposed) await reload();
    }
  }

  Future<void> remove(LibraryTrack track) async {
    if (_disposed) return;
    cancelAllTracks();
    _edits++;
    try {
      await library.remove(track);
    } finally {
      _edits--;
    }
    if (!_disposed) await reload();
  }

  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    _generation++;
    cancelAllTracks();
    _debounce?.cancel();
    _progress.dispose();
    super.dispose();
  }
}
