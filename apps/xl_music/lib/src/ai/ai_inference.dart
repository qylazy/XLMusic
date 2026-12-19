import 'dart:convert';

import 'ai_provider.dart';
import 'ai_transport.dart';

/// No music, account, file or machine metadata is inferred from player state.
/// The caller explicitly supplies all text for a single, stateless completion.
Future<String> requestAiText({
  required AiProvider provider,
  required String baseUrl,
  required String model,
  required String key,
  required String prompt,
  required AiOperation operation,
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
  final reply = await operation.send(
    AiRequest(
      uri,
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
          'store': false,
          'stream': plan,
        } else ...{
          'messages': messages,
          'stream': false,
          if (claude) 'max_tokens': 1024,
        },
      }),
    ),
    timeout: const Duration(seconds: 60),
  );
  if (reply.status == 404 ||
      (const {400, 403, 422}.contains(reply.status) &&
          _isModelError(_readError(reply.body)))) {
    throw plan
        ? AiException.planModelUnavailable
        : AiException.modelUnavailable;
  }
  reply.requireSuccess(plan: plan);
  if (plan) return _readEvents(reply.body);
  final data = reply.json;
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

// An interrupted stream may contain plausible text. Only a completed
// response confirms that the request actually succeeded.
String _readEvents(String body) {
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
            if (response['error'] != null ||
                (response['status'] != null &&
                    response['status'] != 'completed')) {
              throw AiException.invalidResponse;
            }
            if (output.isEmpty) return _responseText(response);
          }
          return _valid(output.toString());
        case 'response.failed' || 'error' || 'response.incomplete':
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
