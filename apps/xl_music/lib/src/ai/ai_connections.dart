import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../accounts/connection.dart' show AccountNativeCall, AccountOperation;
import 'ai_inference.dart';
import 'ai_oauth.dart';
import 'ai_provider.dart';
import 'ai_transport.dart';

export 'ai_provider.dart';
export 'ai_inference.dart' show AiUsageMeter;
export 'ai_transport.dart' show AiReply, AiRequest, AiTransport;

part 'ai_storage.dart';
part 'ai_usage.dart';

const _plan = AiProvider.chatgpt;

/// UI snapshots never carry keys or OAuth tokens. Startup reads only a
/// non-sensitive local index; network and Keychain work require an explicit
/// command. Disconnecting never silently falls back to a different paid API.
final class AiConnections extends ChangeNotifier {
  AiConnections({
    required Directory root,
    required AccountNativeCall nativeCall,
    this._transport,
    DateTime Function()? clock,
  }) : _store = _AiStorage(root, nativeCall),
       _clock = clock ?? DateTime.now;

  final _AiStorage _store;
  late final usage = AiUsageHistory._(_store, _clock);
  final AiTransport? _transport;
  final DateTime Function() _clock;
  final _states = <AiProvider, AiConnectionState>{};
  AiOperation? _operation;
  AiProvider? _busy;
  AiProvider? get busy => _busy;
  bool _disposed = false;
  bool _loaded = false;
  bool get loaded => _loaded;
  Future<void>? _loading;
  AiProvider _selected = _plan;
  AiProvider get selected => _selected;
  String? _host;
  bool get hasPlanRegistration => _host != null;
  bool _welcomed = false;
  bool get showPlanWelcome =>
      !_welcomed && _planSignedIn && state(_plan).configured;
  List<AiPlanAccount> _accounts = const [];
  List<AiPlanAccount> get accounts => _accounts;
  int? _activeAccount;
  int? get activeAccount => _activeAccount;
  bool _planSignedIn = false;
  bool get planSignedIn => _planSignedIn;

  AiConnectionState state(AiProvider provider) =>
      _states[provider] ??
      AiConnectionState(
        model: provider.defaultModel,
        baseUrl: provider.baseUrl,
      );

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final raw = await _store.readIndex();
    await usage.refresh();
    if (_disposed) return;
    _selected = AiProvider.values.asNameMap()[raw['selected']] ?? _plan;
    _welcomed = raw['welcome'] == true;
    final host = raw['host'];
    if (host is String &&
        RegExp(
          r'^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(host)) {
      _host = host;
    }
    if (raw['configured'] case final List<dynamic> configured) {
      for (final provider in AiProvider.values.where(
        (v) => configured.contains(v.name),
      )) {
        // Rehydrate the exact model and endpoint from secure storage only
        // when the user visits this provider or invokes an AI action.
        _states[provider] = AiConnectionState(
          model: '',
          baseUrl: provider.baseUrl,
          configured: true,
        );
      }
    }
    _loaded = true;
    _notify();
  }

  Future<void> _persist() => _store.writeIndex({
    'version': 1,
    'selected': _selected.name,
    'configured': [
      for (final p in AiProvider.values)
        if (state(p).configured) p.name,
    ],
    'host': ?_host,
    'welcome': _welcomed,
  });

  /// Expand a saved provider in settings. This never initiates sign-in.
  Future<void> prepare(AiProvider provider) =>
      _run(provider, (operation) async {
        if (provider == _plan) {
          final book = await _store.plan();
          _publishPlan(book, keepModels: true);
        } else {
          final saved = await _store.api(provider);
          if (saved == null) {
            _states.remove(provider);
          } else {
            final previous = state(provider);
            _states[provider] = saved.snapshot.withTest(
              previous.tested &&
                  previous.model == saved.model &&
                  previous.baseUrl == saved.url,
            );
          }
        }
        await _persist();
      });

  Future<void> select(AiProvider provider) => _run(provider, (operation) async {
    if (!state(provider).configured) throw AiException.needsSetup;
    final previous = _selected;
    _selected = provider;
    try {
      await _persist();
    } catch (_) {
      _selected = previous;
      rethrow;
    }
  });

