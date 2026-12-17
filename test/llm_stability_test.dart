import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/chapter_ai_helper.dart';
import 'package:fotext/core/context_packer.dart';
import 'package:fotext/core/llm/anthropic_adapter.dart';
import 'package:fotext/core/llm/gemini_adapter.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/openai_adapter.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/ui/ai_controller.dart';
import 'package:fotext/ui/widgets/context_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ContextPack _pack = ContextPack(
  system: '系统提示',
  userMessage: '用户指令',
  blocks: [
    ContextBlock(
      label: '作品总设定',
      content: '书名：雨夜',
      tokens: 4,
      kind: ContextBlockKind.bookMeta,
    ),
  ],
  hitLore: [],
  usedSummaries: [],
  estimatedTokens: 8,
  budgetTokens: 1000,
  truncated: false,
  anchorText: '',
);

ProviderConfig _provider(LlmProtocol protocol) => ProviderConfig(
  id: 'p1',
  name: 'P1',
  protocol: protocol,
  baseUrl: switch (protocol) {
    LlmProtocol.openai => 'https://api.openai.com/v1',
    LlmProtocol.anthropic => 'https://api.anthropic.com',
    LlmProtocol.gemini => 'https://generativelanguage.googleapis.com',
  },
  apiKey: 'sk-test',
  models: const ['m-text', 'm-polish', 'm-sum', 'm-title'],
);

class _ScriptedAdapter implements LlmAdapter {
  _ScriptedAdapter(this.handler);

  final Stream<LlmChunk> Function(LlmRequest req, LlmCancelToken? token)
  handler;
  final List<LlmRequest> requests = [];

  @override
  LlmProtocol get protocol => LlmProtocol.openai;

  @override
  Stream<LlmChunk> stream(
    LlmRequest request, {
    LlmCancelToken? cancelToken,
  }) {
    requests.add(request);
    return handler(request, cancelToken);
  }

  @override
  Future<List<String>> listModels(ProviderConfig provider) async => const [];

