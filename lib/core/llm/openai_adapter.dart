import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import 'llm_client.dart';
import 'prompt_post_processor.dart';
import 'provider_models.dart';

/// OpenAI 的 `/chat/completions` 流式协议。
///
/// 这一套同时也是 DeepSeek / Kimi / 通义 / 豆包 / 硅基流动 / OpenRouter / Groq /
/// Ollama / LM Studio / Command Code / OpenCode Zen 的协议——只要对方在 `/v1`
/// 上兼容，就能直接跑。
class OpenAiAdapter extends SseAdapterBase {
  OpenAiAdapter({super.dio});

  @override
  LlmProtocol get protocol => LlmProtocol.openai;

  @override
  Stream<LlmChunk> stream(LlmRequest request, {LlmCancelToken? cancelToken}) {
    if (!request.stream) {
      return postJson(
        url: buildUrl(request.provider),
        body: buildBody(request),
        headers: buildHeaders(request.provider, stream: false),
        parseResponse: parseJsonResponse,
        cancelToken: cancelToken,
      );
    }
    return postSse(
      url: buildUrl(request.provider),
      body: buildBody(request),
      headers: buildHeaders(request.provider),
      cancelToken: cancelToken,
    );
  }

  /// `{baseUrl}/chat/completions`，手填时已经带了路径就不重复拼。
  String buildUrl(ProviderConfig provider) {
    final base = normalizeBaseUrl(provider.baseUrl);
    if (base.endsWith('/chat/completions')) return base;
    return '$base/chat/completions';
  }

  Map<String, String> buildHeaders(
    ProviderConfig provider, {
    bool stream = true,
  }) {
    final headers = <String, String>{
      'content-type': 'application/json',
      'accept': stream ? 'text/event-stream' : 'application/json',
    };
    final key = provider.apiKey.trim();
    if (key.isNotEmpty) headers['authorization'] = 'Bearer $key';

    // OpenRouter 靠这两个头做来源统计与排行；用户自己写了就不覆盖。
    if (_isOpenRouter(provider)) {
      if (!hasHeaderKey(provider.headers, 'HTTP-Referer')) {
        headers['HTTP-Referer'] = 'https://fotext.app';
      }
      if (!hasHeaderKey(provider.headers, 'X-Title')) {
        headers['X-Title'] = 'Fotext';
      }
    }
    // OpenCode Zen / Go 要求每个请求带一个会话标识，缺了会被判 MissingSessionID；
    // 一次生成用一个 id，用户自己写了就不覆盖。
    if (_isOpenCode(provider) &&
        !hasHeaderKey(provider.headers, 'x-opencode-session')) {
      headers['x-opencode-session'] = _newSessionId();
    }
    headers.addAll(provider.headers);
    return headers;
  }

  Map<String, Object?> buildBody(LlmRequest request) {
    final rawMessages = <LlmMessage>[
      if (request.system.trim().isNotEmpty)
        LlmMessage(LlmRole.system, request.system),
      ...request.messages,
    ];
    final processed = postProcessMessages(rawMessages, request.postProcessing);
    final messages = <Map<String, Object?>>[
      for (final message in processed)
        <String, Object?>{
          'role': message.role.name,
          'content': message.content,
        },
    ];

    final body = <String, Object?>{
      'model': request.model,
      'messages': messages,
      'stream': request.stream,
      // 不带这个 OpenAI 不会在流里发 usage；非流式响应默认已含 usage。
      if (request.stream)
        'stream_options': const <String, Object?>{'include_usage': true},
    };
    final temp = request.effectiveTemperature;
    if (temp != null) body['temperature'] = temp;
    if (request.maxTokens != null && request.maxTokens! > 0) {
      body['max_tokens'] = request.maxTokens;
    }

    final s = request.sampling;
    if (s.topP != null) body['top_p'] = s.topP;
    if (s.frequencyPenalty != null) {
      body['frequency_penalty'] = s.frequencyPenalty;
    }
    if (s.presencePenalty != null) {
      body['presence_penalty'] = s.presencePenalty;
    }
    if (s.topK != null) body['top_k'] = s.topK;
    if (s.minP != null) body['min_p'] = s.minP;
    if (s.repetitionPenalty != null) {
      body['repetition_penalty'] = s.repetitionPenalty;
    }
    if (s.stopSequences.isNotEmpty) body['stop'] = s.stopSequences;
    if (s.seed != null) body['seed'] = s.seed;
    final presetEffort = s.reasoningEffort.trim();
    if (request.thinkingLevel.isExplicit) {
      _writeThinking(
        body,
        provider: request.provider,
        model: request.model,
        level: request.thinkingLevel,
        rawEffort: request.thinkingLevel.effort,
      );
    } else if (presetEffort.isNotEmpty) {
      _writeThinking(
        body,
        provider: request.provider,
        model: request.model,
        level: ThinkingLevel.parse(presetEffort),
        rawEffort: presetEffort,
      );
    }

    // extraBody 永远最后合并：高级用户仍可用它覆盖上面的自动换算。
    body.addAll(request.provider.extraBody);
    return body;
  }