  Future<void> save(
    AiProvider provider, {
    String? apiKey,
    String? model,
    String? effort,
    String? baseUrl,
  }) => _run(provider, (operation) async {
    if (provider == _plan) {
      if (apiKey != null || baseUrl != null) throw AiException.invalidKey;
      final book = await _store.plan();
      final session = book.active;
      if (session == null || !session.connected) throw AiException.needsSetup;
      final previous = state(_plan);
      final slug = model?.trim() ?? session.model;
      if (_activeAccount != book.activeSlot ||
          !previous.models.contains(slug)) {
        throw AiException.invalidModel;
      }
      final selected = effort ?? (slug == session.model ? session.effort : '');
      if (selected.isNotEmpty &&
          !previous.effortsFor(slug).contains(selected)) {
        throw AiException.invalidModel;
      }
      session.effort = selected;
      session.levels.addAll(previous.levels);
      session.model = slug;
      await _writePlan(book, models: previous.displayNames);
      return;
    }
    final key = apiKey?.trim() ?? '';
    final before = _states.values.any((v) => v.configured);
    final saved =
        key.isEmpty ||
            model == null ||
            baseUrl == null && provider == AiProvider.custom
        ? await _store.api(provider)
        : null;
    final url = normalizeAiBase(
      provider,
      baseUrl ?? saved?.url ?? provider.baseUrl,
    );
    if (key.isEmpty && saved != null && saved.url != url) {
      throw AiException.changedEndpoint;
    }
    final next = _ApiSecret(
      provider,
      url,
      model?.trim() ?? saved?.model ?? provider.defaultModel,
      key.isEmpty ? saved?.key ?? '' : key,
    );
    operation.check();
    await _store.write(provider, next.toJson());
    _states[provider] = next.snapshot;
    if (!before) _selected = provider;
    await _persist();
  });

  Future<void> connectChatGpt({bool newAccount = false, int? slot}) =>
      _run(_plan, (operation) async {
        final before = _states.values.any((v) => v.configured);
        final book = await _store.plan();
        _host ??= newAiHostId();
        await _persist();
        final previous = newAccount
            ? null
            : slot == null
            ? book.active
            : book.at(slot);
        final auth = PlanAuth(operation, _clock);
        final verified = await auth.signIn(_host!, previous, _store.open);
        operation.check();
        book.activate(verified);
        if (!before && verified.connected) _selected = _plan;
        // Store a new grant before fetching the catalog. Offline or empty model
        // results can then be retried without making the user sign in again.
        await _writePlan(book);
        if (!verified.connected) throw AiException.noPlan;
        await _fetchModels(book, auth);
      });

  Future<void> refreshModels() => _run(_plan, (operation) async {
    final book = await _store.plan();
    final auth = PlanAuth(operation, _clock);
    await _ensurePlan(book);
    await _fetchModels(book, auth);
  });

  Future<void> switchAccount(int slot) => _run(_plan, (operation) async {
    final book = await _store.plan();
    if (!book.at(slot).connected) throw AiException.loginExpired;
    book.activeSlot = slot;
    await _ensurePlan(book);
    await _fetchModels(book, PlanAuth(operation, _clock));
  });

  Future<void> _fetchModels(_PlanBook book, PlanAuth auth) async {
    final session = book.active!;
    final models = await auth.models(session);
    if (!models.containsKey(session.model)) {
      session.model = models.keys.first;
      session.effort = '';
    }
    if (session.levels[session.model]?.contains(session.effort) == false) {
      session.effort = '';
    }
    await _writePlan(book, models: models);
  }

  void _publishPlan(
    _PlanBook book, {
    Map<String, String>? models,
    bool keepModels = false,
  }) {
    final session = book.active;
    final old = state(_plan);
    final preserve =
        keepModels &&
        book.activeSlot == _activeAccount &&
        session?.model == old.model &&
        session?.connected == true;
    final names =
        models ?? (preserve ? old.displayNames : const <String, String>{});
    _accounts = List.unmodifiable([
      for (final (index, account) in book.sessions.indexed)
        AiPlanAccount(
          index,
          '${index + 1} · ${account.email ?? "ChatGPT"}',
          account.connected,
        ),
    ]);
    _activeAccount = book.activeSlot;
    _planSignedIn = session?.signedIn == true;
    _states[_plan] = AiConnectionState(
      model: session?.model ?? '',
      baseUrl: _plan.baseUrl,
      configured: session?.connected == true,
      models: List.unmodifiable(names.keys),
      displayNames: Map.unmodifiable(names),
      effort: session?.effort ?? '',
      levels: models != null
          ? Map.unmodifiable(session!.levels)
          : preserve
          ? old.levels
          : const {},
      tested: preserve && old.tested,
    );
  }

  Future<void> _writePlan(
    _PlanBook book, {
    Map<String, String>? models,
    bool keepModels = false,
  }) async {
    await _store.write(_plan, book.toJson());
    _publishPlan(book, models: models, keepModels: keepModels);
    await _persist();
  }

  Future<PlanSession> _ensurePlan(_PlanBook book) async {
    final session = book.active;
    if (session == null) throw AiException.needsSetup;
    if (!session.signedIn) throw AiException.loginExpired;
    if (!session.connected) throw AiException.noPlan;
    _operation!.check();
    if (session.due(_clock())) {
      // Rotation is single-writer and must finish even if the invoking view
      // closes after the server has already consumed the old refresh token.
      final auth = PlanAuth(AiOperation(_transport), _clock);
      try {
        await auth.renew(session);
      } on AiException catch (error) {
        if (error == AiException.loginExpired || error == AiException.noPlan) {
          session.clear();
          await _writePlan(book);
        }
        rethrow;
      }
      await _writePlan(book, keepModels: true);
      if (!session.connected) throw AiException.noPlan;
      _operation!.check();
    }
    return session;
  }

