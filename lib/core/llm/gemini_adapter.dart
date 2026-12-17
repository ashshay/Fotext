import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'llm_client.dart';
import 'prompt_post_processor.dart';
import 'provider_models.dart';

/// Google Gemini 协议（`:streamGenerateContent?alt=sse`）。
///
/// 注意两处和另外两家不一样：system 走 `systemInstruction`，正文角色只有
/// `user` / `model` 两种；思维链是在每个 `parts[]` 上带 `thought: true` 混在正文里回来的。
class GeminiAdapter extends SseAdapterBase {
  GeminiAdapter({super.dio});

  /// thinking 模式没给预算时的默认值。
  static const int defaultThinkingBudget = 4000;

  @override
  LlmProtocol get protocol => LlmProtocol.gemini;

  @override
  Stream<LlmChunk> stream(LlmRequest request, {LlmCancelToken? cancelToken}) {
    if (!request.stream) {
      return postJson(
        url: buildUrl(request),
        body: buildBody(request),
        headers: buildHeaders(request.provider, stream: false),
        parseResponse: parseJsonResponse,
        cancelToken: cancelToken,
      );
    }
    return postSse(
      url: buildUrl(request),
      body: buildBody(request),
      headers: buildHeaders(request.provider),
      cancelToken: cancelToken,
    );
  }

  /// `{baseUrl}/v1beta/models/{model}:streamGenerateContent?alt=sse&key=…`
  ///
  /// 模型名可能自带 `models/` 前缀（从 `/models` 拉下来的就是这种），这里去重。
  String buildUrl(LlmRequest request) {
    var base = normalizeBaseUrl(request.provider.baseUrl);
    if (base.endsWith('/v1beta')) {
      base = base.substring(0, base.length - 7);
    } else if (base.endsWith('/v1')) {
      base = base.substring(0, base.length - 3);
    }

    var model = request.model.trim();
    while (model.startsWith('models/')) {
      model = model.substring(7);
    }
    if (model.isEmpty) model = 'gemini-2.5-pro';

    final query = <String, String>{if (request.stream) 'alt': 'sse'};
    final key = request.provider.apiKey.trim();
    if (key.isNotEmpty) query['key'] = key;

    final action = request.stream ? 'streamGenerateContent' : 'generateContent';
    final baseUri = Uri.parse('$base/v1beta/models/$model:$action');
    return (query.isEmpty ? baseUri : baseUri.replace(queryParameters: query))
        .toString();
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
    if (key.isNotEmpty && !hasHeaderKey(provider.headers, 'x-goog-api-key')) {
      headers['x-goog-api-key'] = key;
    }
    headers.addAll(provider.headers);
    return headers;
  }

  /// `GET /v1beta/models` 专用请求头：必须是 JSON 而非 `text/event-stream`，
  /// 否则 Google 官方与部分反向代理会返回 HTTP 406 Not Acceptable。
  Map<String, String> buildListModelsHeaders(ProviderConfig provider) {
    final headers = <String, String>{'accept': 'application/json'};
    final key = provider.apiKey.trim();
    if (key.isNotEmpty && !hasHeaderKey(provider.headers, 'x-goog-api-key')) {
      headers['x-goog-api-key'] = key;
    }
    for (final entry in provider.headers.entries) {
      if (entry.key.toLowerCase() == 'accept') continue;
      headers[entry.key] = entry.value;
    }
    return headers;
  }

  /// 构造模型列表端点（去掉末尾重复的 `/v1beta`、`/v1`、`/models`）。
  Uri buildListModelsUri(ProviderConfig provider, {String? pageToken}) {
    var base = normalizeBaseUrl(provider.baseUrl);
    if (base.endsWith('/v1beta/models')) {
      base = base.substring(0, base.length - 14);
    } else if (base.endsWith('/v1/models')) {
      base = base.substring(0, base.length - 10);
    } else if (base.endsWith('/models')) {
      base = base.substring(0, base.length - 7);
    } else if (base.endsWith('/v1beta')) {
      base = base.substring(0, base.length - 7);
    } else if (base.endsWith('/v1')) {
      base = base.substring(0, base.length - 3);
    }
    final key = provider.apiKey.trim();
    return Uri.parse('$base/v1beta/models').replace(
      queryParameters: <String, String>{
        'pageSize': '1000',
        if (key.isNotEmpty) 'key': key,
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      },
    );
  }

