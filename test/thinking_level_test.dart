import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/chapter_ai_helper.dart';
import 'package:fotext/core/context_packer.dart';
import 'package:fotext/core/llm/anthropic_adapter.dart';
import 'package:fotext/core/llm/gemini_adapter.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/openai_adapter.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/models.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/ui/ai_controller.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/thinking_level_selector.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProviderConfig _provider({
  String id = 'p1',
  LlmProtocol protocol = LlmProtocol.openai,
  String baseUrl = 'https://api.openai.com/v1',
  String apiKey = 'test-key',
  String presetId = '',
  Map<String, Object?> extraBody = const <String, Object?>{},
}) => ProviderConfig(
  id: id,
  name: id,
  protocol: protocol,
  baseUrl: baseUrl,
  apiKey: apiKey,
  presetId: presetId,
  extraBody: extraBody,
);

LlmRequest _request({
  ProviderConfig? provider,
  String model = 'gpt-5.1',
  bool thinking = false,
  int? thinkingBudget,
  ThinkingLevel thinkingLevel = ThinkingLevel.auto,
  LlmSamplingParams sampling = const LlmSamplingParams(),
  double? temperature,
  int? maxTokens,
}) => LlmRequest(
  provider: provider ?? _provider(),
  model: model,
  messages: const <LlmMessage>[LlmMessage(LlmRole.user, '继续写')],
  thinking: thinking,
  thinkingBudget: thinkingBudget,
  thinkingLevel: thinkingLevel,
  sampling: sampling,
  temperature: temperature,
  maxTokens: maxTokens,
);

const ContextPack _pack = ContextPack(
  system: '系统',
  userMessage: '用户',
  blocks: <ContextBlock>[],
  hitLore: <LoreCard>[],
  usedSummaries: <Chapter>[],
  estimatedTokens: 2,
  budgetTokens: 100,
  truncated: false,
  anchorText: '',
);

/// 只会返回一段固定正文的假适配器，用来观察上层到底传了什么请求。
class _RecordingAdapter implements LlmAdapter {
  final List<LlmRequest> requests = <LlmRequest>[];

  @override
  LlmProtocol get protocol => LlmProtocol.openai;

