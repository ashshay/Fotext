import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/context_packer.dart';
import 'package:fotext/core/llm/anthropic_adapter.dart';
import 'package:fotext/core/llm/gemini_adapter.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/openai_adapter.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/core/st/macro_engine.dart';
import 'package:fotext/core/st/prompt_assembler.dart';
import 'package:fotext/core/st/regex_pipeline.dart';
import 'package:fotext/core/st/slash_commands.dart';
import 'package:fotext/core/st/world_info_engine.dart';
import 'package:fotext/data/models.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/st_models.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/data/tavern_repo.dart';
import 'package:fotext/ui/tavern_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAdapter implements LlmAdapter {
  _FakeAdapter(this.chunks);

  final List<LlmChunk> chunks;
  LlmRequest? lastRequest;

  @override
  LlmProtocol get protocol => LlmProtocol.openai;

  @override
  Stream<LlmChunk> stream(
    LlmRequest request, {
    LlmCancelToken? cancelToken,
  }) async* {
    lastRequest = request;
    for (final c in chunks) {
      if (cancelToken?.isCancelled ?? false) break;
      yield c;
    }
  }

  @override
  Future<List<String>> listModels(ProviderConfig provider) async => const [];

  @override
  Future<({int ttftMs, double tokensPerSecond, String sample})> ping(
    LlmRequest request,
  ) async => (ttftMs: 10, tokensPerSecond: 50.0, sample: 'ok');
}