  /// 解析一行：`data: {...}` / `data: [DONE]` / 少数中转站直接吐 JSON。
  @override
  LlmChunk? parseLine(String raw) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith(':') || line.startsWith('event:')) {
      return null;
    }
    var payload = line;
    if (payload.startsWith('data:')) payload = payload.substring(5).trim();
    if (payload.isEmpty) return null;
    if (payload == '[DONE]') return const LlmChunk(done: true);

    Object? decoded;
    try {
      decoded = jsonDecode(payload);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;

    final error = decoded['error'];
    if (error != null) {
      final message = error is Map
          ? jsonText(error['message'])
          : jsonText(error);
      return LlmChunk(
        error: message.isEmpty ? '服务端返回了未知错误' : message,
        done: true,
      );
    }

    var delta = '';
    var reasoning = '';
    var finish = '';
    final choices = decoded['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final choiceDelta = first['delta'];
        if (choiceDelta is Map) {
          delta = jsonText(choiceDelta['content']);
          // DeepSeek-R1 用 reasoning_content，Qwen / GLM 有的用 reasoning。
          reasoning = jsonText(
            choiceDelta['reasoning_content'] ?? choiceDelta['reasoning'],
          );
        } else {
          // 个别老端点与非流式响应把正文放在 message 里。
          final message = first['message'];
          if (message is Map) {
            delta = jsonText(message['content']);
            reasoning = jsonText(
              message['reasoning_content'] ?? message['reasoning'],
            );
          }
        }
        finish = jsonText(first['finish_reason']);
      }
    }

    var prompt = 0;
    var completion = 0;
    var cached = 0;
    final usage = decoded['usage'];
    if (usage is Map) {
      prompt = jsonInt(usage['prompt_tokens']);
      completion = jsonInt(usage['completion_tokens']);
      final details = usage['prompt_tokens_details'];
      if (details is Map) cached = jsonInt(details['cached_tokens']);
      // DeepSeek 把缓存命中直接放在 usage.prompt_cache_hit_tokens。
      if (cached == 0) cached = jsonInt(usage['prompt_cache_hit_tokens']);
      // 少数网关用 Anthropic 风格的命名。
      if (prompt == 0) prompt = jsonInt(usage['input_tokens']);
      if (completion == 0) completion = jsonInt(usage['output_tokens']);
    }

    if (delta.isEmpty &&
        reasoning.isEmpty &&
        finish.isEmpty &&
        prompt == 0 &&
        completion == 0 &&
        cached == 0) {
      return null;
    }
    return LlmChunk(
      delta: delta,
      reasoning: reasoning,
      finishReason: finish,
      promptTokens: prompt,
      completionTokens: completion,
      cachedTokens: cached,
    );
  }

  /// 解析非流式 `/chat/completions` JSON 响应。
  LlmChunk parseJsonResponse(Map<String, Object?> decoded) =>
      parseLine(jsonEncode(decoded)) ?? const LlmChunk(done: true);

  /// `GET {baseUrl}/models`；非 2xx 或网络故障时抛出中文 [LlmRequestException]。
  @override
  Future<List<String>> listModels(ProviderConfig provider) async {
    final base = normalizeBaseUrl(provider.baseUrl);
    final headers = buildHeaders(provider)
      ..['accept'] = 'application/json'
      ..remove('content-type');
    final Response<dynamic> response;
    try {
      response = await dio.get<dynamic>(
        base.endsWith('/models') ? base : '$base/models',
        options: Options(
          headers: headers,
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 15),
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (error) {
      final detail = error.message?.trim() ?? '';
      throw LlmRequestException(
        '拉取模型列表失败（${error.type.name}）'
        '${detail.isEmpty ? '，请检查网络或地址' : '：$detail'}',
      );
    }
    final status = response.statusCode ?? 0;
    Object? data = response.data;
    if (data is String && data.trim().isNotEmpty) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        // 保留原文给错误信息。
      }
    }
    if (status < 200 || status >= 300) {
      var msg = '';
      if (data is Map) {
        final err = data['error'];
        msg = err is Map ? jsonText(err['message']) : jsonText(err);
      } else if (data is String) {
        msg = data.trim();
        if (msg.length > 160) msg = '${msg.substring(0, 160)}…';
      }
      throw LlmRequestException(
        '拉取失败（HTTP $status）${msg.isEmpty ? '' : '：$msg'}',
      );
    }
    final raw = data is Map ? (data['data'] ?? data['models']) : data;
    if (raw is! List) return const <String>[];
    final ids = <String>[];
    for (final item in raw) {
      final id = item is Map
          ? (jsonText(item['id']).isEmpty
                ? jsonText(item['name'])
                : jsonText(item['id']))
          : jsonText(item);
      if (id.isNotEmpty && !ids.contains(id)) ids.add(id);
    }
    ids.sort();
    return ids;
  }
}

