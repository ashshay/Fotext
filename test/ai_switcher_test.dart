import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/models.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/st_models.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/data/tavern_repo.dart';
import 'package:fotext/ui/ai_controller.dart';
import 'package:fotext/ui/localizations.dart';
import 'package:fotext/ui/pages/chapter_editor_page.dart';
import 'package:fotext/ui/pages/tavern_chat_page.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/ai_command_bar.dart';
import 'package:fotext/ui/widgets/chapter_meta_sheets.dart';
import 'package:fotext/ui/widgets/diff_review_card.dart';
import 'package:fotext/ui/widgets/model_switch_pill.dart';
import 'package:fotext/ui/widgets/thinking_level_selector.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    yield const LlmChunk(delta: '1. 雨夜来客\n2. 孤灯未眠', done: true);
  }

  @override
  Future<List<String>> listModels(ProviderConfig provider) async => const [];

  @override
  Future<({int ttftMs, double tokensPerSecond, String sample})> ping(
    LlmRequest request,
  ) async => (ttftMs: 1, tokensPerSecond: 1.0, sample: 'ok');
}

Widget _wrap({
  required FotextSettings settings,
  required FotextStore store,
  required BookRepo repo,
  required ProviderVault vault,
  required LlmClient llm,
  required Widget child,
}) => MultiProvider(
  providers: [
    Provider<FotextStore>.value(value: store),
    Provider<BookRepo>.value(value: repo),
    Provider<TavernRepo>(create: (_) => TavernRepo(store: store)),
    ChangeNotifierProvider<StudioState>(create: (_) => StudioState()),
    Provider<LlmClient>.value(value: llm),
    ChangeNotifierProvider<ProviderVault>.value(value: vault),
    ChangeNotifierProvider<FotextSettings>.value(value: settings),
  ],
  child: PrismApp(
    title: 'Test',
    theme: frostedTheme(
      brightness: Brightness.light,
      accentArgb: defaultAccent.toARGB32(),
    ),
    localizationsDelegates: FotextUiLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    locale: const Locale('zh', 'CN'),
    builder: (context, body) => AdaptiveLayoutScope(
      layout: AdaptiveLayout.phone,
      child: ViewScope(
        size: const Size(412, 915),
        isMobile: true,
        child: body ?? const SizedBox.shrink(),
      ),
    ),
    home: child,
  ),
);

Future<
  ({
    FotextSettings settings,
    MemoryStore store,
    BookRepo repo,
    ProviderVault vault,
    LlmClient llm,
    _RecordingAdapter adapter,
  })