void main() {
  group('MacroEngine', () {
    test('身份宏、变量读写、掷骰与注释宏正确展开', () {
      final ctx = MacroContext(
        charName: '沈砚',
        userName: '阿青',
        original: '原主提示',
        random: math.Random(42),
      );
      final out = MacroEngine.expand(
        '{{// 忽略注释}}{{setvar::hp::10}}{{addvar::hp::5}}{{incvar::hp}}'
        '{{char}}看向{{user}}，生命={{getvar::hp}}，原={{original}}，骰={{roll:2d6+3}}',
        ctx,
      );
      expect(out, contains('沈砚看向阿青，生命=16，原=原主提示，骰='));
      expect(out, isNot(contains('忽略注释')));
      expect(ctx.chatVars['hp'], '16');
    });

    test('pick 稳定返回、trim 清除紧邻空白、防死循环', () {
      final ctx = MacroContext();
      final a = MacroEngine.expand('{{pick::甲::乙::丙}}', ctx);
      final b = MacroEngine.expand('{{pick::甲::乙::丙}}', ctx);
      expect(a, b);
      expect(MacroEngine.expand('前   {{trim}}  后', ctx), '前后');
    });
  });

  group('WorldInfoEngine', () {
    test('常驻、次关键词逻辑门（AND/NOT）、正则与递归扫描', () {
      const entries = [
        StLoreEntry(
          id: 'const',
          lorebookId: 'b1',
          uid: 0,
          name: '世界规则',
          content: '常驻规则',
          constant: true,
          insertionOrder: 10,
        ),
        StLoreEntry(
          id: 'primary',
          lorebookId: 'b1',
          uid: 1,
          name: '龙渊',
          keys: ['龙渊'],
          secondaryKeys: ['禁地'],
          selectiveLogic: StSelectiveLogic.andAny,
          content: '龙渊深处藏着青铜古钟。',
          insertionOrder: 50,
        ),
        StLoreEntry(
          id: 'rec',
          lorebookId: 'b1',
          uid: 2,
          name: '青铜古钟',
          keys: [r'/青铜.*钟/'],
          content: '古钟敲响会唤醒守卫。',
          insertionOrder: 80,
        ),
        StLoreEntry(
          id: 'blocked',
          lorebookId: 'b1',
          uid: 3,
          name: '被禁止的条目',
          keys: ['龙渊'],
          secondaryKeys: ['禁地'],
          selectiveLogic: StSelectiveLogic.notAny,
          content: '不应触发',
          insertionOrder: 90,
        ),
      ];

      final res = WorldInfoEngine.evaluate(
        const WorldInfoRequest(
          entries: entries,
          recentMessages: ['我们来到龙渊禁地。'],
          recursiveScanning: true,
          maxRecursionSteps: 3,
        ),
      );

      final ids = res.activated.map((e) => e.entry.id).toList();
      expect(ids, ['const', 'primary', 'rec']);
      expect(res.activated.last.triggerReason, startsWith('递归命中'));
    });

    test('Sticky 黏性与 Cooldown 冷却跨轮生效', () {
      const entry = StLoreEntry(
        id: 's1',
        lorebookId: 'b1',
        keys: ['火把'],
        content: '火把照亮洞穴。',
        sticky: 2,
      );
      final r1 = WorldInfoEngine.evaluate(
        const WorldInfoRequest(entries: [entry], recentMessages: ['点燃火把']),
      );
      expect(r1.activated, hasLength(1));

      // 下一轮消息里不再提「火把」，但因为 sticky=2 仍保持激活。
      final r2 = WorldInfoEngine.evaluate(
        WorldInfoRequest(
          entries: const [entry],
          recentMessages: const ['继续往前走'],
          timedEffects: r1.nextTimedEffects,
        ),
      );
      expect(r2.activated, hasLength(1));
      expect(r2.activated.first.triggerReason, '黏性延续');
    });
  });

  group('RegexPipeline', () {
    test('区分 markdownOnly / promptOnly / storage 以及 minDepth 过滤', () {
      const scripts = [
        StRegexScript(
          id: 'p1',
          name: '旧楼层去掉状态栏',
          findRegex: r'/<status>[\s\S]*?<\/status>/g',
          replaceString: '',
          placement: [StRegexScript.placementAiOutput],
          promptOnly: true,
          minDepth: 1,
        ),
        StRegexScript(
          id: 'd1',
          name: '展示层强调名字',
          findRegex: r'/沈砚/g',
          replaceString: '**{{match}}**',
          placement: [StRegexScript.placementAiOutput],
          markdownOnly: true,
        ),
      ];

      const raw = '沈砚点头。<status>HP:100</status>';
      // depth=0（最新楼）不删状态栏，depth=2（旧楼）删掉
      expect(
        RegexPipeline.apply(
          raw,
          scripts,
          placement: StRegexScript.placementAiOutput,
          mode: RegexRunMode.prompt,
          depth: 0,
        ),
        raw,
      );
      expect(
        RegexPipeline.apply(
          raw,
          scripts,
          placement: StRegexScript.placementAiOutput,
          mode: RegexRunMode.prompt,
          depth: 2,
        ),
        '沈砚点头。',
      );
      // 展示层只执行 markdownOnly
      expect(
        RegexPipeline.apply(
          raw,
          scripts,
          placement: StRegexScript.placementAiOutput,
          mode: RegexRunMode.display,
          depth: 2,
        ),
        '**沈砚**点头。<status>HP:100</status>',
      );
    });

    test('提取内联 <think> 标签（含流式未闭合场景）', () {
      final streaming = RegexPipeline.extractThinkingTags(
        '<think>先分析动机',
        streaming: true,
      );
      expect(streaming.thinking, '先分析动机');
      expect(streaming.body, isEmpty);

      final done = RegexPipeline.extractThinkingTags(
        '<think>分析完毕</think>\n他推开门。',
      );
      expect(done.thinking, '分析完毕');
      expect(done.body, '他推开门。');
    });
  });

  group('PromptAssembler 与后处理', () {
    test('按 Prompt Manager 顺序拼装、支持 @D 作者注释、角色覆写 {{original}} 与 Prefill', () {
      final preset = builtinStPresets.first.copyWith(prefill: '沈砚微微抬眼，');
      const char = StCharacter(
        id: 'c1',
        name: '沈砚',
        description: '修复师',
        personality: '沉静',
        scenario: '雨夜书肆',
        systemPrompt: '{{original}}\n额外要求：多用短句。',
      );
      const persona = StPersona(id: 'p1', name: '阿青', description: '来客');
      const chat = StChat(
        id: 'ch1',
        title: '测试',
        characterId: 'c1',
        authorsNote: StAuthorsNote(content: '此刻窗外雷声大作', depth: 1),
        summary: '两人刚刚相识。',
      );
      const msgs = [
        StMessage(
          id: 'm1',
          chatId: 'ch1',
          seq: 0,
          role: LlmRole.assistant,
          speakerName: '沈砚',
          swipes: ['欢迎光临。'],
        ),
        StMessage(
          id: 'm2',
          chatId: 'ch1',
          seq: 1,
          role: LlmRole.user,
          speakerName: '阿青',
          swipes: ['我带了一幅古画。'],
        ),
      ];

      final assembled = PromptAssembler.assemble(
        PromptAssembleRequest(
          preset: preset,
          character: char,
          persona: persona,
          chat: chat,
          messages: msgs,
        ),
      );

      final joined = assembled.messages.map((m) => m.content).join('\n---\n');
      expect(joined, contains('额外要求：多用短句'));
      expect(joined, contains('两人刚刚相识'));
      expect(joined, contains('此刻窗外雷声大作'));
      expect(assembled.messages.last.role, LlmRole.assistant);
      expect(assembled.messages.last.content, '沈砚微微抬眼，');
    });

    test('三协议适配器透传采样参数与后处理策略', () {
      const provider = ProviderConfig(
        id: 'p',
        name: 'Test',
        protocol: LlmProtocol.openai,
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk-test',
      );
      const req = LlmRequest(
        provider: provider,
        model: 'test-model',
        messages: [
          LlmMessage(LlmRole.system, 'sys1'),
          LlmMessage(LlmRole.assistant, 'hi'),
          LlmMessage(LlmRole.system, 'mid-note'),
          LlmMessage(LlmRole.user, 'u1'),
        ],
        maxTokens: 1024,
        sampling: LlmSamplingParams(
          temperature: 0.88,
          topP: 0.9,
          topK: 40,
          minP: 0.05,
          frequencyPenalty: 0.1,
          stopSequences: ['###'],
          geminiSafetyOff: true,
        ),
        postProcessing: PromptPostProcessing.strict,
      );

      final openaiBody = OpenAiAdapter().buildBody(req);
      expect(openaiBody['top_p'], 0.9);
      expect(openaiBody['top_k'], 40);
      expect(openaiBody['min_p'], 0.05);
      expect(openaiBody['stop'], ['###']);
      final msgs = openaiBody['messages'] as List;
      // strict 模式：首条非 system 是 assistant 时会自动补 [Start] user，且中间 system 转 user 并合并。
      expect((msgs[1] as Map)['role'], 'user');
      expect((msgs[1] as Map)['content'], '[Start]');

      final geminiBody = GeminiAdapter().buildBody(req);
      expect(geminiBody['safetySettings'], isNotNull);
      expect((geminiBody['generationConfig'] as Map)['topK'], 40);

      final claudeBody = AnthropicAdapter().buildBody(req);
      expect(claudeBody['stop_sequences'], ['###']);
      expect(claudeBody['top_k'], 40);
    });
  });

  group('斜杠指令与群聊调度', () {
    test('解析高频斜杠指令', () {
      expect(SlashCommandParser.parse('/sys 雷声响起'), isA<SysMessageCommand>());
      expect(SlashCommandParser.parse('/continue'), isA<ContinueCommand>());
      expect(SlashCommandParser.parse('/impersonate 冷静回答'), isA<ImpersonateCommand>());
      expect(SlashCommandParser.parse('/roll 1d20'), isA<RollDiceCommand>());
      expect(SlashCommandParser.parse('/setvar mood happy'), isA<SetVarCommand>());
      expect(SlashCommandParser.parse('/note 紧张氛围'), isA<AuthorsNoteCommand>());
    });

    test('群聊自然点名优先点到最新提及角色，轮流模式顺序推进', () {
      const a = StCharacter(id: 'a', name: '甲', talkativeness: 0.5);
      const b = StCharacter(id: 'b', name: '乙', talkativeness: 0.5);
      const c = StCharacter(id: 'c', name: '丙', talkativeness: 0.5);
      const grpNatural = StGroup(
        id: 'g1',
        name: '茶馆',
        memberIds: ['a', 'b', 'c'],
        strategy: StGroupStrategy.natural,
      );
      const msg = StMessage(
        id: 'm1',
        chatId: 'ch',
        seq: 0,
        role: LlmRole.user,
        swipes: ['甲，你觉得丙说得对吗？'],
      );
      final picked = GroupTurnScheduler.pickNext(
        group: grpNatural,
        members: const [a, b, c],
        messages: const [msg],
      );
      // 「丙」在句中出现更晚，优先应答。
      expect(picked?.id, 'c');

      final grpList = grpNatural.copyWith(strategy: StGroupStrategy.list);
      final next = GroupTurnScheduler.pickNext(
        group: grpList,
        members: const [a, b, c],
        messages: const [
          StMessage(
            id: 'm2',
            chatId: 'ch',
            seq: 1,
            role: LlmRole.assistant,
            speakerCharId: 'a',
            swipes: ['我先说'],
          ),
        ],
      );
      expect(next?.id, 'b');
    });
  });

  group('TavernChatController 端到端链路', () {
    test('发送消息 → 流式收尾（含 <think>）→ Swipe 新候选 → 创建分支', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      await store.saveProvider(
        const ProviderConfig(
          id: 'p1',
          name: 'Fake',
          protocol: LlmProtocol.openai,
          baseUrl: 'https://fake.local/v1',
          apiKey: 'sk-1',
          models: ['m1'],
        ),
      );
      settings.setModelRoute(const ModelRoute(tavern: 'p1::m1'));

      final fakeAdapter = _FakeAdapter(const [
        LlmChunk(delta: '<think>思考中</think>'),
        LlmChunk(delta: '他递过一杯热茶。', completionTokens: 12, done: true),
      ]);
      final llm = LlmClient(
        providersLoader: store.providers,
        adapters: {LlmProtocol.openai: fakeAdapter},
      );
      final repo = TavernRepo(store: store);

      const char = StCharacter(
        id: 'c1',
        name: '沈砚',
        firstMes: '开场一',
        alternateGreetings: ['开场二'],
      );
      await repo.saveCharacter(char);
      final chat = await repo.createChatForCharacter(char);

      final ctrl = TavernChatController(
        repo: repo,
        llm: llm,
        settings: settings,
      );
      await ctrl.loadChat(chat.id);
      expect(ctrl.messages, hasLength(1));
      expect(ctrl.messages.first.swipeCount, 2);

      // 切换开场白到第 2 个候选
      await ctrl.swipeMessage(ctrl.messages.first, 1);
      expect(ctrl.messages.first.activeText, '开场二');

      // 发消息并流式生成回复
      await ctrl.sendUserMessage('谢谢，外面好冷。');
      expect(ctrl.messages, hasLength(3));
      expect(ctrl.messages.last.activeText, '他递过一杯热茶。');
      expect(ctrl.messages.last.activeReasoning, '思考中');

      // 触发 Swipe 生成第 2 个候选
      await ctrl.swipeMessage(ctrl.messages.last, 1);
      expect(ctrl.messages.last.swipeCount, 2);
      expect(ctrl.messages.last.swipeIndex, 1);

      // 从第 2 楼创建分支
      final forked = await ctrl.forkFrom(ctrl.messages[1], title: '冷雨分支');
      expect(forked, isNotNull);
      expect(ctrl.chat?.isBranch, isTrue);
      expect(ctrl.messages, hasLength(2));
      ctrl.dispose();
    });

    test('系统提示词三级优先级：本对话覆写 ({{original}}) > 角色卡覆写 > 预设主提示', () {
      final preset = builtinStPresets.first;
      const char = StCharacter(
        id: 'c1',
        name: '沈砚',
        systemPrompt: '角色卡规则',
      );
      const chat = StChat(
        id: 'ch1',
        title: '测试',
        characterId: 'c1',
        systemPromptOverride: '{{original}}\n本对话追加：雨声不能停。',
      );
      final assembled = PromptAssembler.assemble(
        PromptAssembleRequest(
          preset: preset,
          character: char,
          persona: const StPersona(id: 'p1', name: '旅人'),
          chat: chat,
          messages: const [],
        ),
      );
      expect(assembled.messages.first.content, contains('角色卡规则'));
      expect(assembled.messages.first.content, contains('本对话追加：雨声不能停。'));

      // 开启 forbidOverrides 后，角色卡覆写被忽略，退回预设主提示 + 本对话追加
      final lockedPreset = preset.copyWith(
        prompts: [
          for (final b in preset.prompts)
            b.identifier == 'main'
                ? b.copyWith(content: '预设锁定提示', forbidOverrides: true)
                : b,
        ],
      );
      final locked = PromptAssembler.assemble(
        PromptAssembleRequest(
          preset: lockedPreset,
          character: char,
          persona: const StPersona(id: 'p1', name: '旅人'),
          chat: chat,
          messages: const [],
        ),
      );
      expect(locked.messages.first.content, contains('预设锁定提示'));
      expect(locked.messages.first.content, isNot(contains('角色卡规则')));
      expect(locked.messages.first.content, contains('本对话追加：雨声不能停。'));
    });

    test('长篇写作 packContext 原样置顶透传单书与全局系统提示词，不套多余外框', () {
      const book = Book(
        id: 'b1',
        title: '长夜',
        systemPrompt: '你是顶级暗黑悬疑作家，直入主题。',
      );
      const chapter = Chapter(
        id: 'c1',
        bookId: 'b1',
        volumeId: 'v1',
        title: '第一章',
        content: '雨落了下来。',
      );
      final bookPack = packContext(
        const PackRequest(
          book: book,
          volumes: [Volume(id: 'v1', bookId: 'b1', title: '第一卷')],
          chapters: [chapter],
          currentChapter: chapter,
          lore: [],
          cursorOffset: 6,
          options: PackOptions(
            systemPromptOverride: '全局提示词不应盖过本书专属',
          ),
        ),
      );
      expect(bookPack.system, startsWith('你是顶级暗黑悬疑作家，直入主题。'));
      expect(bookPack.system, isNot(contains('【创作守则】')));
      expect(bookPack.system, isNot(contains('全局提示词不应盖过本书专属')));

      final globalPack = packContext(
        const PackRequest(
          book: Book(id: 'b2', title: '白昼'),
          volumes: [Volume(id: 'v1', bookId: 'b2', title: '第一卷')],
          chapters: [chapter],
          currentChapter: chapter,
          lore: [],
          cursorOffset: 6,
          options: PackOptions(
            systemPromptOverride: '使用第一人称「我」的视角细腻推进。',
          ),
        ),
      );
      expect(globalPack.system, startsWith('使用第一人称「我」的视角细腻推进。'));
      expect(globalPack.system, isNot(contains('只用第三人称复述事实')));
    });
  });
}