  @override
  Stream<LlmChunk> stream(
    LlmRequest request, {
    LlmCancelToken? cancelToken,
  }) async* {
    requests.add(request);
    yield const LlmChunk(delta: '好', done: true);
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

  group('ThinkingLevel', () {
    test('宽松解析与档位预算', () {
      expect(ThinkingLevel.parse(null), ThinkingLevel.auto);
      expect(ThinkingLevel.parse('default'), ThinkingLevel.auto);
      expect(ThinkingLevel.parse('none'), ThinkingLevel.off);
      expect(ThinkingLevel.parse('minimal'), ThinkingLevel.low);
      expect(ThinkingLevel.parse('MEDIUM'), ThinkingLevel.medium);
      expect(ThinkingLevel.parse('xhigh'), ThinkingLevel.high);
      expect(ThinkingLevel.parse('unknown'), ThinkingLevel.auto);
      expect(ThinkingLevel.low.budgetTokens, 1024);
      expect(ThinkingLevel.medium.budgetTokens, 4096);
      expect(ThinkingLevel.high.budgetTokens, 8192);
      expect(ThinkingLevel.off.budgetTokens, isNull);
      expect(ThinkingLevel.auto.enabled, isFalse);
      expect(ThinkingLevel.low.enabled, isTrue);
    });
  });

  group('OpenAI 兼容适配器的思考强度', () {
    test('标准 reasoning_effort：四档与自动', () {
      final adapter = OpenAiAdapter();
      for (final entry in const <ThinkingLevel, String>{
        ThinkingLevel.off: 'none',
        ThinkingLevel.low: 'low',
        ThinkingLevel.medium: 'medium',
        ThinkingLevel.high: 'high',
      }.entries) {
        final body = adapter.buildBody(_request(thinkingLevel: entry.key));
        expect(body['reasoning_effort'], entry.value);
      }
      final auto = adapter.buildBody(_request());
      expect(auto.containsKey('reasoning_effort'), isFalse);
    });

    test('显式档位覆盖预设 reasoningEffort，自动档保留预设原值', () {
      final adapter = OpenAiAdapter();
      final fromPreset = adapter.buildBody(
        _request(sampling: const LlmSamplingParams(reasoningEffort: 'xhigh')),
      );
      expect(fromPreset['reasoning_effort'], 'xhigh');

      final explicit = adapter.buildBody(
        _request(
          thinkingLevel: ThinkingLevel.high,
          sampling: const LlmSamplingParams(reasoningEffort: 'low'),
        ),
      );
      expect(explicit['reasoning_effort'], 'high');
    });

    test('extraBody 最后合并，仍可覆盖自动换算结果', () {
      final adapter = OpenAiAdapter();
      final body = adapter.buildBody(
        _request(
          provider: _provider(
            extraBody: const <String, Object?>{'reasoning_effort': 'max'},
          ),
          thinkingLevel: ThinkingLevel.high,
        ),
      );
      expect(body['reasoning_effort'], 'max');
    });

    test('OpenRouter 走 reasoning 对象', () {
      final adapter = OpenAiAdapter();
      final provider = _provider(
        presetId: 'openrouter',
        baseUrl: 'https://openrouter.ai/api/v1',
      );
      final high = adapter.buildBody(
        _request(
          provider: provider,
          model: 'anthropic/claude-sonnet-4.5',
          thinkingLevel: ThinkingLevel.high,
        ),
      );
      expect(high['reasoning'], <String, Object?>{'effort': 'high'});
      expect(high.containsKey('reasoning_effort'), isFalse);

      final off = adapter.buildBody(
        _request(provider: provider, thinkingLevel: ThinkingLevel.off),
      );
      expect(off['reasoning'], <String, Object?>{'enabled': false});
    });

    test('千问走 enable_thinking + thinking_budget', () {
      final adapter = OpenAiAdapter();
      final provider = _provider(
        presetId: 'dashscope',
        baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      );
      final high = adapter.buildBody(
        _request(
          provider: provider,
          model: 'qwen3-max',
          thinkingLevel: ThinkingLevel.high,
        ),
      );
      expect(high['enable_thinking'], isTrue);
      expect(high['thinking_budget'], 8192);
      expect(high.containsKey('reasoning_effort'), isFalse);

      final medium = adapter.buildBody(
        _request(
          provider: provider,
          model: 'qwen3-max',
          thinkingLevel: ThinkingLevel.medium,
        ),
      );
      expect(medium['thinking_budget'], 4096);

      final off = adapter.buildBody(
        _request(
          provider: provider,
          model: 'qwen3-max',
          thinkingLevel: ThinkingLevel.off,
        ),
      );
      expect(off['enable_thinking'], isFalse);
      expect(off.containsKey('thinking_budget'), isFalse);
    });

    test('智谱 GLM：4.6 只有开关，5.2+ 才有 reasoning_effort，5.3+/5.4 强制思考', () {
      final adapter = OpenAiAdapter();
      final provider = _provider(
        presetId: 'zhipu',
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      );
      final glm46 = adapter.buildBody(
        _request(
          provider: provider,
          model: 'glm-4.6',
          thinkingLevel: ThinkingLevel.high,
        ),
      );
      expect(glm46['thinking'], <String, Object?>{'type': 'enabled'});
      expect(glm46.containsKey('reasoning_effort'), isFalse);

      final glm46Off = adapter.buildBody(
        _request(
          provider: provider,
          model: 'glm-4.6',
          thinkingLevel: ThinkingLevel.off,
        ),
      );
      expect(glm46Off['thinking'], <String, Object?>{'type': 'disabled'});

      final glm52 = adapter.buildBody(
        _request(
          provider: provider,
          model: 'glm-5.2',
          thinkingLevel: ThinkingLevel.medium,
        ),
      );
      expect(glm52['thinking'], <String, Object?>{'type': 'enabled'});
      expect(glm52['reasoning_effort'], 'medium');

      final glm54 = adapter.buildBody(
        _request(
          provider: provider,
          model: 'glm-5.4',
          thinkingLevel: ThinkingLevel.medium,
        ),
      );
      expect(glm54['reasoning_effort'], 'high');

      final glm54Off = adapter.buildBody(
        _request(
          provider: provider,
          model: 'glm-5.4',
          thinkingLevel: ThinkingLevel.off,
        ),
      );
      expect(glm54Off['thinking'], <String, Object?>{'type': 'enabled'});
      expect(glm54Off['reasoning_effort'], 'low');
    });

    test('火山方舟与 Kimi 的思考参数', () {
      final adapter = OpenAiAdapter();
      final ark = _provider(
        presetId: 'volcengine',
        baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
      );
      final arkHigh = adapter.buildBody(
        _request(
          provider: ark,
          model: 'doubao-seed-1-6-250615',
          thinkingLevel: ThinkingLevel.high,
        ),
      );
      expect(arkHigh['thinking'], <String, Object?>{'type': 'enabled'});
      expect(arkHigh['reasoning_effort'], 'high');
      final arkOff = adapter.buildBody(
        _request(
          provider: ark,
          model: 'doubao-seed-1-6-250615',
          thinkingLevel: ThinkingLevel.off,
        ),
      );
      expect(arkOff['thinking'], <String, Object?>{'type': 'disabled'});
      expect(arkOff.containsKey('reasoning_effort'), isFalse);

      final kimi = _provider(
        presetId: 'moonshot',
        baseUrl: 'https://api.moonshot.cn/v1',
      );
      final kimiMedium = adapter.buildBody(
        _request(
          provider: kimi,
          model: 'kimi-k3',
          thinkingLevel: ThinkingLevel.medium,
        ),
      );
      expect(kimiMedium['reasoning_effort'], 'high');
      final kimiOff = adapter.buildBody(
        _request(
          provider: kimi,
          model: 'kimi-k3',
          thinkingLevel: ThinkingLevel.off,
        ),
      );
      expect(kimiOff['reasoning_effort'], 'low');
      final k2Off = adapter.buildBody(
        _request(
          provider: kimi,
          model: 'kimi-k2.6',
          thinkingLevel: ThinkingLevel.off,
        ),
      );
      expect(k2Off['thinking'], <String, Object?>{'type': 'disabled'});
    });
  });

  group('Claude 适配器的思考强度', () {
    final provider = _provider(
      protocol: LlmProtocol.anthropic,
      baseUrl: 'https://api.anthropic.com',
    );

    test('低/中/高对应 1024/4096/8192 预算，并去掉 temperature', () {
      final adapter = AnthropicAdapter();
      for (final entry in const <ThinkingLevel, int>{
        ThinkingLevel.low: 1024,
        ThinkingLevel.medium: 4096,
        ThinkingLevel.high: 8192,
      }.entries) {
        final body = adapter.buildBody(
          _request(
            provider: provider,
            model: 'claude-sonnet-4-5',
            thinkingLevel: entry.key,
            temperature: 0.8,
          ),
        );
        expect(body['thinking'], <String, Object?>{
          'type': 'enabled',
          'budget_tokens': entry.value,
        });
        expect(body.containsKey('temperature'), isFalse);
        expect(body['max_tokens'], entry.value + 4096);
      }
    });

    test('关闭档撤掉 extraBody 里的 thinking，保留 temperature', () {
      final body = AnthropicAdapter().buildBody(
        _request(
          provider: _provider(
            protocol: LlmProtocol.anthropic,
            baseUrl: 'https://api.anthropic.com',
            extraBody: const <String, Object?>{
              'thinking': <String, Object?>{
                'type': 'enabled',
                'budget_tokens': 2048,
              },
            },
          ),
          thinking: true,
          thinkingLevel: ThinkingLevel.off,
          temperature: 0.7,
        ),
      );
      expect(body.containsKey('thinking'), isFalse);
      expect(body['temperature'], 0.7);
      expect(body['max_tokens'], 8192);
    });

    test('预算按 max_tokens 夹紧，配额太小时退回普通模式', () {
      final adapter = AnthropicAdapter();
      final clamped = adapter.buildBody(
        _request(
          provider: provider,
          maxTokens: 2000,
          thinkingLevel: ThinkingLevel.high,
        ),
      );
      expect(clamped['thinking'], <String, Object?>{
        'type': 'enabled',
        'budget_tokens': 1999,
      });
      expect(clamped['max_tokens'], 2000);

      final tooSmall = adapter.buildBody(
        _request(
          provider: provider,
          maxTokens: 1000,
          thinkingLevel: ThinkingLevel.high,
          temperature: 0.7,
        ),
      );
      expect(tooSmall.containsKey('thinking'), isFalse);
      expect(tooSmall['max_tokens'], 1000);
      expect(tooSmall['temperature'], 0.7);
    });

    test('自动档沿用酒馆预设的 reasoning_effort', () {
      final adapter = AnthropicAdapter();
      final body = adapter.buildBody(
        _request(
          provider: provider,
          sampling: const LlmSamplingParams(reasoningEffort: 'medium'),
        ),
      );
      expect(body['thinking'], <String, Object?>{
        'type': 'enabled',
        'budget_tokens': 4096,
      });
    });
  });

  group('Gemini 适配器的思考强度', () {
    final provider = _provider(
      protocol: LlmProtocol.gemini,
      baseUrl: 'https://generativelanguage.googleapis.com',
    );

    Map<String, Object?> thinkingOf(LlmRequest request) {
      final body = GeminiAdapter().buildBody(request);
      final generation = body['generationConfig']! as Map<String, Object?>;
      return generation['thinkingConfig']! as Map<String, Object?>;
    }

    test('2.5 系列使用 thinkingBudget：高强度 8192，关闭按模型取 0 / 128', () {
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-2.5-flash',
            thinkingLevel: ThinkingLevel.high,
          ),
        ),
        <String, Object?>{'includeThoughts': true, 'thinkingBudget': 8192},
      );
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-2.5-flash',
            thinkingLevel: ThinkingLevel.off,
          ),
        ),
        <String, Object?>{'includeThoughts': false, 'thinkingBudget': 0},
      );
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-2.5-pro',
            thinkingLevel: ThinkingLevel.off,
          ),
        ),
        <String, Object?>{'includeThoughts': false, 'thinkingBudget': 128},
      );
    });

    test('Gemini 3 使用 thinkingLevel，Pro 没有 medium / minimal', () {
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-3-pro-preview',
            thinkingLevel: ThinkingLevel.medium,
          ),
        ),
        <String, Object?>{'includeThoughts': true, 'thinkingLevel': 'high'},
      );
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-3-flash',
            thinkingLevel: ThinkingLevel.medium,
          ),
        ),
        <String, Object?>{'includeThoughts': true, 'thinkingLevel': 'medium'},
      );
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-3-pro-preview',
            thinkingLevel: ThinkingLevel.off,
          ),
        ),
        <String, Object?>{'includeThoughts': false, 'thinkingLevel': 'low'},
      );
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-3-flash',
            thinkingLevel: ThinkingLevel.off,
          ),
        ),
        <String, Object?>{'includeThoughts': false, 'thinkingLevel': 'minimal'},
      );
    });

    test('自动档保留旧的 thinking / thinkingBudget 与预设 reasoningEffort', () {
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-2.5-pro',
            thinking: true,
            thinkingBudget: 1024,
          ),
        ),
        <String, Object?>{'includeThoughts': true, 'thinkingBudget': 1024},
      );
      expect(
        thinkingOf(
          _request(
            provider: provider,
            model: 'gemini-2.5-flash',
            sampling: const LlmSamplingParams(reasoningEffort: 'high'),
          ),
        ),
        <String, Object?>{'includeThoughts': true, 'thinkingBudget': 8192},
      );
    });
  });

  group('设置与请求传递', () {
    test('思考强度读写与非法值回退', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'fotext.thinkingLevel': 'high',
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      expect(settings.thinkingLevel, ThinkingLevel.high);

      settings.setThinkingLevel(ThinkingLevel.low);
      expect(settings.thinkingLevel, ThinkingLevel.low);
      expect(prefs.getString('fotext.thinkingLevel'), 'low');
      expect(FotextSettings(prefs).thinkingLevel, ThinkingLevel.low);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'fotext.thinkingLevel': 'ultra',
      });
      final badPrefs = await SharedPreferences.getInstance();
      expect(FotextSettings(badPrefs).thinkingLevel, ThinkingLevel.auto);
    });

    test('AiController 把设置里的思考强度带进实际请求', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final adapter = _RecordingAdapter();
      final llm = LlmClient(
        providersLoader: () async => <ProviderConfig>[
          _provider(id: 'p1', baseUrl: 'https://api.example.com/v1'),
        ],
        adapters: <LlmProtocol, LlmAdapter>{LlmProtocol.openai: adapter},
      );
      settings.setModelRoute(const ModelRoute(text: 'p1::gpt-test'));
      settings.setThinkingLevel(ThinkingLevel.high);
      final controller = AiController(
        llm: llm,
        settings: settings,
        repo: BookRepo(store: store),
      );

      await controller.generate(
        kind: AiTaskKind.polish,
        pack: _pack,
        target: '',
        start: 0,
        end: 0,
      );

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.thinkingLevel, ThinkingLevel.high);
      expect(controller.current?.text, '好');
    });

    test('章节标题 / 摘要的轻量工具请求同样带上思考强度', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      settings.setModelRoute(const ModelRoute(summary: 'p1::gpt-test'));
      settings.setThinkingLevel(ThinkingLevel.medium);
      final adapter = _RecordingAdapter();
      final llm = LlmClient(
        providersLoader: () async => <ProviderConfig>[
          _provider(id: 'p1', baseUrl: 'https://api.example.com/v1'),
        ],
        adapters: <LlmProtocol, LlmAdapter>{LlmProtocol.openai: adapter},
      );

      final result = await runChapterUtilityStream(
        llm: llm,
        settings: settings,
        system: '系统',
        userMessage: '用户',
      );

      expect(result.error, isEmpty);
      expect(adapter.requests.single.thinkingLevel, ThinkingLevel.medium);
    });

    testWidgets('思考强度选择器点一下就会更新设置', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);

      await tester.pumpWidget(
        ChangeNotifierProvider<FotextSettings>.value(
          value: settings,
          child: PrismApp(
            theme: frostedTheme(
              brightness: Brightness.light,
              accentArgb: defaultAccent.toARGB32(),
            ),
            home: const Center(child: ThinkingLevelSelector()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final level in ThinkingLevel.values) {
        expect(find.text(level.label), findsOneWidget);
      }
      await tester.tap(find.text('高'));
      await tester.pump();
      expect(settings.thinkingLevel, ThinkingLevel.high);
      expect(prefs.getString('fotext.thinkingLevel'), 'high');
    });
  });
}