>
_setup({
  List<String> models = const ['model-a', 'model-b'],
  ModelRoute route = const ModelRoute(),
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final settings = FotextSettings(prefs);
  settings.setModelRoute(route);
  final store = MemoryStore();
  final vault = ProviderVault(store);
  await vault.save(
    ProviderConfig(
      id: 'p1',
      name: '示例服务',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.example.com/v1',
      apiKey: 'sk-test',
      models: models,
    ),
  );
  final repo = BookRepo(store: store);
  final adapter = _RecordingAdapter();
  final llm = LlmClient(
    providersLoader: () async => vault.enabled,
    adapters: {LlmProtocol.openai: adapter},
  );
  return (
    settings: settings,
    store: store,
    repo: repo,
    vault: vault,
    llm: llm,
    adapter: adapter,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ModelRoute 按八路槽位解析与回退正确', () {
    const empty = ModelRoute();
    expect(empty.effectiveFor(ModelRouteSlot.text), '');
    expect(empty.isFallbackFor(ModelRouteSlot.reasoning), isFalse);

    const onlyText = ModelRoute(text: 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.text), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.polish), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.reasoning), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.chat), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.summary), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.title), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.tavern), 'p1::text-m');
    expect(onlyText.effectiveFor(ModelRouteSlot.tavernSummary), 'p1::text-m');
    expect(onlyText.isFallbackFor(ModelRouteSlot.reasoning), isTrue);
    expect(
      onlyText.fallbackSourceFor(ModelRouteSlot.title),
      ModelRouteSlot.text,
    );

    final withSummary = onlyText.withSlot(ModelRouteSlot.summary, 'p1::sum-m');
    expect(withSummary.effectiveFor(ModelRouteSlot.summary), 'p1::sum-m');
    expect(withSummary.effectiveFor(ModelRouteSlot.title), 'p1::sum-m');
    expect(withSummary.effectiveFor(ModelRouteSlot.tavernSummary), 'p1::sum-m');
    expect(
      withSummary.fallbackSourceFor(ModelRouteSlot.title),
      ModelRouteSlot.summary,
    );
    expect(withSummary.isFallbackFor(ModelRouteSlot.summary), isFalse);
    expect(withSummary.rawFor(ModelRouteSlot.text), 'p1::text-m');

    final withTitle = withSummary.withSlot(ModelRouteSlot.title, 'p1::title-m');
    expect(withTitle.effectiveFor(ModelRouteSlot.title), 'p1::title-m');
    expect(withTitle.effectiveFor(ModelRouteSlot.summary), 'p1::sum-m');
    expect(withTitle.hasFallbackWithout(ModelRouteSlot.title), isTrue);
    expect(ModelRoute.fromJson(withTitle.toJson()).title, 'p1::title-m');

    expect(AiTaskKind.brainstorm.routeSlot, ModelRouteSlot.reasoning);
    expect(AiTaskKind.review.routeSlot, ModelRouteSlot.reasoning);
    expect(AiTaskKind.polish.routeSlot, ModelRouteSlot.polish);
    expect(AiTaskKind.summary.routeSlot, ModelRouteSlot.summary);
    expect(AiTaskKind.generateTitle.routeSlot, ModelRouteSlot.title);
    expect(AiTaskKind.continueWriting.routeSlot, ModelRouteSlot.text);
  });

  testWidgets('AiCommandBar 同时提供模型与思考强度快捷切换', (tester) async {
    final env = await _setup(
      route: const ModelRoute(text: 'p1::model-a'),
    );
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        repo: env.repo,
        vault: env.vault,
        llm: env.llm,
        child: Surface(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: AiCommandBar(
              hasSelection: false,
              busy: false,
              onRun: (_) {},
              onStop: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ModelSwitchPill), findsOneWidget);
    expect(find.byType(ThinkingLevelPill), findsOneWidget);

    // 通过思考强度胶囊切换为「高」
    await tester.tap(find.byType(ThinkingLevelPill));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高'));
    await tester.pumpAndSettle();
    expect(env.settings.thinkingLevel, ThinkingLevel.high);
    expect(find.text('思考·高'), findsOneWidget);

    // 通过模型胶囊同时切换模型与思考强度
    await tester.tap(find.byType(ModelSwitchPill));
    await tester.pumpAndSettle();
    expect(find.text('切换正文模型'), findsOneWidget);
    await tester.tap(find.text('低').last);
    await tester.pump();
    expect(env.settings.thinkingLevel, ThinkingLevel.low);
    await tester.tap(find.text('model-b'));
    await tester.pumpAndSettle();
    expect(env.settings.modelRoute.text, 'p1::model-b');
  });

  testWidgets('仅有一个可用模型且尚未选中时，模型胶囊仍可打开并选定', (tester) async {
    final env = await _setup(models: const ['solo-model']);
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        repo: env.repo,
        vault: env.vault,
        llm: env.llm,
        child: const Surface(child: Center(child: ModelSwitchPill())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('未选模型'), findsOneWidget);
    await tester.tap(find.byType(ModelSwitchPill));
    await tester.pumpAndSettle();
    await tester.tap(find.text('solo-model'));
    await tester.pumpAndSettle();
    expect(env.settings.modelRoute.text, 'p1::solo-model');
  });

  testWidgets('写作要求弹窗按任务槽位切换推理模型与思考强度并实际生效', (tester) async {
    final env = await _setup(
      models: const ['model-a', 'reason-x'],
      route: const ModelRoute(text: 'p1::model-a'),
    );
    final book = await env.repo.createBook(title: '测试书');
    final ws = (await env.repo.workspace(book.id))!;
    final ch = await env.repo.saveChapterContent(ws.chapters.first, '已有正文。');

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        repo: env.repo,
        vault: env.vault,
        llm: env.llm,
        child: ChapterEditorPage(bookId: book.id, chapterId: ch.id),
      ),
    );
    await tester.pumpAndSettle();

    // 滚动底栏找到「给走向」（走 reasoning 槽位）
    final barScrollable = find.descendant(
      of: find.byType(AiCommandBar),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('给走向'),
      160,
      scrollable: barScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('给走向'));
    await tester.pumpAndSettle();

    expect(find.byType(AiQuickConfigBar), findsOneWidget);
    // 直接在弹窗内一键切换思考强度为「中」
    await tester.tap(
      find.descendant(of: find.byType(AiQuickConfigBar), matching: find.text('中')),
    );
    await tester.pump();
    expect(env.settings.thinkingLevel, ThinkingLevel.medium);

    // 切换推理模型为 reason-x
    await tester.tap(
      find.descendant(
        of: find.byType(AiQuickConfigBar),
        matching: find.byType(ModelSwitchPill),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('切换推理模型'), findsOneWidget);
    await tester.tap(find.text('reason-x'));
    await tester.pumpAndSettle();
    expect(env.settings.modelRoute.reasoning, 'p1::reason-x');
    expect(env.settings.modelRoute.text, 'p1::model-a');

    // 提交请求，验证底层收到的是 reason-x 与 medium
    await tester.tap(find.text('开始写作'));
    await tester.pumpAndSettle();
    expect(env.adapter.requests, hasLength(1));
    expect(env.adapter.requests.single.model, 'reason-x');
    expect(env.adapter.requests.single.thinkingLevel, ThinkingLevel.medium);
  });

  testWidgets('AI 标题与梗概弹窗均包含摘要槽位切换条', (tester) async {
    final env = await _setup(
      models: const ['model-a', 'fast-sum'],
      route: const ModelRoute(text: 'p1::model-a'),
    );
    const book = Book(id: 'b1', title: '测试书');
    const emptyChapter = Chapter(
      id: 'c1',
      bookId: 'b1',
      volumeId: 'v1',
      title: '第一章',
      content: '',
    );
    late BuildContext hostCtx;

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        repo: env.repo,
        vault: env.vault,
        llm: env.llm,
        child: Builder(
          builder: (context) {
            hostCtx = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // AI 标题弹窗（空章不自动触发，直接校验切换条）
    final titleFuture = showAiTitleSheet(
      hostCtx,
      book: book,
      chapter: emptyChapter,
    );
    await tester.pumpAndSettle();
    expect(find.text('AI 生成章节标题'), findsOneWidget);
    expect(find.byType(AiQuickConfigBar), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AiQuickConfigBar),
        matching: find.byType(ModelSwitchPill),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('切换章节标题模型'), findsOneWidget);
    await tester.tap(find.text('fast-sum'));
    await tester.pumpAndSettle();
    expect(env.settings.modelRoute.title, 'p1::fast-sum');
    expect(env.settings.modelRoute.summary, isEmpty);
    Navigator.of(hostCtx).pop();
    await tester.pumpAndSettle();
    expect(await titleFuture, isNull);

    // 章节梗概弹窗（独立于标题槽位）
    final sumFuture = showChapterSynopsisSheet(
      hostCtx,
      book: book,
      chapter: emptyChapter,
    );
    await tester.pumpAndSettle();
    expect(find.text('章节梗概'), findsOneWidget);
    expect(find.byType(AiQuickConfigBar), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AiQuickConfigBar),
        matching: find.byType(ModelSwitchPill),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('切换章节梗概模型'), findsOneWidget);
    Navigator.of(tester.element(find.text('切换章节梗概模型'))).pop();
    await tester.pumpAndSettle();
    Navigator.of(hostCtx).pop();
    await tester.pumpAndSettle();
    await sumFuture;
  });

  testWidgets('DiffReviewCard 开启 showModelSwitch 时展示切换条', (tester) async {
    final env = await _setup(route: const ModelRoute(text: 'p1::model-a'));
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        repo: env.repo,
        vault: env.vault,
        llm: env.llm,
        child: Surface(
          child: DiffReviewCard(
            suggestion: const AiSuggestion(
              kind: AiTaskKind.polish,
              target: '旧',
              text: '新',
              reasoning: '',
              start: 0,
              end: 1,
            ),
            showModelSwitch: true,
            onAdopt: () {},
            onInsert: () {},
            onRetry: () {},
            onDiscard: () {},
            onStop: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AiQuickConfigBar), findsOneWidget);
  });

  testWidgets('酒馆聊天页快捷栏、输入窗与控制台均提供模型与思考强度切换', (tester) async {
    final env = await _setup(
      models: const ['model-a', 'rp-model'],
      route: const ModelRoute(text: 'p1::model-a'),
    );
    final tavernRepo = TavernRepo(store: env.store);
    const char = StCharacter(id: 'c-rp', name: '白露');
    await tavernRepo.saveCharacter(char);
    final persona = await tavernRepo.resolvePersona();
    final chat = await tavernRepo.createChatForCharacter(
      char,
      personaId: persona.id,
    );

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        repo: env.repo,
        vault: env.vault,
        llm: env.llm,
        child: TavernChatPage(chatId: chat.id),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ModelSwitchPill), findsOneWidget);
    expect(find.byType(ThinkingLevelPill), findsOneWidget);

    // 打开输入窗：内含酒馆槽位的快捷切换条
    await tester.tap(find.text('点击输入对话或 / 指令…'));
    await tester.pumpAndSettle();
    expect(find.byType(AiQuickConfigBar), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AiQuickConfigBar),
        matching: find.byType(ModelSwitchPill),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('切换酒馆模型'), findsOneWidget);
    await tester.tap(find.text('rp-model'));
    await tester.pumpAndSettle();
    expect(env.settings.modelRoute.tavern, 'p1::rp-model');

    // 关闭输入窗，等顶部提示条自动消失后再点顶栏控制台按钮
    Navigator.of(tester.element(find.text('发送'))).pop();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Prompt 检视 / 作者注释 / 预设'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预设与设定'));
    await tester.pumpAndSettle();
    expect(find.byType(AiQuickConfigBar), findsOneWidget);
    await tester.tap(find.text('注释与记忆'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byType(AiQuickConfigBar),
      160,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byType(AiQuickConfigBar), findsOneWidget);
  });
}
