import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/context_packer.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/draft_store.dart';
import 'package:fotext/data/manual_seeder.dart';
import 'package:fotext/data/models.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/ui/ai_controller.dart';
import 'package:fotext/ui/book_chat_controller.dart';
import 'package:fotext/ui/localizations.dart';
import 'package:fotext/ui/pages/book_search_page.dart';
import 'package:fotext/ui/pages/book_studio_page.dart';
import 'package:fotext/ui/pages/chapter_editor_page.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/context_pill.dart';
import 'package:fotext/ui/widgets/diff_review_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAdapter implements LlmAdapter {
  _RecordingAdapter([this.responder]);

  final Stream<LlmChunk> Function(LlmRequest req, int call)? responder;
  final List<LlmRequest> requests = [];

  @override
  LlmProtocol get protocol => LlmProtocol.openai;

  @override
  Stream<LlmChunk> stream(LlmRequest request, {LlmCancelToken? cancelToken}) {
    requests.add(request);
    final fn = responder;
    if (fn != null) return fn(request, requests.length);
    return Stream<LlmChunk>.value(
      LlmChunk(
        delta: '回复#${requests.length}',
        finishReason: 'stop',
        promptTokens: 1000,
        completionTokens: 120,
        cachedTokens: 800,
        done: true,
      ),
    );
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('packContext 尾部衔接按段数提取并移入 userMessage，不污染稳定 system', () {
    const book = Book(id: 'b1', title: '雨夜');
    const vol = Volume(id: 'v1', bookId: 'b1', title: '第一卷');
    const ch1 = Chapter(
      id: 'c1',
      bookId: 'b1',
      volumeId: 'v1',
      title: '第一章',
      summary: '第一章摘要。',
      content: '第一段。\n\n第二段。\n\n第三段。',
      sortIndex: 0,
    );
    const ch2 = Chapter(
      id: 'c2',
      bookId: 'b1',
      volumeId: 'v1',
      title: '第二章',
      content: '',
      sortIndex: 1,
    );

    final packed = packContext(
      const PackRequest(
        book: book,
        volumes: [vol],
        chapters: [ch1, ch2],
        currentChapter: ch2,
        lore: [],
        cursorOffset: 0,
        options: PackOptions(
          tailAnchorParagraphs: 2,
          anchorInUserMessage: true,
        ),
      ),
    );
    expect(packed.anchorText, '第二段。\n\n第三段。');
    expect(packed.system, isNot(contains('## 上一章末尾')));
    expect(packed.system, isNot(contains('第二段。')));
    expect(packed.userMessage, contains('第二段。'));
    expect(packed.userMessage, contains('第三段。'));
    expect(packed.userMessage, isNot(contains('第一段。')));
  });

  test('BookChatController 仅携带生效候选、支持重生失败回滚、编辑重发与分组折叠', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = FotextSettings(prefs)
      ..setModelRoute(const ModelRoute(text: 'p1::m-text', chat: 'p1::m-chat'));
    final store = MemoryStore();
    final adapter = _RecordingAdapter((req, call) async* {
      if (call == 3) {
        yield const LlmChunk(error: '网络故障', done: true);
        return;
      }
      yield LlmChunk(delta: '候选$call', finishReason: 'stop', done: true);
    });
    final llm = LlmClient(
      providersLoader: () async => const [
        ProviderConfig(
          id: 'p1',
          name: 'P1',
          protocol: LlmProtocol.openai,
          baseUrl: 'https://api.example.com/v1',
          apiKey: 'sk',
          models: ['m-text', 'm-chat'],
        ),
      ],
      adapters: {LlmProtocol.openai: adapter},
    );
    final ctrl = BookChatController(store: store, llm: llm, settings: settings);
    await ctrl.load('b1', activeChapterId: 'c1');
    const ch1 = Chapter(id: 'c1', bookId: 'b1', volumeId: 'v1', title: '第一章');
    const pack = ContextPack(
      system: '书设定',
      userMessage: 'u',
      blocks: [],
      hitLore: [],
      usedSummaries: [],
      estimatedTokens: 10,
      budgetTokens: 1000,
      truncated: false,
      anchorText: '',
    );

    await ctrl.send('你好', chapter: ch1, pack: pack);
    expect(adapter.requests.first.model, 'm-chat');
    expect(adapter.requests.first.messages.first.cacheable, isTrue);
    expect(ctrl.messages.last.activeText, '候选1');

    // 重新生成得到候选 2，再失败生成候选 3 时应保留候选 2
    await ctrl.regenerate(ctrl.messages.last, chapter: ch1, pack: pack);
    expect(ctrl.messages.last.swipeCount, 2);
    expect(ctrl.messages.last.activeText, '候选2');
    await ctrl.regenerate(ctrl.messages.last, chapter: ch1, pack: pack);
    expect(ctrl.messages.last.swipeCount, 2);
    expect(ctrl.messages.last.activeText, '候选2');

    // 下一轮发送只应携带生效的「候选2」，不能包含废弃的「候选1」
    await ctrl.send('继续', chapter: ch1, pack: pack);
    final sentHistory = adapter.requests.last.messages
        .map((m) => m.content)
        .join('|');
    expect(sentHistory, contains('候选2'));
    expect(sentHistory, isNot(contains('候选1')));

    // 默认折叠：非当前章收起，当前章展开
    expect(ctrl.isGroupCollapsed('c1'), isFalse);
    ctrl.focusChapter('c2');
    expect(ctrl.isGroupCollapsed('c1'), isTrue);
    expect(ctrl.isGroupCollapsed('c2'), isFalse);
    ctrl.toggleGroup('c1');
    expect(ctrl.isGroupCollapsed('c1'), isFalse);

    // 编辑第一条用户消息重发会截断后续楼层
    await ctrl.editAndResend(ctrl.messages.first, '改问', chapter: ch1, pack: pack);
    expect(ctrl.messages.length, 2);
    expect(ctrl.messages.first.activeText, '改问');
  });

  test('BookRepo 合并章节、批量移卷、重排序号与 ManualSeeder 幂等', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = FotextSettings(prefs);
    final store = MemoryStore();
    final repo = BookRepo(store: store);

    final seeded = await ManualSeeder.ensureSeeded(repo: repo, settings: settings);
    expect(seeded, isNotNull);
    expect(settings.manualRevision, ManualSeeder.manualRevision);
    // 手动删除后同版本不再自动重建
    await repo.deleteBook(ManualSeeder.manualBookId);
    final skipped = await ManualSeeder.ensureSeeded(repo: repo, settings: settings);
    expect(skipped, isNull);
    // force: true 可重建
    final recreated = await ManualSeeder.ensureSeeded(
      repo: repo,
      settings: settings,
      force: true,
    );
    expect(recreated?.id, ManualSeeder.manualBookId);

    final book = await repo.createBook(title: '批量书', withFirstChapter: false);
    final v1 = (await repo.workspace(book.id))!.volumes.first;
    final v2 = await repo.createVolume(book.id, title: '第二卷');
    final c1 = await repo.createChapter(
      bookId: book.id,
      volumeId: v1.id,
      title: '第九章 雨起',
      content: '甲甲',
    );
    final c2 = await repo.createChapter(
      bookId: book.id,
      volumeId: v1.id,
      title: '第十章 风来',
      content: '乙乙乙',
    );
    final c3 = await repo.createChapter(
      bookId: book.id,
      volumeId: v2.id,
      title: '纯副标题',
      content: '丙',
    );
    await repo.recomputeBookWords(book.id);

    await repo.mergeChapters([c1, c2]);
    expect((await repo.snapshots(c1.id)), hasLength(1));
    final ws1 = (await repo.workspace(book.id))!;
    expect(ws1.chapters.length, 2);
    expect(ws1.chapters.first.content, '甲甲\n\n乙乙乙');
    expect(ws1.book.wordCount, 6);

    await repo.renumberChapters(book.id);
    final ws2 = (await repo.workspace(book.id))!;
    expect(ws2.chapters.map((c) => c.title), ['第一章 雨起', '第二章 纯副标题']);

    await repo.moveChaptersToVolume(book.id, [c3], v1.id);
    final ws3 = (await repo.workspace(book.id))!;
    expect(ws3.chaptersOf(v1.id).length, 2);
  });

  testWidgets('BookSearchPage、BookStudioPage 批量管理、查找替换、检查点恢复与提交日志', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = FotextSettings(prefs)
      ..setModelRoute(const ModelRoute(text: 'p1::m1'));
    final store = MemoryStore();
    final repo = BookRepo(store: store);
    final vault = ProviderVault(store);
    await vault.save(
      const ProviderConfig(
        id: 'p1',
        name: 'P1',
        protocol: LlmProtocol.openai,
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk',
        models: ['m1'],
      ),
    );
    final adapter = _RecordingAdapter();
    final llm = LlmClient(
      providersLoader: () async => vault.enabled,
      adapters: {LlmProtocol.openai: adapter},
    );
    final book = await repo.createBook(title: '检索书', withFirstChapter: false);
    final v1 = (await repo.workspace(book.id))!.volumes.first;
    final c1 = await repo.createChapter(
      bookId: book.id,
      volumeId: v1.id,
      title: '第一章',
      content: '沈砚推开门，沈砚抬头看天。',
    );
    await repo.createChapter(
      bookId: book.id,
      volumeId: v1.id,
      title: '第二章',
      content: '风停了。',
    );
    await repo.recomputeBookWords(book.id);

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. 全书搜索
    final ws = (await repo.workspace(book.id))!;
    await tester.pumpWidget(
      _wrap(
        settings: settings,
        store: store,
        repo: repo,
        vault: vault,
        llm: llm,
        child: BookSearchPage(workspace: ws),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '沈砚');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('2 处'), findsOneWidget);

    // 2. BookStudioPage 批量管理
    await tester.pumpWidget(
      _wrap(
        settings: settings,
        store: store,
        repo: repo,
        vault: vault,
        llm: llm,
        child: BookStudioPage(bookId: book.id),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('章节操作（AI 标题 / 梗概）').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量管理章节'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 章'), findsOneWidget);
    expect(find.text('移卷'), findsOneWidget);
    expect(find.text('合并'), findsOneWidget);
    expect(find.text('重排序号'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    // 3. 写入一条未完成 AI 检查点，打开 ChapterEditorPage 验证恢复与查找替换
    await settings.drafts.saveCheckpoint(
      const GenerationCheckpoint(
        scopeKey: 'chapter:placeholder',
        text: '忽略',
      ),
    );
    await settings.drafts.saveCheckpoint(
      GenerationCheckpoint(
        scopeKey: 'chapter:${c1.id}',
        kind: 'continueWriting',
        text: '断流前留下的段落',
      ),
    );
    await tester.pumpWidget(
      _wrap(
        settings: settings,
        store: store,
        repo: repo,
        vault: vault,
        llm: llm,
        child: ChapterEditorPage(bookId: book.id, chapterId: c1.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('发现上次中断的 AI 草稿'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(find.text('草稿恢复'), findsOneWidget);
    await tester.tap(find.text('✕ 放弃'));
    await tester.pumpAndSettle();

    // 查找与替换
    await tester.tap(find.text('第一章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查找与替换'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '沈砚');
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), '林砚');
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    final bodyField = tester.widget<TextField>(find.byType(TextField).at(2));
    expect(bodyField.controller?.text, '林砚推开门，林砚抬头看天。');

    // 4. DiffReviewCard 缓存命中率与三级提交日志
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _wrap(
        settings: settings,
        store: store,
        repo: repo,
        vault: vault,
        llm: llm,
        child: Surface(
          child: Center(
            child: DiffReviewCard(
              suggestion: const AiSuggestion(
                kind: AiTaskKind.polish,
                target: '旧',
                text: '新',
                reasoning: '',
                start: 0,
                end: 1,
                model: 'm1',
                systemSent: '系统词',
                userSent: '用户词',
                blocks: [ContextBlock(label: '作品总设定', content: '内容', tokens: 3)],
                usage: LlmChunk(
                  promptTokens: 1000,
                  completionTokens: 100,
                  cachedTokens: 800,
                  done: true,
                ),
              ),
              onAdopt: () {},
              onInsert: () {},
              onRetry: () {},
              onDiscard: () {},
              onStop: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SubmissionLogPill), findsOneWidget);
    expect(find.textContaining('缓存 80%'), findsOneWidget);
    await tester.tap(find.byType(SubmissionLogPill));
    await tester.pumpAndSettle();
    expect(find.text('提交日志'), findsOneWidget);
    expect(find.text('1. 预设与系统提示词'), findsOneWidget);
    expect(find.text('2. 上下文明细'), findsOneWidget);
    expect(find.text('3. 本轮提交提示词'), findsOneWidget);
  });

  testWidgets('写前静默梗概失败时弹出三选一，侧边 AI 共创对话可发送并显示回复', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = FotextSettings(prefs)
      ..setModelRoute(const ModelRoute(text: 'p1::m1'))
      ..setAutoSummaryBeforeWrite(true);
    final store = MemoryStore();
    final repo = BookRepo(store: store);
    final vault = ProviderVault(store);
    await vault.save(
      const ProviderConfig(
        id: 'p1',
        name: 'P1',
        protocol: LlmProtocol.openai,
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk',
        models: ['m1'],
      ),
    );
    final adapter = _RecordingAdapter((req, call) async* {
      if (call == 1) {
        yield const LlmChunk(error: '梗概模型限流', done: true);
        return;
      }
      yield const LlmChunk(delta: '对话回复内容', finishReason: 'stop', done: true);
    });
    final llm = LlmClient(
      providersLoader: () async => vault.enabled,
      adapters: {LlmProtocol.openai: adapter},
    );
    final book = await repo.createBook(title: '对话书', withFirstChapter: false);
    final v1 = (await repo.workspace(book.id))!.volumes.first;
    final c1 = await repo.createChapter(
      bookId: book.id,
      volumeId: v1.id,
      title: '第一章',
      content: '已有正文',
    );
    await repo.recomputeBookWords(book.id);

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        settings: settings,
        store: store,
        repo: repo,
        vault: vault,
        llm: llm,
        child: ChapterEditorPage(bookId: book.id, chapterId: c1.id),
      ),
    );
    await tester.pumpAndSettle();

    // 触发续写 -> 静默梗概失败 -> 弹出三选一
    await tester.tap(find.text('续写'));
    await tester.pumpAndSettle();
    expect(find.text('生成正文前静默生成梗概'), findsOneWidget);
    expect(find.text('尾部衔接（仅作当轮前情）'), findsOneWidget);
    await tester.tap(find.text('开始写作'));
    await tester.pumpAndSettle();
    expect(find.text('静默生成梗概失败'), findsOneWidget);
    expect(find.text('重试生成梗概'), findsOneWidget);
    expect(find.text('取消本次生成'), findsOneWidget);
    await tester.tap(find.text('取消本次生成'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    // 打开手机端「AI 共创对话」面板并发送一条消息
    await tester.tap(find.byTooltip('AI 共创对话'));
    await tester.pumpAndSettle();
    expect(find.text('跟书走的 AI 共创对话'), findsOneWidget);
    final chatField = find.byType(TextField).last;
    await tester.enterText(chatField, '帮我看看节奏');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('对话回复内容'), findsOneWidget);
    expect(find.text('写入正文'), findsOneWidget);
    expect(find.text('写入梗概'), findsOneWidget);
  });
}
