import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/anthropic_adapter.dart';
import 'package:fotext/core/llm/gemini_adapter.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/openai_adapter.dart';
import 'package:fotext/core/llm/provider_catalog.dart';
import 'package:fotext/core/llm/provider_models.dart';

/// 一段标准 OpenAI SSE：三条正文增量 + 一条 usage + [DONE]。
/// 中文是 3 字节，按 7 字节切块必然把一个汉字劈成两半，正好压测半行拼接。
const String _openAiSse =
    'data: {"choices":[{"delta":{"content":"雨"}}]}\n'
    '\n'
    'data: {"choices":[{"delta":{"content":"后的"}}]}\n'
    '\n'
    'data: {"choices":[{"delta":{"content":"城市很安静"},"finish_reason":"stop"}]}\n'
    '\n'
    'data: {"choices":[],"usage":{"prompt_tokens":40,"completion_tokens":9,'
    '"prompt_tokens_details":{"cached_tokens":32}}}\n'
    '\n'
    'data: [DONE]\n'
    '\n';

ProviderConfig _provider({
  String id = 'p1',
  String name = 'p1',
  LlmProtocol protocol = LlmProtocol.openai,
  String baseUrl = 'https://api.example.com/v1',
  String apiKey = 'test-key',
  Map<String, String> headers = const <String, String>{},
  Map<String, Object?> extraBody = const <String, Object?>{},
  String presetId = '',
  ProviderGroup group = ProviderGroup.custom,
}) => ProviderConfig(
  id: id,
  name: name,
  protocol: protocol,
  baseUrl: baseUrl,
  apiKey: apiKey,
  headers: headers,
  extraBody: extraBody,
  presetId: presetId,
  group: group,
);

LlmRequest _request({
  ProviderConfig? provider,
  String model = 'gpt-test',
  String system = '',
  List<LlmMessage> messages = const <LlmMessage>[
    LlmMessage(LlmRole.user, '继续写'),
  ],
  double? temperature,
  int? maxTokens,
  bool thinking = false,
  int? thinkingBudget,
}) => LlmRequest(
  provider: provider ?? _provider(),
  model: model,
  messages: messages,
  system: system,
  temperature: temperature,
  maxTokens: maxTokens,
  thinking: thinking,
  thinkingBudget: thinkingBudget,
);

/// 把字节流按 [step] 个字节一块喂进解码器，收集所有完整行。
List<String> _linesByStep(List<int> bytes, int step) {
  final decoder = SseLineDecoder();
  final lines = <String>[];
  for (var i = 0; i < bytes.length; i += step) {
    final end = i + step > bytes.length ? bytes.length : i + step;
    lines.addAll(decoder.add(bytes.sublist(i, end)));
  }
  lines.addAll(decoder.close());
  return lines;
}