  Future<void> test(AiProvider provider) => _run(provider, (operation) async {
    _states[provider] = state(provider).withTest(false);
    await _generate(
      provider,
      'Reply with OK only.',
      operation,
      purpose: AiPurpose.test,
    );
    _states[provider] = state(provider).withTest(true);
  });

  Future<String> generate(
    String prompt, {
    AiProvider? provider,
    AiPurpose purpose = AiPurpose.general,
    AccountOperation? cancellation,
    ({String baseUrl, String model})? expected,
    AiUsageMeter? meter,
  }) async {
    await load();
    cancellation?.check();
    final target = provider ?? _selected;
    return _run(target, (op) async {
      final detach = cancellation?.onCancel(op.cancel);
      try {
        op.check();
        return await _generate(
          target,
          prompt,
          op,
          expected: expected,
          purpose: purpose,
          meter: meter,
        );
      } finally {
        detach?.call();
      }
    });
  }

  Future<String> _generate(
    AiProvider provider,
    String prompt,
    AiOperation operation, {
    required AiPurpose purpose,
    ({String baseUrl, String model})? expected,
    AiUsageMeter? meter,
  }) async {
    if (prompt.trim().isEmpty ||
        (prompt.length > 32000 && meter?.allowLargeInput != true)) {
      throw AiException.promptTooLong;
    }
    final String key, model, base;
    var effort = '';
    if (provider == _plan) {
      final book = await _store.plan();
      final session = await _ensurePlan(book);
      if (session.model.isEmpty) {
        await _fetchModels(book, PlanAuth(operation, _clock));
      }
      key = session.access;
      model = session.model;
      effort = session.effort;
      base = provider.baseUrl;
      _publishPlan(book, keepModels: true);
    } else {
      final secret = await _store.api(provider);
      if (secret == null) throw AiException.needsSetup;
      key = secret.key;
      model = secret.model;
      base = secret.url;
      _states[provider] = secret.snapshot.withTest(state(provider).tested);
    }
    operation.check();
    if (expected != null &&
        (expected.model != model ||
            expected.baseUrl != base ||
            _selected != provider)) {
      throw AiException.needsSetup;
    }
    final started = _clock();
    final count =
        meter ??
        AiUsageMeter(
          maxOutputTokens: provider == AiProvider.anthropic ? 1024 : null,
        );
    String? result;
    var status = AiOutcome.failed;
    try {
      result = await requestAiText(
        effort: effort,
        provider: provider,
        baseUrl: base,
        model: model,
        key: key,
        prompt: prompt,
        operation: operation,
        meter: count,
      );
      status = AiOutcome.success;
      return result;
    } on AiException catch (e) {
      if (e == AiException.cancelled) status = AiOutcome.cancelled;
      rethrow;
    } finally {
      if (count.sent) {
        final amount =
            count.total ??
            (result == null
                ? null
                : 32 +
                      ((utf8.encode(prompt).length +
                              utf8.encode(result).length +
                              1) ~/
                          2));
        await usage._append(
          AiUsageRow(
            started,
            provider,
            provider == AiProvider.custom ? '' : model,
            purpose,
            status,
            amount,
            count.total == null && amount != null,
          ),
        );
      }
    }
  }

  Future<void> disconnect(AiProvider provider) =>
      _run(provider, (operation) async {
        if (provider == _plan) {
          final book = await _store.plan();
          final session = book.active;
          if (session != null) {
            final confirmed = await PlanAuth(operation, _clock).revoke(session);
            session.clear();
            await _writePlan(book);
            if (!confirmed) throw AiException.revocationUnconfirmed;
            return;
          }
        }
        await _store.remove(provider);
        _states.remove(provider);
        await _persist();
      });

  Future<void> acknowledgePlan() => _run(_plan, (operation) async {
    _welcomed = true;
    await _persist();
  });

  Future<void> manageUsage() =>
      _store.open('https://chatgpt.com/settings/usage');

  void cancel() => _operation?.cancel();

  Future<T> _run<T>(
    AiProvider provider,
    Future<T> Function(AiOperation) action,
  ) async {
    await load();
    if (_disposed) throw AiException.cancelled;
    if (_operation != null) throw AiException.busy;
    final operation = _operation = AiOperation(_transport);
    _busy = provider;
    _notify();
    try {
      return await _store.exclusive(() async {
        operation.check();
        return action(operation);
      });
    } on AiException {
      rethrow;
    } on TimeoutException {
      throw AiException.timeout;
    } on FileSystemException {
      throw AiException.storage;
    } catch (_) {
      throw AiException.invalidResponse;
    } finally {
      _operation = null;
      _busy = null;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    usage.dispose();
    super.dispose();
  }
}
