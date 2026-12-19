part of 'ai_connections.dart';

final class _ApiSecret {
  _ApiSecret(this.provider, this.url, this.model, this.key) {
    if (!provider.acceptsKey) throw AiException.invalidKey;
    if (url != normalizeAiBase(provider, url)) {
      throw AiException.invalidEndpoint;
    }
    if (!RegExp(r'^[!-~]{1,256}$').hasMatch(model)) {
      throw AiException.invalidModel;
    }
    if (!(provider == AiProvider.custom &&
            isLoopback(Uri.parse(url)) &&
            key.isEmpty) &&
        !RegExp(r'^[!-~]{1,4096}$').hasMatch(key)) {
      throw AiException.invalidKey;
    }
  }
  final AiProvider provider;
  final String url, model, key;

  AiConnectionState get snapshot =>
      AiConnectionState(model: model, baseUrl: url, configured: true);
  Map<String, dynamic> toJson() => {'url': url, 'model': model, 'key': key};
}

final class _PlanBook {
  _PlanBook(this.sessions, this.activeSlot);
  final List<PlanSession> sessions;
  int? activeSlot;
  PlanSession? get active => activeSlot == null ? null : at(activeSlot!);

  PlanSession at(int slot) {
    if (slot < 0 || slot >= sessions.length) throw AiException.needsSetup;
    return sessions[slot];
  }

  void activate(PlanSession session) {
    final slot = sessions.indexWhere(
      (entry) => entry.clientId == session.clientId,
    );
    if (slot < 0) {
      activeSlot = sessions.length;
      sessions.add(session);
    } else {
      if (at(slot).subject != session.subject) throw AiException.loginFailed;
      sessions[slot] = session;
      activeSlot = slot;
    }
  }

  Map<String, dynamic> toJson() => {
    'active': activeSlot,
    'accounts': sessions.map((s) => s.toJson()).toList(),
  };
}

final class _AiStorage {
  _AiStorage(Directory root, this._native)
    : _root = Directory(p.join(root.path, 'ai-connections-v1'));
  final AccountNativeCall _native;
  final Directory _root;
  static final _writers = <String>{};
  static const _limit = 256 * 1024;
  File get _index => File(p.join(_root.path, 'settings.json'));

  Future<Map<String, dynamic>> readIndex() async {
    try {
      if (!await _index.exists() || await _index.length() > 8192) return {};
      final value = jsonDecode(await _index.readAsString());
      if (value case final Map<String, dynamic> data
          when data['version'] == 1) {
        return data;
      }
    } catch (_) {
      // The index is only a hint. Never remove Keychain items on a read error.
    }
    return {};
  }

  Future<void> writeIndex(Map<String, dynamic> data) async {
    final stage = File(
      p.join(_root.path, 'settings.${newAiHostId().substring(9)}.tmp'),
    );
    try {
      await stage.create(exclusive: true);
      await stage.writeAsString(jsonEncode(data), flush: true);
      await stage.rename(_index.path);
    } finally {
      if (await stage.exists()) await stage.delete();
    }
  }

  /// Serialize refresh-token rotation both within the process and against
  /// separately launched copies of this local desktop app.
  Future<T> exclusive<T>(Future<T> Function() work) async {
    final key = p.normalize(p.absolute(_root.path));
    if (!_writers.add(key)) throw AiException.busy;
    try {
      await _root.create(recursive: true);
      final file = await File(p.join(_root.path, 'writer.lock'))
          .open(mode: FileMode.append);
      try {
        try {
          await file.lock(FileLock.exclusive);
        } on FileSystemException {
          throw AiException.busy;
        }
        return await work();
      } finally {
        await file.close();
      }
    } finally {
      _writers.remove(key);
    }
  }

  Future<Object?> _secret(
    AiProvider provider,
    String method, [
    String? value,
  ]) async {
    try {
      final result = await _native('aiSecret$method', {
        'provider': provider.name,
        'value': ?value,
      });
      if (result == false) throw AiException.storage;
      return result;
    } catch (_) {
      throw AiException.storage;
    }
  }

  Future<void> open(String url) async {
    try {
      if (await _native('aiOpenExternal', {'url': url}) == false) {
        throw AiException.unavailable;
      }
    } catch (_) {
      throw AiException.unavailable;
    }
  }

  Future<void> write(AiProvider provider, Map<String, dynamic> data) async {
    final encoded = jsonEncode({
      'version': 1,
      'provider': provider.name,
      ...data,
    });
    if (utf8.encode(encoded).length > _limit) throw AiException.storage;
    await _secret(provider, 'Write', encoded);
  }

  Future<void> remove(AiProvider provider) async {
    await _secret(provider, 'Delete');
  }

  Future<Map<String, dynamic>?> _read(AiProvider provider) async {
    final raw = await _secret(provider, 'Read');
    if (raw == null) return null;
    if (raw is! String || raw.length > _limit) throw AiException.storage;
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value['version'] != 1 ||
        value['provider'] != provider.name) {
      throw AiException.storage;
    }
    return value;
  }

  Future<_ApiSecret?> api(AiProvider provider) async {
    try {
      final raw = await _read(provider);
      if (raw == null) return null;
      return _ApiSecret(
        provider,
        raw['url'] as String,
        raw['model'] as String,
        raw['key'] as String,
      );
    } catch (_) {
      throw AiException.storage;
    }
  }

  Future<_PlanBook> plan() async {
    try {
      final raw = await _read(_plan);
      if (raw == null) return _PlanBook([], null);
      final sessions = (raw['accounts'] as List)
          .cast<Map<String, dynamic>>()
          .map(PlanSession.restore)
          .toList();
      final slots = sessions.map((v) => v.clientId).toSet();
      final active = raw['active'] as int;
      if (slots.length != sessions.length ||
          active < 0 ||
          active >= sessions.length) {
        throw AiException.storage;
      }
      return _PlanBook(sessions, active);
    } catch (_) {
      throw AiException.storage;
    }
  }
}
