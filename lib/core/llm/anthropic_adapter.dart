import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'llm_client.dart';
import 'prompt_post_processor.dart';
import 'provider_models.dart';

/// Anthropic Messages 协议（`/v1/messages`）。
///
/// 长篇写作里最容易烧钱的是「固定设定集 + 角色卡」这类每轮都要重发的上下文，
/// 所以 `LlmMessage.cacheable == true` 的 system 块会挂上 `cache_control`，
/// 命中服务端提示缓存后这部分按 1/10 计价（官方说法是省约 80%～90%）。
class AnthropicAdapter extends SseAdapterBase {
  AnthropicAdapter({super.dio});

  /// 请求头里的协议版本，Anthropic 要求显式声明。
  static const String apiVersion = '2023-06-01';

  /// thinking 模式没给预算时的默认值。
  static const int defaultThinkingBudget = 4000;

  @override
  LlmProtocol get protocol => LlmProtocol.anthropic;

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

  /// `{baseUrl}/v1/messages`；baseUrl 自带 `/v1` 时去重。
  String buildUrl(ProviderConfig provider) {
    var base = normalizeBaseUrl(provider.baseUrl);
    if (base.endsWith('/v1')) base = base.substring(0, base.length - 3);
    if (base.endsWith('/messages')) return base;
    return '$base/v1/messages';
  }

  Map<String, String> buildHeaders(
    ProviderConfig provider, {
    bool stream = true,
  }) {
    final headers = <String, String>{
      'content-type': 'application/json',
      'accept': stream ? 'text/event-stream' : 'application/json',
      'anthropic-version': apiVersion,
    };
    final key = provider.apiKey.trim();
    if (key.isNotEmpty) headers['x-api-key'] = key;
    headers.addAll(provider.headers);
    return headers;
  }

  Map<String, Object?> buildBody(LlmRequest request) {
    final systemBlocks = <Map<String, Object?>>[];
    void addSystemBlock(String text, {required bool cacheable}) {
      if (text.trim().isEmpty) return;
      final block = <String, Object?>{'type': 'text', 'text': text};
      if (cacheable) {
        // 缓存断点：这一块之前的内容会被服务端缓存下来复用。
        block['cache_control'] = const <String, Object?>{'type': 'ephemeral'};
      }
      systemBlocks.add(block);
    }

    addSystemBlock(request.system, cacheable: false);

    final processed = postProcessMessages(
      request.messages,
      request.postProcessing,
    );
    final messages = <Map<String, Object?>>[];
    for (final message in processed) {
      if (message.role == LlmRole.system) {
        // system 走顶层数组，cacheable 的才挂断点。
        addSystemBlock(message.content, cacheable: message.cacheable);
        continue;
      }
      final part = <String, Object?>{'type': 'text', 'text': message.content};
      if (message.cacheable) {
        part['cache_control'] = const <String, Object?>{'type': 'ephemeral'};
      }
      messages.add(<String, Object?>{
        'role': message.role == LlmRole.assistant ? 'assistant' : 'user',
        'content': <Map<String, Object?>>[part],
      });
    }

    final explicitLevel = request.effectiveThinkingLevel;
    var useThinking = explicitLevel.isExplicit
        ? explicitLevel.enabled
        : request.thinking;
    var budget =
        explicitLevel.budgetTokens ??
        request.thinkingBudget ??
        defaultThinkingBudget;
    if (useThinking && budget < 1024) budget = 1024;
    final configuredMax = request.maxTokens;
    if (useThinking && configuredMax != null && configuredMax > 0) {
      // Anthropic 要求 max_tokens 必须大于 budget_tokens，且预算至少 1024。
      // 用户若把回复上限压得很小，宁可退回普通模式，也别让请求直接 400。
      final maxBudget = configuredMax - 1;
      if (maxBudget < 1024) {
        useThinking = false;
      } else if (budget > maxBudget) {
        budget = maxBudget;
      }
    }

    final body = <String, Object?>{};
    body.addAll(request.provider.extraBody);

    body['model'] = request.model;
    // Anthropic 协议要求必传 max_tokens；不限时给足 8192（thinking 给足 budget + 4096），
    // 防止思考 token 吃光配额导致正文被截断。
    body['max_tokens'] = (configuredMax != null && configuredMax > 0)
        ? configuredMax
        : (useThinking ? budget + 4096 : 8192);
    body['messages'] = messages;
    body['stream'] = request.stream;
    if (systemBlocks.isNotEmpty) body['system'] = systemBlocks;

    final s = request.sampling;
    if (s.stopSequences.isNotEmpty) body['stop_sequences'] = s.stopSequences;

    final temp = request.effectiveTemperature;
    if (useThinking) {
      final thinking = <String, Object?>{
        'type': 'enabled',
        'budget_tokens': budget,
      };
      if (explicitLevel.isExplicit) {
        // 用户选了具体档位：以档位为准，覆盖 extraBody 里的旧 thinking。
        body['thinking'] = thinking;
      } else {
        // 未选档位时保留旧行为：extraBody 已写 thinking 就尊重它。
        body.putIfAbsent('thinking', () => thinking);
      }
      // Anthropic 规定 thinking 模式下不能指定采样温度，连默认值都不能带。
      body.remove('temperature');
    } else {
      if (explicitLevel == ThinkingLevel.off) {
        // 显式关闭：连 extraBody 里预置的 thinking 一并撤掉。
        body.remove('thinking');
      }
      if (temp != null) body['temperature'] = temp;
      // Anthropic 部分新模型不允许 temperature 与 top_p 同时给，仅在用户显式配了 topP 且未指定 temp 或明确都设时传递。
      if (s.topP != null && temp == null) body['top_p'] = s.topP;
      if (s.topK != null) body['top_k'] = s.topK;
    }
    return body;
  }

