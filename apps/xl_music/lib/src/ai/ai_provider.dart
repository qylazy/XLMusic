import 'package:flutter/foundation.dart';

/// Separate sign-in and API key namespaces even where the HTTP host is shared.
enum AiProvider {
  chatgpt('ChatGPT', 'https://api.openai.com/v1', ''),
  openai('OpenAI', 'https://api.openai.com/v1', 'gpt-6.3-astra'),
  anthropic('Anthropic', 'https://api.anthropic.com/v1', 'claude-haiku-4-5'),
  gemini(
    'Google Gemini',
    'https://generativelanguage.googleapis.com/v1beta/openai',
    'gemini-helium',
  ),
  deepseek('DeepSeek', 'https://api.deepseek.com', 'deepseek-flash'),
  qwen(
    '通义千问',
    'https://dashscope.aliyuncs.com/compatible-mode/v1',
    'qwen-plus',
  ),
  moonshot('Kimi', 'https://api.moonshot.cn/v1', 'kimi-k3.1-pro'),
  zhipu('智谱 GLM', 'https://open.bigmodel.cn/api/paas/v4', 'glm-5.3-flash'),
  doubao(
    '豆包',
    'https://ark.cn-beijing.volces.com/api/v3',
    'doubao-seed-2-2-turbo-261215',
  ),
  openrouter(
    'OpenRouter',
    'https://openrouter.ai/api/v1',
    'openai/gpt-6.2-sol',
  ),
  ollama('Ollama Cloud', 'https://ollama.com/api', 'gemma4:31b'),
  custom('自定义兼容服务', '', '');

  const AiProvider(this.label, this.baseUrl, this.defaultModel);
  final String label;
  final String baseUrl;
  final String defaultModel;
  bool get acceptsKey => this != chatgpt;

  String get englishLabel => switch (this) {
    qwen => 'Qwen',
    zhipu => 'Zhipu GLM',
    doubao => 'Doubao',
    custom => 'OpenAI compatible',
    _ => label,
  };
}

@immutable
final class AiConnectionState {
  const AiConnectionState({
    required this.model,
    required this.baseUrl,
    this.configured = false,
    this.tested = false,
    this.models = const [],
    this.displayNames = const {},
    this.effort = "",
    this.levels = const {},
  });

  final bool configured;
  final String model;
  final String baseUrl;
  final List<String> models;
  final Map<String, String> displayNames;
  final String effort;
  final Map<String, List<String>> levels;
  List<String> effortsFor(String slug) =>
      levels[slug] ??
      (RegExp(r'^gpt-[56](?:[.-]|$)').hasMatch(slug)
          ? const ['low', 'medium', 'high']
          : const []);
  final bool tested;

  String get modelLabel => displayNames[model] ?? model;

  AiConnectionState withTest(bool passed) => AiConnectionState(
    model: model,
    baseUrl: baseUrl,
    configured: configured,
    tested: passed,
    models: models,
    displayNames: displayNames,
    effort: effort,
    levels: levels,
  );
}

/// A local slot, never a subject, OAuth client ID, or access token.
@immutable
final class AiPlanAccount {
  const AiPlanAccount(this.slot, this.label, this.connected);

  final int slot;
  final String label;
  final bool connected;
}

/// Only fixed UI strings are exposed. Token, socket and platform exceptions are
/// intentionally not chained into the app's error messages or diagnostics.
enum AiException implements Exception {
  busy('另一项 AI 操作正在进行', 'Another AI operation is in progress.'),
  cancelled('已取消', 'Cancelled.'),
  invalidKey('请输入有效的 API Key', 'Enter a valid API key.'),
  invalidModel('请输入可用的模型名称', 'Enter a valid model name.'),
  modelUnavailable(
    '模型不可用，请修改模型 ID 并检查服务地址',
    'Model unavailable. Change the model ID and check the endpoint.',
  ),
  planModelUnavailable(
    '当前模型不可用，请刷新模型并重新选择',
    'This model is unavailable. Refresh the model list and choose another.',
  ),
  invalidEndpoint(
    '请输入 HTTPS 服务地址，本机服务也可用 HTTP',
    'Use HTTPS, or HTTP for a local service.',
  ),
  changedEndpoint('地址已更改，请重新输入密钥', 'Re-enter the API key for the new address.'),
  needsSetup('请先连接这项服务', 'Connect this service first.'),
  storage('无法访问安全存储，请重试', 'Could not access secure storage. Try again.'),
  unavailable(
    '无法打开浏览器，请检查系统设置',
    'Could not open the browser. Check system settings.',
  ),
  handshake(
    '与 AI 服务建立安全连接失败，请检查网络或代理后重试',
    'Secure connection failed. Check the network or proxy.',
  ),
  serverUnavailable(
    'AI 服务暂时不可用（5xx），请稍后重试',
    'AI service temporarily unavailable (5xx).',
  ),
  offline('无法连接 AI 服务，请检查网络和服务地址', 'Check the connection and service address.'),
  timeout('连接超时，请重试', 'Connection timed out. Try again.'),
  firstResponseTimeout(
    '等待 AI 首次响应超时，请检查网络或稍后重试',
    'Timed out waiting for the first AI response.',
  ),
  streamIdle(
    'AI 回复中断，连续 120 秒未收到数据',
    'No data received from AI for 120 seconds.',
  ),
  generationTimeout(
    '本次 AI 请求已达到 5 分钟上限',
    'The AI request reached its five-minute limit.',
  ),
  outputLimit(
    'AI 回复达到输出上限，未能生成完整结果',
    'The response reached its output limit before finishing.',
  ),
  incompleteResponse(
    'AI 回复未完成，请重试',
    'The AI response was incomplete. Please retry.',
  ),
  invalidResponse(
    'AI 服务未返回有效结果，请检查模型和服务地址',
    'Check the model and endpoint. No usable response was returned.',
  ),
  rejected('请检查 API Key 和模型访问权限', 'Check the API key and model access.'),
  noPlan('未授权使用 ChatGPT 方案，请重新授权', 'Allow ChatGPT plan usage when signing in.'),
  noModels(
    '此账号暂无可用模型，请检查方案后刷新',
    'No eligible models. Check your plan and refresh.',
  ),
  loginExpired('请重新登录 ChatGPT', 'Sign in to ChatGPT again.'),
  loginFailed(
    '无法核验 ChatGPT 登录，请重新授权',
    'Could not verify your ChatGPT sign-in. Try again.',
  ),
  loginDenied('已取消 ChatGPT 授权', 'ChatGPT authorization was declined.'),
  revocationUnconfirmed(
    '本机已退出，远端撤销未确认。可在 ChatGPT 设置中断开连接',
    'Signed out locally. Confirm disconnection in ChatGPT settings.',
  ),
  planLimit(
    '已达到 ChatGPT 用量限制，请查看用量',
    'Check your ChatGPT plan usage and limits.',
  ),
  rateLimit('请求受限，请检查额度或稍后再试', 'Check your quota or try again later.'),
  promptTooLong(
    '请输入不超过 32,000 个字符的内容',
    'Use a prompt of 32,000 characters or fewer.',
  ),
  redirect('服务返回重定向，已停止请求', 'Redirect blocked. Check the service address.');

  const AiException(this.message, this.english);
  final String message;
  final String english;
  @override
  String toString() => message;
}