/// 假的 HttpClientAdapter：不发网络，直接回放一段固定响应体。
class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter({
    required this.statusCode,
    required this.body,
    this.chunkSize,
  });

  final int statusCode;
  final String body;

  /// 非空时把响应体按这个字节数切块，模拟真实网络分包。
  final int? chunkSize;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = utf8.encode(body);
    final chunks = <Uint8List>[];
    final step = chunkSize;
    if (step == null || step <= 0) {
      chunks.add(Uint8List.fromList(bytes));
    } else {
      for (var i = 0; i < bytes.length; i += step) {
        final end = i + step > bytes.length ? bytes.length : i + step;
        chunks.add(Uint8List.fromList(bytes.sublist(i, end)));
      }
    }
    return ResponseBody(
      Stream<Uint8List>.fromIterable(chunks),
      statusCode,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['text/event-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  // ─────────────────────────────────────────────────────────────
  group('SSE 半行拼接', () {
    test('7 字节切块与整体喂入得到完全一致的行序列与正文', () {
      final adapter = OpenAiAdapter();
      final bytes = utf8.encode(_openAiSse);

      final wholeLines = const LineSplitter().convert(_openAiSse);
      final slicedLines = _linesByStep(bytes, 7);

      // 行序列逐个相等：说明半行被正确缓存拼接，没有丢字也没有多出空行。
      expect(slicedLines, wholeLines);

      final whole = adapter.parseSseLinesForTest(wholeLines);
      final sliced = adapter.parseSseLinesForTest(slicedLines);

      expect(sliced.delta, whole.delta);
      expect(sliced.delta, '雨后的城市很安静');
      expect(sliced.done, isTrue);
      expect(sliced.promptTokens, whole.promptTokens);
      expect(sliced.cachedTokens, whole.cachedTokens);
    });

    test('1 字节一块（逐字节）也不破坏多字节汉字', () {
      final adapter = OpenAiAdapter();
      final sliced = adapter.parseSseLinesForTest(
        _linesByStep(utf8.encode(_openAiSse), 1),
      );
      expect(sliced.delta, '雨后的城市很安静');
      expect(sliced.done, isTrue);
    });

    test('流结束时没有换行收尾的尾行也会被交出去', () {
      final decoder = SseLineDecoder();
      expect(decoder.add(utf8.encode('data: {"a":1}')), isEmpty);
      expect(decoder.close(), <String>['data: {"a":1}']);
      expect(decoder.close(), isEmpty);
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('OpenAI 行解析', () {
    test('普通 delta + reasoning_content + usage(cached_tokens) + [DONE]', () {
      final adapter = OpenAiAdapter();
      final merged = adapter.parseSseLinesForTest(const <String>[
        'data: {"choices":[{"delta":{"content":"第一句"}}]}',
        'data: {"choices":[{"delta":{"reasoning_content":"先想想"}}]}',
        'data: {"choices":[{"delta":{"content":"第二句"},"finish_reason":"stop"}]}',
        'data: {"choices":[],"usage":{"prompt_tokens":100,"completion_tokens":20,'
            '"prompt_tokens_details":{"cached_tokens":64}}}',
        'data: [DONE]',
      ]);

      expect(merged.delta, '第一句第二句');
      expect(merged.reasoning, '先想想');
      expect(merged.promptTokens, 100);
      expect(merged.completionTokens, 20);
      expect(merged.cachedTokens, 64);
      expect(merged.finishReason, 'stop');
      expect(merged.done, isTrue);
    });

    test('reasoning 字段与 DeepSeek 的 prompt_cache_hit_tokens 也认', () {
      final adapter = OpenAiAdapter();
      final chunk = adapter.parseLine(
        'data: {"choices":[{"delta":{"reasoning":"想一想","content":""}}],'
        '"usage":{"prompt_tokens":5,"completion_tokens":1,"prompt_cache_hit_tokens":4}}',
      );
      expect(chunk, isNotNull);
      expect(chunk!.reasoning, '想一想');
      expect(chunk.delta, '');
      expect(chunk.promptTokens, 5);
      expect(chunk.completionTokens, 1);
      expect(chunk.cachedTokens, 4);
    });

    test('心跳 / 空行 / 坏 JSON 都返回 null，不抛异常', () {
      final adapter = OpenAiAdapter();
      expect(adapter.parseLine(''), isNull);
      expect(adapter.parseLine(': keep-alive'), isNull);
      expect(adapter.parseLine('event: message'), isNull);
      expect(adapter.parseLine('data: not-json'), isNull);
      expect(adapter.parseLine('data: {"choices":[{"delta":{}}]}'), isNull);
    });

    test('服务端在流里报错时变成 error chunk', () {
      final adapter = OpenAiAdapter();
      final chunk = adapter.parseLine(
        'data: {"error":{"message":"model overloaded"}}',
      );
      expect(chunk!.error, 'model overloaded');
      expect(chunk.done, isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('Anthropic 行解析', () {
    test('text_delta / thinking_delta / message_start 缓存用量 / message_stop', () {
      final adapter = AnthropicAdapter();
      final merged = adapter.parseSseLinesForTest(const <String>[
        'event: message_start',
        'data: {"type":"message_start","message":{"id":"msg_1","usage":'
            '{"input_tokens":25,"cache_read_input_tokens":1000,'
            '"cache_creation_input_tokens":40}}}',
        'data: {"type":"content_block_start","index":0}',
        'data: {"type":"content_block_delta","index":0,'
            '"delta":{"type":"thinking_delta","thinking":"我在想"}}',
        'data: {"type":"content_block_delta","index":1,'
            '"delta":{"type":"text_delta","text":"正文来了"}}',
        'data: {"type":"content_block_delta","index":1,'
            '"delta":{"type":"text_delta","text":"，继续。"}}',
        'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},'
            '"usage":{"output_tokens":42}}',
        'data: {"type":"message_stop"}',
      ]);

      expect(merged.reasoning, '我在想');
      expect(merged.delta, '正文来了，继续。');
      // input_tokens 不含缓存部分，回报总提示量，缓存命中单独记。
      expect(merged.promptTokens, 25 + 1000 + 40);
      expect(merged.cachedTokens, 1000);
      expect(merged.completionTokens, 42);
      expect(merged.finishReason, 'end_turn');
      expect(merged.done, isTrue);
    });

    test('error 事件变成带 done 的 error chunk', () {
      final adapter = AnthropicAdapter();
      final chunk = adapter.parseLine(
        'data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}',
      );
      expect(chunk!.error, 'Overloaded');
      expect(chunk.done, isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('Gemini 行解析', () {
    test('parts[].text 与 parts[].thought，含 usageMetadata', () {
      final adapter = GeminiAdapter();
      final merged = adapter.parseSseLinesForTest(const <String>[
        'data: {"candidates":[{"content":{"role":"model","parts":['
            '{"text":"思考中…","thought":true}]}}]}',
        'data: {"candidates":[{"content":{"role":"model","parts":['
            '{"text":"雨停了"}]},"finishReason":"STOP"}],'
            '"usageMetadata":{"promptTokenCount":12,"candidatesTokenCount":34,'
            '"cachedContentTokenCount":8}}',
      ]);

      expect(merged.reasoning, '思考中…');
      expect(merged.delta, '雨停了');
      expect(merged.promptTokens, 12);
      expect(merged.completionTokens, 34);
      expect(merged.cachedTokens, 8);
      expect(merged.finishReason, 'STOP');
    });

    test('blockReason 与 error 都变成 error chunk', () {
      final adapter = GeminiAdapter();
      expect(
        adapter
            .parseLine('data: {"promptFeedback":{"blockReason":"SAFETY"}}')!
            .error,
        contains('SAFETY'),
      );
      expect(
        adapter
            .parseLine('data: {"error":{"message":"API key not valid"}}')!
            .error,
        'API key not valid',
      );
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('请求体组装', () {
    test(
      'Anthropic：cache_control 只挂 cacheable 的 system 块，thinking 省掉 temperature',
      () {
        final adapter = AnthropicAdapter();
        final body = adapter.buildBody(
          _request(
            provider: _provider(
              protocol: LlmProtocol.anthropic,
              baseUrl: 'https://api.anthropic.com',
              apiKey: 'sk-ant',
            ),
            model: 'claude-sonnet-4-5',
            system: '你是长篇写作助手',
            messages: const <LlmMessage>[
              LlmMessage(LlmRole.system, '设定集：世界树教会…', cacheable: true),
              LlmMessage(LlmRole.user, '续写下一段'),
            ],
            temperature: 0.8,
            thinking: true,
            thinkingBudget: 2048,
          ),
        );

        final system = body['system']! as List<Object?>;
        expect(system.length, 2);
        final plainBlock = system[0]! as Map<String, Object?>;
        final cachedBlock = system[1]! as Map<String, Object?>;
        expect(plainBlock['text'], '你是长篇写作助手');
        expect(plainBlock.containsKey('cache_control'), isFalse);
        expect(cachedBlock['text'], '设定集：世界树教会…');
        expect(cachedBlock['cache_control'], <String, Object?>{
          'type': 'ephemeral',
        });

        // thinking 模式：带 thinking，且绝不带 temperature。
        expect(body['thinking'], <String, Object?>{
          'type': 'enabled',
          'budget_tokens': 2048,
        });
        expect(body.containsKey('temperature'), isFalse);
        expect(body['max_tokens'], 2048 + 4096);

        // system 消息不重复进 messages。
        final messages = body['messages']! as List<Object?>;
        expect(messages.length, 1);
        expect((messages.first! as Map<String, Object?>)['role'], 'user');
        expect(body['stream'], isTrue);
      },
    );

    test(
      'Anthropic：非 thinking 保留 temperature，extraBody 里的 temperature 在 thinking 下也会被去掉',
      () {
        final adapter = AnthropicAdapter();
        final plain = adapter.buildBody(
          _request(
            provider: _provider(
              protocol: LlmProtocol.anthropic,
              baseUrl: 'https://api.anthropic.com',
            ),
            temperature: 0.7,
            maxTokens: 800,
          ),
        );
        expect(plain['temperature'], 0.7);
        expect(plain.containsKey('thinking'), isFalse);
        expect(plain['max_tokens'], 800);
        expect(plain.containsKey('system'), isFalse);

        final thinking = adapter.buildBody(
          _request(
            provider: _provider(
              protocol: LlmProtocol.anthropic,
              baseUrl: 'https://api.anthropic.com',
              extraBody: const <String, Object?>{
                'temperature': 0.9,
                'top_k': 5,
              },
            ),
            temperature: 0.7,
            thinking: true,
          ),
        );
        expect(thinking.containsKey('temperature'), isFalse);
        expect(thinking['top_k'], 5);
        expect(thinking['thinking'], isA<Map<String, Object?>>());
      },
    );

    test('Anthropic：URL 与请求头', () {
      final adapter = AnthropicAdapter();
      final provider = _provider(
        protocol: LlmProtocol.anthropic,
        baseUrl: 'https://api.anthropic.com/v1/',
        apiKey: 'sk-ant',
      );
      expect(
        adapter.buildUrl(provider),
        'https://api.anthropic.com/v1/messages',
      );

      final headers = adapter.buildHeaders(provider);
      expect(headers['x-api-key'], 'sk-ant');
      expect(headers['anthropic-version'], '2023-06-01');
      expect(headers['content-type'], 'application/json');
    });

    test('Gemini：systemInstruction 与 thinkingConfig', () {
      final adapter = GeminiAdapter();
      final body = adapter.buildBody(
        _request(
          provider: _provider(
            protocol: LlmProtocol.gemini,
            baseUrl: 'https://generativelanguage.googleapis.com',
            apiKey: 'gm-key',
          ),
          model: 'gemini-2.5-pro',
          system: '设定集：雨城',
          messages: const <LlmMessage>[
            LlmMessage(LlmRole.user, '写一段'),
            LlmMessage(LlmRole.assistant, '好的'),
          ],
          temperature: 0.9,
          maxTokens: 500,
          thinking: true,
          thinkingBudget: 1024,
        ),
      );

      final systemInstruction =
          body['systemInstruction']! as Map<String, Object?>;
      final systemParts = systemInstruction['parts']! as List<Object?>;
      expect((systemParts.first! as Map<String, Object?>)['text'], '设定集：雨城');

      final generation = body['generationConfig']! as Map<String, Object?>;
      expect(generation['temperature'], 0.9);
      expect(generation['maxOutputTokens'], 500);
      expect(generation['thinkingConfig'], <String, Object?>{
        'includeThoughts': true,
        'thinkingBudget': 1024,
      });

      final contents = body['contents']! as List<Object?>;
      expect(contents.length, 2);
      final first = contents[0]! as Map<String, Object?>;
      final second = contents[1]! as Map<String, Object?>;
      expect(first['role'], 'user');
      expect(second['role'], 'model');
      expect(
        ((first['parts']! as List<Object?>).first!
            as Map<String, Object?>)['text'],
        '写一段',
      );
    });

    test('Gemini：URL 去掉 models/ 前缀，baseUrl 自带 /v1beta 不重复拼', () {
      final adapter = GeminiAdapter();
      final request = _request(
        provider: _provider(
          protocol: LlmProtocol.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta/',
          apiKey: 'gm-key',
        ),
        model: 'models/gemini-2.5-pro',
      );
      final url = Uri.parse(adapter.buildUrl(request));
      expect(url.path, '/v1beta/models/gemini-2.5-pro:streamGenerateContent');
      expect(url.queryParameters['alt'], 'sse');
      expect(url.queryParameters['key'], 'gm-key');
    });

    test('OpenAI：extraBody 合并 + stream_options + OpenRouter 来源头兜底', () {
      final adapter = OpenAiAdapter();
      final provider = _provider(
        baseUrl: 'https://openrouter.ai/api/v1',
        presetId: 'openrouter',
        extraBody: const <String, Object?>{
          'top_p': 0.9,
          'enable_thinking': false,
        },
      );
      final body = adapter.buildBody(
        _request(
          provider: provider,
          system: '你是写作者',
          temperature: 1.1,
          maxTokens: 256,
        ),
      );

      expect(body['top_p'], 0.9);
      expect(body['enable_thinking'], false);
      expect(body['temperature'], 1.1);
      expect(body['max_tokens'], 256);
      expect(body['stream'], isTrue);
      expect(body['stream_options'], <String, Object?>{'include_usage': true});
      final messages = body['messages']! as List<Object?>;
      expect(messages.first, <String, Object?>{
        'role': 'system',
        'content': '你是写作者',
      });

      final headers = adapter.buildHeaders(provider);
      expect(headers['HTTP-Referer'], 'https://fotext.app');
      expect(headers['X-Title'], 'Fotext');
      expect(headers['authorization'], 'Bearer test-key');
      expect(headers['accept'], 'text/event-stream');
    });

    test('OpenAI：用户自己写的 HTTP-Referer 不被覆盖，非 OpenRouter 不加来源头', () {
      final adapter = OpenAiAdapter();
      final custom = adapter.buildHeaders(
        _provider(
          baseUrl: 'https://openrouter.ai/api/v1',
          headers: const <String, String>{'HTTP-Referer': 'https://mine.dev'},
        ),
      );
      expect(custom['HTTP-Referer'], 'https://mine.dev');

      final plain = adapter.buildHeaders(
        _provider(baseUrl: 'https://api.deepseek.com/v1'),
      );
      expect(plain.containsKey('HTTP-Referer'), isFalse);
      expect(plain['authorization'], 'Bearer test-key');
    });

    test('OpenAI：URL 去斜杠、已带路径时不重复拼', () {
      final adapter = OpenAiAdapter();
      expect(
        adapter.buildUrl(_provider(baseUrl: 'https://api.x.ai/v1/')),
        'https://api.x.ai/v1/chat/completions',
      );
      expect(
        adapter.buildUrl(
          _provider(baseUrl: 'https://api.x.ai/v1/chat/completions'),
        ),
        'https://api.x.ai/v1/chat/completions',
      );
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('ProviderCatalog', () {
    test('至少 20 条，id 唯一，baseUrl 都是合法地址', () {
      final presets = ProviderCatalog.presets;
      expect(presets.length, greaterThanOrEqualTo(20));

      final ids = presets.map((preset) => preset.id).toList();
      expect(ids.toSet().length, ids.length, reason: 'id 必须唯一');

      for (final preset in presets) {
        expect(preset.name.trim(), isNotEmpty, reason: preset.id);
        expect(preset.baseUrl.trim(), isNotEmpty, reason: preset.id);
        final uri = Uri.tryParse(preset.baseUrl);
        expect(uri, isNotNull, reason: '${preset.id} 的 baseUrl 解析失败');
        expect(uri!.hasScheme, isTrue, reason: '${preset.id} 缺少 scheme');
        expect(uri.host, isNotEmpty, reason: '${preset.id} 缺少 host');
      }
    });

    test('必备渠道齐全，分组与免密钥标记正确', () {
      const required = <String>[
        'openai',
        'anthropic',
        'gemini',
        'xai',
        'deepseek',
        'dashscope',
        'volcengine',
        'moonshot',
        'zhipu',
        'minimax',
        'stepfun',
        'hunyuan',
        'qianfan',
        'yi',
        'siliconflow',
        'openrouter',
        'groq',
        'together',
        'commandcode',
        'opencode',
        'ollama',
        'lmstudio',
      ];
      for (final id in required) {
        expect(ProviderCatalog.byId(id), isNotNull, reason: '缺少预设 $id');
      }
      expect(ProviderCatalog.byId('nope'), isNull);

      expect(
        ProviderCatalog.ofGroup(ProviderGroup.local).map((p) => p.id),
        containsAll(<String>['ollama', 'lmstudio']),
      );
      final ollama = ProviderCatalog.byId('ollama')!;
      expect(ollama.needsKey, isFalse);
      expect(ollama.baseUrl, 'http://localhost:11434/v1');
      expect(ProviderCatalog.byId('deepseek')!.protocol, LlmProtocol.openai);
      expect(ProviderCatalog.byId('gemini')!.protocol, LlmProtocol.gemini);
      expect(
        ProviderCatalog.byId('anthropic')!.protocol,
        LlmProtocol.anthropic,
      );
    });

    test('toConfig 生成可编辑配置（id = presetId，key 留空）', () {
      final config = ProviderCatalog.byId('deepseek')!.toConfig(sortIndex: 3);
      expect(config.id, 'deepseek');
      expect(config.presetId, 'deepseek');
      expect(config.apiKey, '');
      expect(config.sortIndex, 3);
      expect(config.enabled, isTrue);
      expect(config.isConfigured, isFalse);
      expect(config.models, isNotEmpty);
    });

    test('seedProviders 幂等：连调两次不产生重复', () {
      final empty = <ProviderConfig>[];
      final once = seedProviders(empty);
      final twice = seedProviders(once);
      final thrice = seedProviders(twice);

      expect(empty, isEmpty, reason: '不能就地改动入参');
      expect(once.length, ProviderCatalog.presets.length);
      expect(twice.length, once.length);
      expect(thrice.length, once.length);

      final ids = twice.map((provider) => provider.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('seedProviders 跳过已有配置（按 id 或 presetId 认）', () {
      final existing = <ProviderConfig>[
        _provider(id: 'my-custom', name: '我的中转'),
        ProviderCatalog.byId('openai')!.toConfig(),
      ];
      final seeded = seedProviders(existing, fromSortIndex: 10);

      expect(seeded.where((p) => p.id == 'openai').length, 1);
      expect(seeded.where((p) => p.id == 'my-custom').length, 1);
      expect(seeded.first.id, 'my-custom');
      expect(seeded.length, ProviderCatalog.presets.length + 1);
    });

    test('Command Code 与 OpenCode Zen 的默认值与端点形状', () {
      final commandCode = ProviderCatalog.byId('commandcode')!;
      expect(commandCode.protocol, LlmProtocol.openai);
      expect(commandCode.group, ProviderGroup.aggregator);
      // OpenAI 兼容路由在 /provider/v1 下，适配器会自己拼 /chat/completions。
      expect(commandCode.baseUrl, 'https://api.commandcode.ai/provider/v1');
      expect(commandCode.models, isNotEmpty);
      expect(commandCode.needsKey, isTrue);

      final openCode = ProviderCatalog.byId('opencode')!;
      expect(openCode.protocol, LlmProtocol.openai);
      expect(openCode.group, ProviderGroup.aggregator);
      expect(openCode.baseUrl, 'https://opencode.ai/zen/v1');
      expect(openCode.models, isNotEmpty);
      expect(openCode.needsKey, isTrue);
    });

    test('OpenCode 自动补 x-opencode-session，别家不补', () {
      final adapter = OpenAiAdapter(dio: Dio());
      final openCode = ProviderCatalog.byId('opencode')!.toConfig();
      final headers = adapter.buildHeaders(
        openCode.copyWith(apiKey: 'sk-test'),
      );
      expect(headers['x-opencode-session'], isNotNull);
      expect(headers['x-opencode-session'], isNotEmpty);
      expect(headers['authorization'], 'Bearer sk-test');

      // 用户自己写了就用他的。
      final custom = adapter.buildHeaders(
        openCode.copyWith(
          apiKey: 'sk-test',
          headers: const {'x-opencode-session': 'my-session-42'},
        ),
      );
      expect(custom['x-opencode-session'], 'my-session-42');

      // Command Code 走的是普通 Bearer，不带这个头。
      final commandCode = adapter.buildHeaders(
        ProviderCatalog.byId(
          'commandcode',
        )!.toConfig().copyWith(apiKey: 'sk-test'),
      );
      expect(commandCode.containsKey('x-opencode-session'), isFalse);
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('RouteTarget', () {
    test('a::b 正常解析，坏输入返回 null', () {
      final target = RouteTarget.parse('deepseek::deepseek-chat')!;
      expect(target.providerId, 'deepseek');
      expect(target.model, 'deepseek-chat');
      expect(target.toString(), 'deepseek::deepseek-chat');

      expect(RouteTarget.parse(''), isNull);
      expect(RouteTarget.parse('deepseek'), isNull);
      expect(RouteTarget.parse('::deepseek-chat'), isNull);
      expect(RouteTarget.parse('deepseek::'), isNull);
      expect(RouteTarget.parse('::'), isNull);
    });

    test('模型名里再带 :: 时后面的整体算模型名', () {
      final target = RouteTarget.parse('openrouter::vendor/model')!;
      expect(target.providerId, 'openrouter');
      expect(target.model, 'vendor/model');
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('流式引擎（假适配器，不走网络）', () {
    test('非 2xx：产出 error chunk 而不是抛异常', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter(
          statusCode: 429,
          body: '{"error":{"message":"额度用完了"}}',
        );
      final adapter = OpenAiAdapter(dio: dio);

      final chunks = await adapter.stream(_request()).toList();
      expect(chunks, hasLength(1));
      expect(chunks.single.error, contains('429'));
      expect(chunks.single.error, contains('额度用完了'));
      expect(chunks.single.done, isTrue);
    });

    test('非 2xx：错误体只截前 500 字', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter(
          statusCode: 500,
          body: 'x' * 2000,
        );
      final chunks = await OpenAiAdapter(dio: dio).stream(_request()).toList();
      expect(chunks.single.error, contains('HTTP 500'));
      expect(chunks.single.error!.length, lessThan(600));
    });

    test('正常流：7 字节分包穿过真实 stream() 仍拼出完整正文', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter(
          statusCode: 200,
          body: _openAiSse,
          chunkSize: 7,
        );
      final chunks = await OpenAiAdapter(dio: dio).stream(_request()).toList();

      expect(chunks.where((chunk) => chunk.delta.isNotEmpty).length, 3);
      expect(chunks.map((chunk) => chunk.delta).join(), '雨后的城市很安静');
      expect(chunks.last.done, isTrue);
      expect(chunks.where((chunk) => chunk.done).length, 1);
      expect(chunks.every((chunk) => chunk.error == null), isTrue);
      // usage 是独立的一行，[DONE] 之前到达。
      final usage = chunks.firstWhere((chunk) => chunk.hasUsage);
      expect(usage.promptTokens, 40);
      expect(usage.completionTokens, 9);
      expect(usage.cachedTokens, 32);
    });

    test('取消：已 cancel 的令牌让流安静收尾（只有 done，没有 error）', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter(
          statusCode: 200,
          body: _openAiSse,
        );
      final token = LlmCancelToken()..cancel();

      final chunks = <LlmChunk>[];
      await for (final chunk in OpenAiAdapter(
        dio: dio,
      ).stream(_request(), cancelToken: token)) {
        chunks.add(chunk);
      }

      expect(token.isCancelled, isTrue);
      expect(chunks, hasLength(1));
      expect(chunks.single.done, isTrue);
      expect(chunks.single.error, isNull);
    });

    test('网络异常（适配器直接抛）也变成 error chunk', () async {
      final dio = Dio()..httpClientAdapter = _ThrowingHttpAdapter();
      final chunks = await OpenAiAdapter(dio: dio).stream(_request()).toList();
      expect(chunks.single.error, isNotNull);
      expect(chunks.single.done, isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('LlmClient 门面', () {
    test('providerById：找不到 / 没填 key 都抛 LlmConfigException', () async {
      final client = LlmClient(
        providersLoader: () async => <ProviderConfig>[
          _provider(id: 'nokey', apiKey: ''),
          _provider(id: 'local', apiKey: '', group: ProviderGroup.local),
        ],
      );

      expect(
        () => client.providerById('missing'),
        throwsA(isA<LlmConfigException>()),
      );
      expect(
        () => client.providerById('nokey'),
        throwsA(
          isA<LlmConfigException>().having(
            (error) => error.message,
            'message',
            contains('API Key'),
          ),
        ),
      );
      final local = await client.providerById('local');
      expect(local.id, 'local');
    });

    test('streamRoute：空路由抛 LlmConfigException，正常路由走对应适配器', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter(
          statusCode: 200,
          body: _openAiSse,
          chunkSize: 11,
        );
      final client = LlmClient(
        providersLoader: () async => <ProviderConfig>[_provider()],
        adapters: <LlmProtocol, LlmAdapter>{
          LlmProtocol.openai: OpenAiAdapter(dio: dio),
        },
      );

      await expectLater(
        client.streamRoute('', (provider, model) => _request()).toList(),
        throwsA(isA<LlmConfigException>()),
      );

      final chunks = await client
          .streamRoute(
            'p1::gpt-test',
            (provider, model) => _request(provider: provider, model: model),
          )
          .toList();
      expect(chunks.map((chunk) => chunk.delta).join(), '雨后的城市很安静');
    });

    test('complete 汇总正文、思维链与用量', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeHttpAdapter(
          statusCode: 200,
          body: _openAiSse,
          chunkSize: 5,
        );
      final client = LlmClient(
        providersLoader: () async => <ProviderConfig>[_provider()],
        adapters: <LlmProtocol, LlmAdapter>{
          LlmProtocol.openai: OpenAiAdapter(dio: dio),
        },
      );

      final result = await client.complete(_request());
      expect(result.text, '雨后的城市很安静');
      expect(result.reasoning, '');
      expect(result.usage.promptTokens, 40);
      expect(result.usage.completionTokens, 9);
      expect(result.usage.cachedTokens, 32);
      expect(result.usage.finishReason, 'stop');
    });

    test('adapterFor 默认按协议给出三家适配器', () {
      final client = LlmClient(
        providersLoader: () async => const <ProviderConfig>[],
      );
      expect(client.adapterFor(LlmProtocol.openai), isA<OpenAiAdapter>());
      expect(client.adapterFor(LlmProtocol.anthropic), isA<AnthropicAdapter>());
      expect(client.adapterFor(LlmProtocol.gemini), isA<GeminiAdapter>());
      expect(
        client.adapterFor(LlmProtocol.openai).protocol,
        LlmProtocol.openai,
      );
      expect(
        client.adapterFor(LlmProtocol.anthropic).protocol,
        LlmProtocol.anthropic,
      );
      expect(
        client.adapterFor(LlmProtocol.gemini).protocol,
        LlmProtocol.gemini,
      );
      // 同一个协议每次拿到的是同一个实例。
      expect(
        identical(
          client.adapterFor(LlmProtocol.gemini),
          client.adapterFor(LlmProtocol.gemini),
        ),
        isTrue,
      );
    });
  });

  // ─────────────────────────────────────────────────────────────
  group('Gemini listModels', () {
    test('请求头用 application/json 而非 text/event-stream，带 x-goog-api-key 与 pageSize=1000', () {
      final adapter = GeminiAdapter();
      final p = _provider(
        protocol: LlmProtocol.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta/models/',
        apiKey: 'AIza-test',
      );
      final headers = adapter.buildListModelsHeaders(p);
      expect(headers['accept'], 'application/json');
      expect(headers['x-goog-api-key'], 'AIza-test');
      expect(headers.containsKey('content-type'), isFalse);

      final uri = adapter.buildListModelsUri(p, pageToken: 'p2');
      expect(uri.path, '/v1beta/models');
      expect(uri.queryParameters['key'], 'AIza-test');
      expect(uri.queryParameters['pageSize'], '1000');
      expect(uri.queryParameters['pageToken'], 'p2');
    });

    test('支持 Google 多页翻页 + 过滤非 generateContent + 兼容中转 data[]', () async {
      var calls = 0;
      final dio = Dio()
        ..httpClientAdapter = _JsonSequenceAdapter((options) {
          calls++;
          expect(options.headers['accept'], 'application/json');
          if (calls == 1) {
            return (
              status: 200,
              body: jsonEncode({
                'models': [
                  {
                    'name': 'models/gemini-2.5-pro',
                    'supportedGenerationMethods': ['generateContent'],
                  },
                  {
                    'name': 'models/text-embedding-004',
                    'supportedGenerationMethods': ['embedContent'],
                  },
                ],
                'nextPageToken': 'tok2',
              }),
            );
          }
          return (
            status: 200,
            body: jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-2.5-flash',
                  'supportedGenerationMethods': ['generateContent'],
                },
              ],
            }),
          );
        });

      final adapter = GeminiAdapter(dio: dio);
      final models = await adapter.listModels(
        _provider(
          protocol: LlmProtocol.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com',
          apiKey: 'AIza-test',
        ),
      );
      expect(calls, 2);
      expect(models, ['gemini-2.5-flash', 'gemini-2.5-pro']);
    });

    test('HTTP 400 / 403 抛出带原因的 LlmRequestException 而不是静默返回空列表', () async {
      final dio = Dio()
        ..httpClientAdapter = _JsonSequenceAdapter(
          (_) => (
            status: 400,
            body: jsonEncode({
              'error': {'message': 'API key not valid'},
            }),
          ),
        );
      final adapter = GeminiAdapter(dio: dio);
      expect(
        () => adapter.listModels(
          _provider(
            protocol: LlmProtocol.gemini,
            baseUrl: 'https://generativelanguage.googleapis.com',
            apiKey: 'bad-key',
          ),
        ),
        throwsA(
          isA<LlmRequestException>().having(
            (e) => e.message,
            'message',
            allOf(contains('HTTP 400'), contains('API key not valid')),
          ),
        ),
      );
    });
  });
}

class _JsonSequenceAdapter implements HttpClientAdapter {
  _JsonSequenceAdapter(this._handler);

  final ({int status, String body}) Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final res = _handler(options);
    return ResponseBody.fromString(
      res.body,
      res.status,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 适配器直接抛异常（模拟 DNS 失败），验证引擎把它吞成 error chunk。
class _ThrowingHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException.connectionError(
      requestOptions: options,
      reason: '模拟 DNS 失败',
      error: const SocketFailure(),
    );
  }

  @override
  void close({bool force = false}) {}
}

class SocketFailure implements Exception {
  const SocketFailure();
}