  Map<String, Object?> buildBody(LlmRequest request) {
    final contents = <Map<String, Object?>>[];
    final systemParts = <String>[];
    if (request.system.trim().isNotEmpty) systemParts.add(request.system);

    final processed = postProcessMessages(
      request.messages,
      request.postProcessing,
    );
    for (final message in processed) {
      if (message.role == LlmRole.system) {
        systemParts.add(message.content);
        continue;
      }
      contents.add(<String, Object?>{
        'role': message.role == LlmRole.assistant ? 'model' : 'user',
        'parts': <Map<String, Object?>>[
          <String, Object?>{'text': message.content},
        ],
      });
    }

    final generation = <String, Object?>{};
    final temp = request.effectiveTemperature;
    if (temp != null) {
      generation['temperature'] = temp;
    }
    if (request.maxTokens != null && request.maxTokens! > 0) {
      generation['maxOutputTokens'] = request.maxTokens;
    }
    final s = request.sampling;
    if (s.topP != null) generation['topP'] = s.topP;
    if (s.topK != null) generation['topK'] = s.topK;
    if (s.frequencyPenalty != null) {
      generation['frequencyPenalty'] = s.frequencyPenalty;
    }
    if (s.presencePenalty != null) {
      generation['presencePenalty'] = s.presencePenalty;
    }
    if (s.stopSequences.isNotEmpty) {
      generation['stopSequences'] = s.stopSequences;
    }
    if (s.seed != null) generation['seed'] = s.seed;

    final explicitLevel = request.effectiveThinkingLevel;
    final useThinking = explicitLevel.isExplicit
        ? explicitLevel.enabled
        : request.thinking;
    final budget =
        explicitLevel.budgetTokens ??
        request.thinkingBudget ??
        defaultThinkingBudget;
    final modelName = request.model.trim().toLowerCase();
    if (modelName.contains('gemini-3')) {
      // Gemini 3 用 thinkingLevel（low / high，Flash 另有 minimal / medium），
      // 不再接受 thinkingBudget。不支持关闭的档位按该家族最低档处理。
      final flash = modelName.contains('flash');
      if (useThinking) {
        final level = explicitLevel.isExplicit
            ? switch (explicitLevel) {
                ThinkingLevel.low => 'low',
                ThinkingLevel.medium => flash ? 'medium' : 'high',
                ThinkingLevel.high => 'high',
                ThinkingLevel.auto || ThinkingLevel.off => 'high',
              }
            : (budget <= 2048
                  ? 'low'
                  : (budget <= 8192 ? (flash ? 'medium' : 'high') : 'high'));
        generation['thinkingConfig'] = <String, Object?>{
          'includeThoughts': true,
          'thinkingLevel': level,
        };
      } else if (explicitLevel == ThinkingLevel.off) {
        generation['thinkingConfig'] = <String, Object?>{
          'includeThoughts': false,
          'thinkingLevel': flash ? 'minimal' : 'low',
        };
      }
    } else if (useThinking) {
      generation['thinkingConfig'] = <String, Object?>{
        'includeThoughts': true,
        'thinkingBudget': budget,
      };
    } else if (explicitLevel == ThinkingLevel.off) {
      // Gemini 2.5 Pro 不能把预算设为 0，最小档 128；Flash 系可以直接关到 0。
      final pro = modelName.contains('pro');
      generation['thinkingConfig'] = <String, Object?>{
        'includeThoughts': false,
        'thinkingBudget': pro ? 128 : 0,
      };
    }

    final body = <String, Object?>{};
    body.addAll(request.provider.extraBody);
    body['contents'] = contents;
    if (systemParts.isNotEmpty) {
      body['systemInstruction'] = <String, Object?>{
        'parts': <Map<String, Object?>>[
          <String, Object?>{'text': systemParts.join('\n\n')},
        ],
      };
    }
    if (generation.isNotEmpty) body['generationConfig'] = generation;
    if (s.geminiSafetyOff && !body.containsKey('safetySettings')) {
      body['safetySettings'] = const <Map<String, Object?>>[
        {'category': 'HARM_CATEGORY_HARASSMENT', 'threshold': 'OFF'},
        {'category': 'HARM_CATEGORY_HATE_SPEECH', 'threshold': 'OFF'},
        {'category': 'HARM_CATEGORY_SEXUALLY_EXPLICIT', 'threshold': 'OFF'},
        {'category': 'HARM_CATEGORY_DANGEROUS_CONTENT', 'threshold': 'OFF'},
        {'category': 'HARM_CATEGORY_CIVIC_INTEGRITY', 'threshold': 'OFF'},
      ];
    }
    return body;
  }