  /// 事件流：`content_block_delta` / `message_start` / `message_delta` / `message_stop`。
  @override
  LlmChunk? parseLine(String raw) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith(':') || line.startsWith('event:')) {
      return null;
    }
    var payload = line;
    if (payload.startsWith('data:')) payload = payload.substring(5).trim();
    if (payload.isEmpty || payload == '[DONE]') return null;

    Object? decoded;
    try {
      decoded = jsonDecode(payload);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;

    final type = jsonText(decoded['type']);
    switch (type) {
      case 'content_block_delta':
        final delta = decoded['delta'];
        if (delta is! Map) return null;
        final kind = jsonText(delta['type']);
        if (kind == 'thinking_delta') {
          final thinking = jsonText(delta['thinking']);
          return thinking.isEmpty ? null : LlmChunk(reasoning: thinking);
        }
        final text = jsonText(delta['text']);
        if (text.isNotEmpty) return LlmChunk(delta: text);
        // 某些中转站把思维链直接塞在 text_delta 里，带 thinking 字段。
        final thinking = jsonText(delta['thinking']);
        return thinking.isEmpty ? null : LlmChunk(reasoning: thinking);

      case 'message_start':
        final message = decoded['message'];
        final usage = message is Map ? message['usage'] : decoded['usage'];
        if (usage is! Map) return null;
        final input = jsonInt(usage['input_tokens']);
        final read = jsonInt(usage['cache_read_input_tokens']);
        final created = jsonInt(usage['cache_creation_input_tokens']);
        final total = input + read + created;
        if (total == 0 && read == 0) return null;
        // Anthropic 的 input_tokens 不含缓存部分，这里回报「提示总 token」，
        // 缓存命中的量单独放在 cachedTokens 里给费用面板用。
        return LlmChunk(promptTokens: total, cachedTokens: read);

      case 'message_delta':
        var completion = 0;
        var stop = '';
        final usage = decoded['usage'];
        if (usage is Map) completion = jsonInt(usage['output_tokens']);
        final delta = decoded['delta'];
        if (delta is Map) stop = jsonText(delta['stop_reason']);
        if (completion == 0 && stop.isEmpty) return null;
        return LlmChunk(completionTokens: completion, finishReason: stop);

      case 'message_stop':
        return const LlmChunk(done: true);

      case 'error':
        final error = decoded['error'];
        final message = error is Map
            ? jsonText(error['message'])
            : jsonText(error);
        return LlmChunk(
          error: message.isEmpty ? 'Anthropic 返回了未知错误' : message,
          done: true,
        );

      default:
        // ping / content_block_start / content_block_stop 等都不带正文。
        return null;
    }
  }

  /// 解析非流式 Anthropic `/v1/messages` JSON 响应。
  LlmChunk parseJsonResponse(Map<String, Object?> decoded) {
    if (jsonText(decoded['type']) == 'error' || decoded['error'] != null) {
      final error = decoded['error'];
      final message = error is Map
          ? jsonText(error['message'])
          : jsonText(error);
      return LlmChunk(
        error: message.isEmpty ? 'Anthropic 返回了未知错误' : message,
        done: true,
      );
    }
    final textBuf = StringBuffer();
    final reasonBuf = StringBuffer();
    final content = decoded['content'];
    if (content is List) {
      for (final block in content) {
        if (block is! Map) continue;
        final kind = jsonText(block['type']);
        if (kind == 'thinking') {
          reasonBuf.write(jsonText(block['thinking']));
        } else if (kind == 'text') {
          textBuf.write(jsonText(block['text']));
        }
      }
    }
    var prompt = 0;
    var completion = 0;
    var cached = 0;
    final usage = decoded['usage'];
    if (usage is Map) {
      final input = jsonInt(usage['input_tokens']);
      cached = jsonInt(usage['cache_read_input_tokens']);
      final created = jsonInt(usage['cache_creation_input_tokens']);
      prompt = input + cached + created;
      completion = jsonInt(usage['output_tokens']);
    }
    return LlmChunk(
      delta: textBuf.toString(),
      reasoning: reasonBuf.toString(),
      finishReason: jsonText(decoded['stop_reason']),
      promptTokens: prompt,
      completionTokens: completion,
      cachedTokens: cached,
      done: true,
    );
  }

  /// `GET {baseUrl}/v1/models`；非 2xx 或网络故障时抛出中文 [LlmRequestException]。
  @override
  Future<List<String>> listModels(ProviderConfig provider) async {
    var base = normalizeBaseUrl(provider.baseUrl);
    if (base.endsWith('/v1')) base = base.substring(0, base.length - 3);
    final headers = buildHeaders(provider)
      ..['accept'] = 'application/json'
      ..remove('content-type');
    final Response<dynamic> response;
    try {
      response = await dio.get<dynamic>(
        '$base/v1/models',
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
    final raw = data is Map ? data['data'] : data;
    if (raw is! List) return const <String>[];
    final ids = <String>[];
    for (final item in raw) {
      final id = item is Map ? jsonText(item['id']) : jsonText(item);
      if (id.isNotEmpty && !ids.contains(id)) ids.add(id);
    }
    ids.sort();
    return ids;
  }
}