bool _isOpenRouter(ProviderConfig provider) =>
    provider.presetId == 'openrouter' ||
    provider.baseUrl.toLowerCase().contains('openrouter.ai');

bool _isOpenCode(ProviderConfig provider) =>
    provider.presetId == 'opencode' ||
    provider.baseUrl.toLowerCase().contains('opencode.ai');

/// OpenAI 兼容渠道里实际使用的思考参数方言。
enum _ThinkingStyle {
  /// OpenAI 标准 `reasoning_effort`（也覆盖 DeepSeek 等已跟进的渠道）。
  reasoningEffort,

  /// OpenRouter 统一 `reasoning: {effort | enabled}`。
  openRouter,

  /// 千问 / 硅基流动 Qwen：`enable_thinking` + `thinking_budget`。
  qwen,

  /// 智谱 GLM：`thinking.type`，新模型再带 `reasoning_effort`。
  zhipu,

  /// 月之暗面 Kimi：`reasoning_effort`（low / high / max）与 `thinking.type`。
  moonshot,

  /// 火山方舟：`thinking.type` 开启后再配 `reasoning_effort`。
  volcengine,
}

_ThinkingStyle _thinkingStyleFor(ProviderConfig provider, String model) {
  final preset = provider.presetId.toLowerCase();
  final base = provider.baseUrl.toLowerCase();
  if (preset == 'openrouter' || base.contains('openrouter.ai')) {
    return _ThinkingStyle.openRouter;
  }
  if (preset == 'dashscope' || base.contains('dashscope.aliyuncs.com')) {
    return _ThinkingStyle.qwen;
  }
  if (preset == 'siliconflow' || base.contains('siliconflow')) {
    // 硅基流动上只有 Qwen 系认 enable_thinking，其余模型走标准 reasoning_effort。
    return model.toLowerCase().contains('qwen')
        ? _ThinkingStyle.qwen
        : _ThinkingStyle.reasoningEffort;
  }
  if (preset == 'zhipu' ||
      base.contains('bigmodel.cn') ||
      base.contains('api.z.ai')) {
    return _ThinkingStyle.zhipu;
  }
  if (preset == 'moonshot' ||
      base.contains('moonshot.cn') ||
      base.contains('api.kimi.com')) {
    return _ThinkingStyle.moonshot;
  }
  if (preset == 'volcengine' || base.contains('volces.com')) {
    return _ThinkingStyle.volcengine;
  }
  return _ThinkingStyle.reasoningEffort;
}

