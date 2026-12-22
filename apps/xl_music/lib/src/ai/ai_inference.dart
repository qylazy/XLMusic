import 'dart:convert';

import 'ai_provider.dart';
import 'ai_transport.dart';

/// Per-request counters only. The caller may use `sent` to release a token
/// reservation if validation or authentication failed before inference.
final class AiUsageMeter {
  AiUsageMeter({
    required this.maxOutputTokens,
    this.allowLargeInput = false,
    this.onText,
    this.onAccepted,
    this.onConnectionAttempt,
  });
  final void Function(int)? onConnectionAttempt;
  final void Function()? onAccepted;
  final void Function(String delta)? onText;

  final bool allowLargeInput;
  final int? maxOutputTokens;
  bool _sent = false;
  bool get sent => _sent;
  int? _total;
  int? get total => _total;

  void _record(Map<dynamic, dynamic> response) {
    int? count(Object? value) =>
        value is int && value >= 0 && value <= 100000000 ? value : null;
    final usage = response['usage'];
    final fields = usage is Map ? usage : response;
    final total = count(fields['total_tokens']);
    if (total != null && total > 0) {
      _total = total;
      return;
    }
    final input = count(
      fields['input_tokens'] ??
          fields['prompt_tokens'] ??
          fields['prompt_eval_count'],
    );
    final output = count(
      fields['output_tokens'] ??
          fields['completion_tokens'] ??
          fields['eval_count'],
    );
    if (input == null || output == null) return;
    // Anthropic reports cached input separately. Other vendors' nested
    // reasoning and cached-token details are already included in the totals.
    final combined =
        input +
        output +
        (count(fields['cache_creation_input_tokens']) ?? 0) +
        (count(fields['cache_read_input_tokens']) ?? 0);
    if (combined > 0) _total = combined;
  }
}

/// No music, account, file or machine metadata is inferred from player state.
/// The caller explicitly supplies all text for a single, stateless completion.
Future<String> requestAiText({
  required AiProvider provider,
  required String baseUrl,
  required String model,
  required String key,
  required String prompt,
  String effort = '',
  required AiOperation operation,
  AiUsageMeter? meter,
}) async {
  final plan = provider == AiProvider.chatgpt;
  final responses =
      plan || provider == AiProvider.openai || provider == AiProvider.doubao;
  final claude = provider == AiProvider.anthropic;
  final ollama = provider == AiProvider.ollama;
  final route = responses
      ? 'responses'
      : claude
      ? 'messages'
      : ollama
      ? 'chat'
      : 'chat/completions';
  final messages = [
    {'role': 'user', 'content': prompt},
  ];
  final uri = Uri.parse('${normalizeAiBase(provider, baseUrl)}/$route');
  operation.check();
  meter?._sent = true;
  final reply = await operation.send(
    AiRequest(
      uri,
      onConnectionAttempt: meter?.onConnectionAttempt,
      onEvent: !plan || (meter?.onText == null && meter?.onAccepted == null)
          ? null
          : (raw) {
              // Only public answer text is previewed. Completion is checked below.
              if (raw == '[DONE]') return;
              final event = AiReply(200, raw).json;
              if (event['type'] == 'response.created') {
                meter?.onAccepted?.call();
              }
              if (event case {
                'type': 'response.output_text.delta',
                'delta': final String delta,
              }) {
                meter?.onText?.call(delta);
              }
            },
      headers: {
        'content-type': 'application/json',
        'accept': plan ? 'text/event-stream' : 'application/json',
        if (claude) ...{
          'x-api-key': key,
          'anthropic-version': '2023-06-01',
        } else if (key.isNotEmpty)
          'authorization': 'Bearer $key',
      },
      body: jsonEncode({
        'model': model,
        if (responses) ...{
          'input': messages,
          if (plan && effort.isNotEmpty) 'reasoning': {'effort': effort},
          'store': false,
          'stream': plan,
          if (meter?.maxOutputTokens case final int limit)
            'max_output_tokens': limit,
        } else ...{
          'messages': messages,
          'stream': false,
          if (meter?.maxOutputTokens case final int limit)
            if (ollama)
              'options': {'num_predict': limit}
            else
              'max_tokens': limit
          else if (claude)
            // Messages requires max_tokens even without a daily budget.
            'max_tokens': meter == null ? 1024 : 4096,
        },
      }),
    ),
    timeout: plan ? const Duration(minutes: 5) : const Duration(seconds: 60),
    idleTimeout: plan ? const Duration(seconds: 120) : null,
  );
  if (reply.status == 404 ||
      (const {400, 403, 422}.contains(reply.status) &&
          _isModelError(_readError(reply.body)))) {
    throw plan
        ? AiException.planModelUnavailable
        : AiException.modelUnavailable;
  }
  if (reply.status >= 500 && reply.status < 600) {
    throw AiException.serverUnavailable;
  }
  reply.requireSuccess(plan: plan);
  if (plan) return _readEvents(reply.body, meter);
  final data = reply.json;
  meter?._record(data);
  if (data['error'] != null) {
    if (_isModelError(data)) throw AiException.modelUnavailable;
    throw AiException.invalidResponse;
  }
  if (responses) return _responseText(data);
  if (data['content'] case final List<dynamic> parts when claude) {
    return _valid(_content(parts));
  }
  if (data case {'done': true, 'message': {'content': final String result}}
      when ollama) {
    return _valid(result);
  }
  if (data['choices'] case [{'message': {'content': final String result}}, ...]
      when !claude && !ollama) {
    return _valid(result);
  }
  throw AiException.invalidResponse;
}