  @override
  Future<({int ttftMs, double tokensPerSecond, String sample})> ping(
    LlmRequest request,
  ) async => (ttftMs: 1, tokensPerSecond: 1.0, sample: 'ok');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('三协议非流式支持与缓存命中率', () {
    test('OpenAI / Anthropic / Gemini 非流式请求体、URL 与 JSON 响应解析', () {
      final oa = OpenAiAdapter();
      final oaReq = LlmRequest(
        provider: _provider(LlmProtocol.openai),
        model: 'gpt-5',
        messages: const [LlmMessage(LlmRole.user, '你好')],
        stream: false,
      );
      final oaBody = oa.buildBody(oaReq);
      expect(oaBody['stream'], isFalse);
      expect(oaBody.containsKey('stream_options'), isFalse);
      expect(
        oa.buildHeaders(oaReq.provider, stream: false)['accept'],
        'application/json',
      );
      final oaChunk = oa.parseJsonResponse(const {
        'choices': [
          {
            'message': {'content': '正文', 'reasoning_content': '思考'},
            'finish_reason': 'stop',
          },
        ],
        'usage': {
          'prompt_tokens': 1000,
          'completion_tokens': 200,
          'prompt_tokens_details': {'cached_tokens': 750},
        },
      });
      expect(oaChunk.delta, '正文');
      expect(oaChunk.reasoning, '思考');
      expect(oaChunk.finishReason, 'stop');
      expect(oaChunk.cacheHitRatio, 0.75);
      expect(
        formatTokenUsage(
          promptTokens: oaChunk.promptTokens,
          completionTokens: oaChunk.completionTokens,
          cachedTokens: oaChunk.cachedTokens,
        ),
        '1.0k↑ 200↓ 缓存 75%',
      );

      final an = AnthropicAdapter();
      final anReq = LlmRequest(
        provider: _provider(LlmProtocol.anthropic),
        model: 'claude-sonnet-4-5',
        messages: const [LlmMessage(LlmRole.user, '你好')],
        stream: false,
      );
      expect(an.buildBody(anReq)['stream'], isFalse);
      final anChunk = an.parseJsonResponse(const {
        'content': [
          {'type': 'thinking', 'thinking': '推演'},
          {'type': 'text', 'text': '回答'},
        ],
        'stop_reason': 'end_turn',
        'usage': {
          'input_tokens': 100,
          'cache_read_input_tokens': 400,
          'cache_creation_input_tokens': 0,
          'output_tokens': 80,
        },
      });
      expect(anChunk.delta, '回答');
      expect(anChunk.reasoning, '推演');
      expect(anChunk.promptTokens, 500);
      expect(anChunk.cachedTokens, 400);
      expect(anChunk.cacheHitRatio, 0.8);

      final gm = GeminiAdapter();
      final gmReq = LlmRequest(
        provider: _provider(LlmProtocol.gemini),
        model: 'gemini-2.5-flash',
        messages: const [LlmMessage(LlmRole.user, '你好')],
        stream: false,
      );
      final gmUri = Uri.parse(gm.buildUrl(gmReq));
      expect(gmUri.path, '/v1beta/models/gemini-2.5-flash:generateContent');
      expect(gmUri.queryParameters.containsKey('alt'), isFalse);
      final gmChunk = gm.parseJsonResponse(const {
        'candidates': [
          {
            'finishReason': 'STOP',
            'content': {
              'parts': [
                {'text': '想一下', 'thought': true},
                {'text': '输出'},
              ],
            },
          },
        ],
        'usageMetadata': {
          'promptTokenCount': 200,
          'candidatesTokenCount': 50,
          'cachedContentTokenCount': 100,
        },
      });
      expect(gmChunk.delta, '输出');
      expect(gmChunk.reasoning, '想一下');
      expect(gmChunk.cacheHitRatio, 0.5);
    });
  });

  group('流式空闲超时、检查点、自动抗截断与分槽位调用', () {
    test('watchStreamIdleTimeout 仅在收到有效输出时重置，纯心跳包仍触发超时', () async {
      final controller = StreamController<LlmChunk>();
      final token = LlmCancelToken();
      var timedOut = false;
      final out = <LlmChunk>[];
      final done = Completer<void>();

      watchStreamIdleTimeout(
        controller.stream,
        timeout: const Duration(milliseconds: 80),
        cancelToken: token,
        onTimeout: () => timedOut = true,
      ).listen(out.add, onDone: done.complete);

      // 40ms 后发有效输出，重置计时
      await Future<void>.delayed(const Duration(milliseconds: 40));
      controller.add(const LlmChunk(delta: '甲'));
      // 之后每隔 45ms 只发空块（心跳），不应重置计时
      await Future<void>.delayed(const Duration(milliseconds: 45));
      controller.add(const LlmChunk());
      await Future<void>.delayed(const Duration(milliseconds: 55));
      await done.future;

      expect(timedOut, isTrue);
      expect(token.isCancelled, isTrue);
      expect(out.first.delta, '甲');
      expect(out.last.error, contains('未收到有效输出'));
      await controller.close();
    });

    test('AiController 保存断流检查点并可恢复，settle 后清除', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs)
        ..setModelRoute(const ModelRoute(text: 'p1::m-text'));
      final adapter = _ScriptedAdapter((req, token) async* {
        yield const LlmChunk(delta: '已经写出的半段', reasoning: '思路');
        yield const LlmChunk(error: '连接中断', done: true);
      });
      final llm = LlmClient(
        providersLoader: () async => [_provider(LlmProtocol.openai)],
        adapters: {LlmProtocol.openai: adapter},
      );
      final ai = AiController(
        llm: llm,
        settings: settings,
        repo: BookRepo(store: MemoryStore()),
        checkpointInterval: Duration.zero,
      );

      await ai.generate(
        kind: AiTaskKind.continueWriting,
        pack: _pack,
        target: '',
        start: 0,
        end: 0,
        checkpointScope: 'chapter:c1',
      );
      await Future<void>.delayed(Duration.zero);

      final ckpt = settings.drafts.readCheckpoint('chapter:c1');
      expect(ckpt, isNotNull);
      expect(ckpt!.text, '已经写出的半段');
      expect(ckpt.reasoning, '思路');
      expect(ckpt.interrupted, isTrue);

      // 模拟重启后用新 AiController 恢复
      final ai2 = AiController(
        llm: llm,
        settings: settings,
        repo: BookRepo(store: MemoryStore()),
      );
      expect(ai2.restoreCheckpoint('chapter:c1', insertAt: 10), isTrue);
      expect(ai2.current?.text, '已经写出的半段');
      expect(ai2.current?.restoredFromCheckpoint, isTrue);

      ai2.settle();
      await Future<void>.delayed(Duration.zero);
      expect(settings.drafts.readCheckpoint('chapter:c1'), isNull);
    });