  /// 一行：`candidates[0].content.parts[]` 里 `thought == true` 的进 reasoning。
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

    final error = decoded['error'];
    if (error is Map) {
      final message = jsonText(error['message']);
      return LlmChunk(
        error: message.isEmpty ? 'Gemini 返回了未知错误' : message,
        done: true,
      );
    }
    final feedback = decoded['promptFeedback'];
    if (feedback is Map) {
      final blocked = jsonText(feedback['blockReason']);
      if (blocked.isNotEmpty) {
        return LlmChunk(error: 'Gemini 拒绝生成：$blocked', done: true);
      }
    }

    var delta = '';
    var reasoning = '';
    var finish = '';
    final candidates = decoded['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final first = candidates.first;
      if (first is Map) {
        finish = jsonText(first['finishReason']);
        final content = first['content'];
        if (content is Map) {
          final parts = content['parts'];
          if (parts is List) {
            for (final part in parts) {
              if (part is! Map) continue;
              final text = jsonText(part['text']);
              if (text.isEmpty) continue;
              if (part['thought'] == true) {
                reasoning += text;
              } else {
                delta += text;
              }
            }
          }
        }
      }
    }

    var prompt = 0;
    var completion = 0;
    var cached = 0;
    final usage = decoded['usageMetadata'];
    if (usage is Map) {
      prompt = jsonInt(usage['promptTokenCount']);
      completion = jsonInt(usage['candidatesTokenCount']);
      cached = jsonInt(usage['cachedContentTokenCount']);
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

  /// 解析非流式 `:generateContent` JSON 响应。
  LlmChunk parseJsonResponse(Map<String, Object?> decoded) =>
      parseLine(jsonEncode(decoded)) ?? const LlmChunk(done: true);

  /// `GET {baseUrl}/v1beta/models?pageSize=1000&key=…`，返回去掉 `models/` 前缀的模型 id。
  ///
  /// 兼容：
  /// * 标准 Google 分页响应（`models[]` + `nextPageToken`）
  /// * 第三方中转站返回 OpenAI 风格的 `data[]` 或 `text/plain` JSON
  /// * 明确抛出 HTTP / 网络错误，方便 UI 直接展示真实原因
  @override
  Future<List<String>> listModels(ProviderConfig provider) async {
    final ids = <String>[];
    String? pageToken;
    final headers = buildListModelsHeaders(provider);

    for (var page = 0; page < 5; page++) {
      final uri = buildListModelsUri(provider, pageToken: pageToken);
      final Response<dynamic> response;
      try {
        response = await dio.get<dynamic>(
          uri.toString(),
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
          '拉取 Gemini 模型列表失败（${error.type.name}）'
          '${detail.isEmpty ? '，请检查网络或代理设置' : '：$detail'}',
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

      final raw = data is Map ? (data['models'] ?? data['data']) : data;
      if (raw is! List) break;
      for (final item in raw) {
        if (item is String) {
          final clean = _stripModelsPrefix(item);
          if (clean.isNotEmpty && !ids.contains(clean)) ids.add(clean);
          continue;
        }
        if (item is! Map) continue;
        final methods = item['supportedGenerationMethods'];
        if (methods is List &&
            methods.isNotEmpty &&
            !methods.map((m) => '$m').contains('generateContent')) {
          continue;
        }
        var id = _stripModelsPrefix(jsonText(item['name']));
        if (id.isEmpty) id = _stripModelsPrefix(jsonText(item['id']));
        if (id.isEmpty) id = _stripModelsPrefix(jsonText(item['baseModelId']));
        if (id.isNotEmpty && !ids.contains(id)) ids.add(id);
      }

      final next = data is Map ? jsonText(data['nextPageToken']).trim() : '';
      if (next.isEmpty) break;
      pageToken = next;
    }

    ids.sort();
    return ids;
  }

  String _stripModelsPrefix(String raw) {
    var id = raw.trim();
    while (id.startsWith('models/')) {
      id = id.substring(7);
    }
    return id;
  }
}