// Inspect machine codes only. Vendor messages can echo request data.
Map<String, dynamic> _readError(String body) {
  try {
    return AiReply(0, body).json;
  } on AiException {
    return const {};
  }
}

bool _isModelError(Map<dynamic, dynamic> data) {
  final response = data['response'];
  if (response is Map) return _isModelError(response);
  final error = data['error'];
  final source = error is Map ? error : data;
  return source['param'] == 'model' ||
      const {
        'model_not_found',
        'model_unavailable',
        'invalid_model',
        'unsupported_model',
        'model_not_available',
        'model_deprecated',
        'model_not_supported',
        'InvalidEndpointOrModel.NotFound',
        'Model.NotFound',
      }.contains(source['code']);
}

String _content(List<dynamic> parts) => [
  for (final part in parts)
    if (part case {'type': 'text' || 'output_text', 'text': final String text})
      text,
].join();

String _valid(String value) {
  if (value.trim().isEmpty) throw AiException.invalidResponse;
  return value.trim();
}

String _responseText(Map<dynamic, dynamic> response) {
  if (response['error'] != null ||
      (response['status'] != null && response['status'] != 'completed')) {
    throw AiException.invalidResponse;
  }
  if (response['output_text'] case final String text) return _valid(text);
  if (response['output'] case final List<dynamic> outputs) {
    return _valid(
      [
        for (final item in outputs)
          if (item case {
            'type': 'message',
            'content': final List<dynamic> parts,
          })
            _content(parts),
      ].join('\n'),
    );
  }
  throw AiException.invalidResponse;
}

Never _incomplete(Map<dynamic, dynamic> response) {
  if (response['incomplete_details'] case {'reason': 'max_output_tokens'}) {
    throw AiException.outputLimit;
  }
  throw AiException.incompleteResponse;
}

// An interrupted stream may contain plausible text. Only a completed
// response confirms that the request actually succeeded.
String _readEvents(String body, AiUsageMeter? meter) {
  final output = StringBuffer();
  final fields = <String>[];
  for (final line in [...const LineSplitter().convert(body), '']) {
    if (line.startsWith('data:')) {
      fields.add(line.substring(5).trimLeft());
    } else if (line.isEmpty && fields.isNotEmpty) {
      final raw = fields.join('\n');
      fields.clear();
      if (raw == '[DONE]') break;
      final event = AiReply(200, raw).json;
      switch (event['type']) {
        case 'response.output_text.delta':
          if (event['delta'] case final String delta) output.write(delta);
        case 'response.completed':
          if (event['response'] case final Map<dynamic, dynamic> response) {
            meter?._record(response);
            if (response['status'] == 'incomplete') _incomplete(response);
            if (response['error'] != null ||
                (response['status'] != null &&
                    response['status'] != 'completed')) {
              throw AiException.invalidResponse;
            }
            if (output.isEmpty) return _responseText(response);
          }
          return _valid(output.toString());
        case 'response.failed' || 'error' || 'response.incomplete':
          if (event['response'] case final Map<dynamic, dynamic> response) {
            meter?._record(response);
            if (event['type'] == 'response.incomplete') _incomplete(response);
          }
          if (_isModelError(event)) throw AiException.planModelUnavailable;
          if (event
              case {'code': 'subscription_sharing_usage_limit_exceeded'} ||
                  {
                    'error': {
                      'code': 'subscription_sharing_usage_limit_exceeded',
                    },
                  } ||
                  {
                    'response': {
                      'error': {
                        'code': 'subscription_sharing_usage_limit_exceeded',
                      },
                    },
                  }) {
            throw AiException.planLimit;
          }
          throw AiException.invalidResponse;
      }
    }
  }
  throw AiException.invalidResponse;
}