void _writeThinking(
  Map<String, Object?> body, {
  required ProviderConfig provider,
  required String model,
  required ThinkingLevel level,
  required String rawEffort,
}) {
  switch (_thinkingStyleFor(provider, model)) {
    case _ThinkingStyle.reasoningEffort:
      body['reasoning_effort'] = rawEffort;
      break;
    case _ThinkingStyle.openRouter:
      body['reasoning'] = level == ThinkingLevel.off
          ? const <String, Object?>{'enabled': false}
          : <String, Object?>{'effort': rawEffort};
      break;
    case _ThinkingStyle.qwen:
      if (level == ThinkingLevel.off) {
        body['enable_thinking'] = false;
      } else {
        body['enable_thinking'] = true;
        body['thinking_budget'] = _qwenBudget(level, rawEffort);
      }
      break;
    case _ThinkingStyle.zhipu:
      _writeZhipuThinking(
        body,
        model: model,
        level: level,
        rawEffort: rawEffort,
      );
      break;
    case _ThinkingStyle.moonshot:
      _writeMoonshotThinking(
        body,
        model: model,
        level: level,
        rawEffort: rawEffort,
      );
      break;
    case _ThinkingStyle.volcengine:
      if (level == ThinkingLevel.off) {
        body['thinking'] = const <String, Object?>{'type': 'disabled'};
      } else {
        body['thinking'] = const <String, Object?>{'type': 'enabled'};
        body['reasoning_effort'] = rawEffort;
      }
      break;
  }
}

int _qwenBudget(ThinkingLevel level, String rawEffort) {
  final budget = level.budgetTokens;
  if (budget != null) return budget;
  // 预设里可能是自定义档位；宽松兜底到中等预算。
  return switch (rawEffort.toLowerCase()) {
    'low' || 'minimal' => 1024,
    'high' || 'xhigh' || 'max' => 8192,
    _ => 4096,
  };
}

/// 智谱 GLM 的版本号：5.2 起支持 reasoning_effort，5.3 / 5.4 起强制思考。
({int major, int minor}) _glmVersion(String model) {
  final match = RegExp(
    r'glm-(\d+)(?:\.(\d+))?',
  ).firstMatch(model.toLowerCase());
  if (match == null) return (major: 0, minor: 0);
  return (
    major: int.tryParse(match.group(1) ?? '') ?? 0,
    minor: int.tryParse(match.group(2) ?? '') ?? 0,
  );
}

void _writeZhipuThinking(
  Map<String, Object?> body, {
  required String model,
  required ThinkingLevel level,
  required String rawEffort,
}) {
  final version = _glmVersion(model);
  final supportsEffort =
      version.major > 5 || (version.major == 5 && version.minor >= 2);
  final forcedThinking =
      version.major > 5 || (version.major == 5 && version.minor >= 3);

  if (level == ThinkingLevel.off) {
    if (forcedThinking) {
      // 这些模型不允许 disabled；退到最低的 low 档，而不是发一个必然报错的参数。
      body['thinking'] = const <String, Object?>{'type': 'enabled'};
      if (supportsEffort) body['reasoning_effort'] = 'low';
    } else {
      body['thinking'] = const <String, Object?>{'type': 'disabled'};
    }
    return;
  }
  body['thinking'] = const <String, Object?>{'type': 'enabled'};
  if (!supportsEffort) return;
  body['reasoning_effort'] = forcedThinking
      ? switch (level) {
          ThinkingLevel.low => 'low',
          ThinkingLevel.auto || ThinkingLevel.off => rawEffort,
          ThinkingLevel.medium || ThinkingLevel.high => 'high',
        }
      : level.effort;
}

void _writeMoonshotThinking(
  Map<String, Object?> body, {
  required String model,
  required ThinkingLevel level,
  required String rawEffort,
}) {
  final name = model.toLowerCase();
  final k3 = name.contains('k3');
  final canDisable = RegExp(r'k2[.\-]6|k2\.?5').hasMatch(name);

  if (level == ThinkingLevel.off) {
    if (k3) {
      // K3 始终推理，不能关；发送最低档。
      body['thinking'] = const <String, Object?>{'type': 'enabled'};
      body['reasoning_effort'] = 'low';
    } else if (canDisable) {
      body['thinking'] = const <String, Object?>{'type': 'disabled'};
    }
    return;
  }
  // Kimi 的档位是 low / high / max，没有 medium；中档映射到 high。
  body['reasoning_effort'] = switch (level) {
    ThinkingLevel.low => 'low',
    ThinkingLevel.medium || ThinkingLevel.high => 'high',
    ThinkingLevel.auto || ThinkingLevel.off => rawEffort,
  };
}

/// 一个够用的会话 id：时间戳 + 随机串，同一进程内每次都不同。
String _newSessionId() =>
    'fotext-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
    '-${Random().nextInt(1 << 32).toRadixString(36)}';