    test('AiController 开启自动抗截断后最多自动续接 maxAutoContinueRounds 轮', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs)
        ..setModelRoute(const ModelRoute(text: 'p1::m-text'))
        ..setAiAutoContinue(true);
      var call = 0;
      final adapter = _ScriptedAdapter((req, token) async* {
        call++;
        if (call == 1) {
          yield const LlmChunk(delta: '第一段', finishReason: 'length', done: true);
        } else if (call == 2) {
          yield const LlmChunk(delta: '第二段', finishReason: 'length', done: true);
        } else {
          yield const LlmChunk(delta: '第三段', finishReason: 'stop', done: true);
        }
      });
      final llm = LlmClient(
        providersLoader: () async => [_provider(LlmProtocol.openai)],
        adapters: {LlmProtocol.openai: adapter},
      );
      final ai = AiController(
        llm: llm,
        settings: settings,
        repo: BookRepo(store: MemoryStore()),
        maxAutoContinueRounds: 2,
      );

      await ai.generate(
        kind: AiTaskKind.fullChapter,
        pack: _pack,
        target: '',
        start: 0,
        end: 0,
      );
      expect(call, 3);
      expect(ai.current?.text, '第一段第二段第三段');
      expect(ai.current?.isTruncated, isFalse);
    });

    test('润色、梗概、标题分别命中各自独立的模型槽位并传递 stream 开关', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs)
        ..setAiNonStreaming(true)
        ..setModelRoute(
          const ModelRoute(
            text: 'p1::m-text',
            polish: 'p1::m-polish',
            summary: 'p1::m-sum',
            title: 'p1::m-title',
          ),
        );
      final adapter = _ScriptedAdapter((req, token) async* {
        yield const LlmChunk(delta: 'ok', finishReason: 'stop', done: true);
      });
      final llm = LlmClient(
        providersLoader: () async => [_provider(LlmProtocol.openai)],
        adapters: {LlmProtocol.openai: adapter},
      );
      final ai = AiController(
        llm: llm,
        settings: settings,
        repo: BookRepo(store: MemoryStore()),
      );
      await ai.generate(
        kind: AiTaskKind.polish,
        pack: _pack,
        target: '旧',
        start: 0,
        end: 1,
      );
      await runChapterUtilityStream(
        llm: llm,
        settings: settings,
        slot: ModelRouteSlot.summary,
        system: 's',
        userMessage: 'u',
      );
      await runChapterUtilityStream(
        llm: llm,
        settings: settings,
        slot: ModelRouteSlot.title,
        system: 's',
        userMessage: 'u',
      );

      expect(adapter.requests.map((r) => r.model), [
        'm-polish',
        'm-sum',
        'm-title',
      ]);
      expect(adapter.requests.every((r) => r.stream == false), isTrue);
    });
  });
}
