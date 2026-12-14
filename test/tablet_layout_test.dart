import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/data/updater.dart';
import 'package:fotext/ui/ai_controller.dart';
import 'package:fotext/ui/app_root.dart';
import 'package:fotext/ui/localizations.dart';
import 'package:fotext/ui/pages/bookshelf_page.dart';
import 'package:fotext/ui/pages/chapter_editor_page.dart';
import 'package:fotext/ui/pages/tavern_home_page.dart';
import 'package:fotext/ui/shell.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/widgets/ai_command_bar.dart';
import 'package:fotext/ui/widgets/diff_review_card.dart';
import 'package:fotext/ui/widgets/tavern_message_body.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 平板断点与手机不变量的门禁：AGENTS.md 规定这四条「手机模式不变量」必须一直在。
///
/// 手机上真机验收不了的形态（平板双栏）在这里用尺寸断言，不靠改模拟器分辨率。
const _phone = Size(412, 915);
const _phoneLandscape = Size(915, 412);
const _tabletLandscape = Size(1280, 800);
const _tabletPortrait = Size(800, 1280);

class _Harness {
  const _Harness({required this.settings, required this.studio});

  final FotextSettings settings;
  final StudioState studio;
}

Future<_Harness> _pump(
  WidgetTester tester,
  Size size, {
  TabletLayout? tabletLayout,
}) async {
  SharedPreferences.setMockInitialValues({
    if (tabletLayout != null) 'fotext.tabletLayout': tabletLayout.index,
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = FotextSettings(prefs);
  final updater = FotextUpdater(prefs, autoCheck: false);
  final store = MemoryStore();
  final vault = ProviderVault(store);
  await vault.load();
  final repo = BookRepo(store: store);
  final studio = StudioState();
  final llm = LlmClient(providersLoader: () async => vault.enabled);

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    FotextApp(
      settings: settings,
      store: store,
      repo: repo,
      studio: studio,
      llm: llm,
      vault: vault,
      updater: updater,
    ),
  );
  await tester.pumpAndSettle();
  return _Harness(settings: settings, studio: studio);
}

void main() {
  group('断点几何', () {
    test('窗口尺寸类按 600 / 840 / 1200 切分', () {
      expect(windowSizeOf(320), WindowSize.compact);
      expect(windowSizeOf(599.9), WindowSize.compact);
      expect(windowSizeOf(600), WindowSize.medium);
      expect(windowSizeOf(839), WindowSize.medium);
      expect(windowSizeOf(840), WindowSize.expanded);
      expect(windowSizeOf(1200), WindowSize.large);
    });

    test('触屏口径：短边 ≥ 600dp 才算平板', () {
      expect(usesTabletLayoutFor(_phone), isFalse);
      expect(usesTabletLayoutFor(_phoneLandscape), isFalse);
      expect(usesTabletLayoutFor(_tabletLandscape), isTrue);
      expect(usesTabletLayoutFor(_tabletPortrait), isTrue);
    });

    test('平板模式三态钉死形态，与尺寸无关', () {
      expect(
        usesTabletLayoutFor(_phone, layout: AdaptiveLayout.tablet),
        isTrue,
      );
      expect(
        usesTabletLayoutFor(_tabletLandscape, layout: AdaptiveLayout.phone),
        isFalse,
      );
    });

    test('书架网格列数随可用宽度变，不写死', () {
      expect(gridColumnsFor(390), 2);
      expect(gridColumnsFor(560), 3);
      expect(gridColumnsFor(810), 5);
      expect(gridColumnsFor(double.infinity), 1);
    });
  });

  group('手机模式不变量', () {
    testWidgets('平板才有的东西一个都不出现', (tester) async {
      await _pump(tester, _phone);

      // 底栏在（手机悬浮胶囊），侧栏不在，双栏不在。
      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
      // 右栏的占位文案也不该出现。
      expect(find.text('从左边挑一本书'), findsNothing);
      // 四格都能点到（书架 / 酒馆 / 工坊 / 我的）。
      expect(find.text('书架'), findsWidgets);
      expect(find.text('酒馆'), findsWidgets);
      expect(find.text('工坊'), findsWidgets);
      expect(find.text('我的'), findsWidgets);
    });

    testWidgets('内容铺满，没有被内容列收窄', (tester) async {
      await _pump(tester, _phone);
      final rect = tester.getRect(find.byType(BookshelfPage));
      expect(rect.left, 0);
      expect(rect.width, _phone.width);
    });

    testWidgets('openDetail 不写右栏', (tester) async {
      await _pump(tester, _phone);
      final shellContext = tester.element(find.byType(FotextShell));
      expect(DetailPaneScope.maybeOf(shellContext), isNull);
      expect(shellContext.canShowTwoPane, isFalse);
    });

    testWidgets('手机横屏同样按手机处理', (tester) async {
      await _pump(tester, _phoneLandscape);
      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
      final rect = tester.getRect(find.byType(BookshelfPage));
      expect(rect.width, _phoneLandscape.width);
    });
  });

  group('平板双栏', () {
    testWidgets('1280×800：侧栏在、双栏在、底栏不在', (tester) async {
      await _pump(tester, _tabletLandscape);
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(NavigationDock), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);
      expect(find.text('从左边挑一本书'), findsOneWidget);
    });

    testWidgets('800×1280：转过来一样是平板', (tester) async {
      await _pump(tester, _tabletPortrait);
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);
    });

    testWidgets('三态开关钉成手机：平板尺寸上也不出现侧栏', (tester) async {
      await _pump(tester, _tabletLandscape, tabletLayout: TabletLayout.phone);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(TwoPaneScaffold), findsNothing);
    });

    testWidgets('三态开关钉成平板：手机尺寸上出现侧栏与双栏', (tester) async {
      // 800 宽仍能开双栏（twoPaneMinWidth = 720），412 宽则只有侧栏。
      await _pump(
        tester,
        const Size(800, 915),
        tabletLayout: TabletLayout.tablet,
      );
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);
    });

    test('右栏控制器：show / clear / handleBack 三态', () {
      final controller = DetailPaneController();
      addTearDown(controller.dispose);
      expect(controller.hasContent, isFalse);
      controller.show((_) => const SizedBox.shrink(), selection: 'a');
      expect(controller.hasContent, isTrue);
      expect(controller.selection, 'a');
      controller.clear();
      expect(controller.hasContent, isFalse);
      expect(controller.handleBack(), isFalse);
    });
  });

  group('写作现场状态', () {
    test('文本态与阅读态共享锚点', () {
      final studio = StudioState();
      addTearDown(studio.dispose);
      studio.open(bookId: 'b1', chapterId: 'c1');
      studio.setAnchor(128);
      expect(studio.anchorOffset, 128);
      studio.setWriteMode(false);
      expect(studio.writeMode, isFalse);
      expect(studio.anchorOffset, 128);
      studio.toggleWriteMode();
      expect(studio.writeMode, isTrue);
      expect(studio.anchorOffset, 128);
    });
  });

  group('酒馆双端与纯 Flutter 渲染', () {
    testWidgets('手机与平板均可切换到酒馆页，且空状态展示导入按钮', (tester) async {
      await _pump(tester, _phone);
      await tester.tap(find.text('酒馆').first);
      await tester.pumpAndSettle();
      expect(find.byType(TavernHomePage), findsOneWidget);
      expect(find.text('酒馆还没有角色'), findsOneWidget);
      expect(find.text('导入角色卡'), findsOneWidget);
    });

    testWidgets('TavernMessageBody 纯 Flutter 渲染思维链、折叠块与状态卡片', (tester) async {
      await tester.pumpWidget(
        PrismApp(
          title: 'Test',
          home: const Surface(
            child: SingleChildScrollView(
              child: TavernMessageBody(
                reasoning: '先检查场景连续性',
                text:
                    '他轻笑一声：「欢迎回来。」\n\n'
                    '<status>心情: 平静\n好感度: 80</status>\n\n'
                    '<details><summary>隐藏笔记</summary>线索在书架后。</details>',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('思维链'), findsOneWidget);
      expect(find.text('状态栏'), findsOneWidget);
      expect(find.text('隐藏笔记'), findsOneWidget);
      await tester.tap(find.text('隐藏笔记'));
      await tester.pumpAndSettle();
      expect(find.text('线索在书架后。'), findsOneWidget);
    });
  });

  group('纯 AI 写作与阅读快速翻页', () {
    test('所有 AI 功能均支持限定字数并计算对应 maxTokens', () {
      for (final kind in AiTaskKind.values) {
        expect(kind.wordPresets, isNotEmpty);
        final prompt = kind.buildPrompt(
          requirement: '突出雨夜孤灯的压迫感',
          targetWords: 1800,
          hasSelection: false,
        );
        expect(prompt, contains('突出雨夜孤灯的压迫感'));
        expect(prompt, contains('1800 字'));
      }
      expect(AiTaskKind.recommendedMaxTokens(0), isNull);
      // 默认不限时不发硬性 maxTokens，避免推理模型思考耗尽配额导致截断。
      expect(AiTaskKind.recommendedMaxTokens(2500), isNull);
      // 用户显式设置上限时仍留足 4 倍余量。
      expect(
        AiTaskKind.recommendedMaxTokens(2500, configuredMaxTokens: 4096),
        greaterThanOrEqualTo(10000),
      );
    });

    testWidgets('写作模式无底部标点栏，点击 AI 弹出要求与字数限定面板；阅读模式支持快速翻页切章', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final vault = ProviderVault(store);
      await vault.load();
      final repo = BookRepo(store: store);
      final studio = StudioState();
      final llm = LlmClient(providersLoader: () async => vault.enabled);

      final book = await repo.createBook(title: '夜行记', withFirstChapter: false);
      final ws = (await repo.workspace(book.id))!;
      final vol = ws.volumes.first;
      final ch1 = await repo.createChapter(
        bookId: book.id,
        volumeId: vol.id,
        title: '第一章 雨夜',
        content: '雨落了一整夜。\n\n灯火摇曳。',
      );
      await repo.createChapter(
        bookId: book.id,
        volumeId: vol.id,
        title: '第二章 黎明',
        content: '天色渐白。',
      );

      tester.view.physicalSize = _phone;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<FotextStore>.value(value: store),
            Provider<BookRepo>.value(value: repo),
            ChangeNotifierProvider<StudioState>.value(value: studio),
            Provider<LlmClient>.value(value: llm),
            ChangeNotifierProvider<ProviderVault>.value(value: vault),
            ChangeNotifierProvider<FotextSettings>.value(value: settings),
          ],
          child: PrismApp(
            title: 'Test',
            localizationsDelegates: FotextUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            home: AdaptiveLayoutScope(
              layout: AdaptiveLayout.phone,
              child: ViewScope(
                size: _phone,
                isMobile: true,
                child: ChapterEditorPage(bookId: book.id, chapterId: ch1.id),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 写作模式：无标点键盘栏，直接显示纯 AI 底栏
      expect(find.byType(AiCommandBar), findsOneWidget);
      expect(find.text('缩进'), findsNothing);
      expect(find.text('撤销'), findsNothing);

      // 点击「续写」弹出要求与字数限定面板
      await tester.tap(find.text('续写'));
      await tester.pumpAndSettle();
      expect(find.text('AI · 续写'), findsOneWidget);
      expect(find.text('限定字数'), findsOneWidget);
      expect(find.text('开始写作'), findsOneWidget);

      // 关闭弹层并切换到阅读模式
      Navigator.of(tester.element(find.text('开始写作'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ModePill));
      await tester.pumpAndSettle();
      // 点击屏幕中区唤出快速翻页底栏
      await tester.tapAt(const Offset(206, 450));
      await tester.pumpAndSettle();
      expect(find.text('上页'), findsOneWidget);
      expect(find.text('下页'), findsOneWidget);
      expect(find.text('下一章'), findsWidgets);
      expect(find.text('目录 · 1/2'), findsOneWidget);

      // 点击底部快速翻页栏里的「下一章」，就地切到第二章
      await tester.tap(find.text('下一章').last);
      await tester.pumpAndSettle();
      expect(find.text('第二章 黎明'), findsWidgets);
      expect(find.text('目录 · 2/2'), findsOneWidget);
    });

    test('LlmChunk 识别三协议长度截断与安全拦停', () {
      expect(const LlmChunk(finishReason: 'length').isTruncated, isTrue);
      expect(const LlmChunk(finishReason: 'max_tokens').isTruncated, isTrue);
      expect(const LlmChunk(finishReason: 'MAX_TOKENS').isTruncated, isTrue);
      expect(const LlmChunk(finishReason: 'SAFETY').isContentBlocked, isTrue);
      expect(
        const LlmChunk(finishReason: 'stop').abnormalFinishWarning,
        isEmpty,
      );
      expect(
        const LlmChunk(finishReason: 'end_turn').abnormalFinishWarning,
        isEmpty,
      );
      expect(
        const LlmChunk(finishReason: 'length').abnormalFinishWarning,
        contains('截断'),
      );
    });

    testWidgets('DiffReviewCard 全量逐段显示多段正文，并展示模型报错与截断告警', (tester) async {
      await tester.pumpWidget(
        PrismApp(
          title: 'Test',
          home: Surface(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  DiffReviewCard(
                    suggestion: const AiSuggestion(
                      kind: AiTaskKind.fullChapter,
                      target: '',
                      text: '第一段雨夜。\n\n第二段推门。\n\n第三段对峙。\n\n第四段拔剑。\n\n第五段尾声。',
                      reasoning: '',
                      start: 0,
                      end: 0,
                      usage: LlmChunk(finishReason: 'length', done: true),
                    ),
                    onAdopt: () {},
                    onInsert: () {},
                    onRetry: () {},
                    onContinue: () {},
                    onDiscard: () {},
                    onStop: () {},
                  ),
                  DiffReviewCard(
                    suggestion: const AiSuggestion(
                      kind: AiTaskKind.continueWriting,
                      target: '',
                      text: '半截正文。',
                      reasoning: '',
                      start: 0,
                      end: 0,
                      error: 'HTTP 429：请求过于频繁，请稍后再试',
                    ),
                    onAdopt: () {},
                    onInsert: () {},
                    onRetry: () {},
                    onDiscard: () {},
                    onStop: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 5 段全部渲染，不再被 maxLines=14 裁掉
      expect(find.textContaining('第一段雨夜'), findsOneWidget);
      expect(find.textContaining('第五段尾声'), findsOneWidget);
      // 长度截断提示与继续补完按钮可见
      expect(find.text('输出被截断'), findsOneWidget);
      expect(find.text('▸ 继续补完'), findsOneWidget);
      // 模型报错完整可见，同时保留已生成的半截正文
      expect(find.text('模型报错'), findsOneWidget);
      expect(find.textContaining('HTTP 429'), findsOneWidget);
      expect(find.textContaining('半截正文'), findsOneWidget);
    });

    testWidgets('窄屏写作页展示章节梗概、AI 生成标题入口，空白下一章自动桥接上章梗概', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final vault = ProviderVault(store);
      await vault.load();
      final repo = BookRepo(store: store);
      final studio = StudioState();
      final llm = LlmClient(providersLoader: () async => vault.enabled);

      final book = await repo.createBook(title: '夜航船', withFirstChapter: false);
      final ws = (await repo.workspace(book.id))!;
      final vol = ws.volumes.first;
      final ch1 = await repo.createChapter(
        bookId: book.id,
        volumeId: vol.id,
        title: '第一章 雨夜工牌',
        content: '沈砚在长街尽头捡起染血的工牌。',
      );
      await repo.saveChapterMeta(
        ch1.copyWith(summary: '沈砚冒雨追查失踪案，于长街拾获七号仓工牌。'),
      );
      final ch2 = await repo.createChapter(
        bookId: book.id,
        volumeId: vol.id,
        title: '第二章',
        content: '',
      );

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<FotextStore>.value(value: store),
            Provider<BookRepo>.value(value: repo),
            ChangeNotifierProvider<StudioState>.value(value: studio),
            Provider<LlmClient>.value(value: llm),
            ChangeNotifierProvider<ProviderVault>.value(value: vault),
            ChangeNotifierProvider<FotextSettings>.value(value: settings),
          ],
          child: PrismApp(
            title: 'Test',
            localizationsDelegates: FotextUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            home: AdaptiveLayoutScope(
              layout: AdaptiveLayout.phone,
              child: ViewScope(
                size: const Size(360, 640),
                isMobile: true,
                child: ChapterEditorPage(bookId: book.id, chapterId: ch2.id),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 顶部本章梗概属性条与上一章梗概桥接卡均正常渲染无溢出
      expect(find.text('本章梗概'), findsOneWidget);
      expect(find.text('AI 生成标题'), findsOneWidget);
      expect(find.text('AI 总结梗概'), findsOneWidget);
      expect(find.textContaining('已承接上章梗概 · 第一章 雨夜工牌'), findsOneWidget);
      expect(find.text('按上章续写'), findsOneWidget);

      // 点击「按上章续写」弹出续写面板，并展示已带入的上章梗概
      await tester.tap(find.text('按上章续写'));
      await tester.pumpAndSettle();
      expect(find.text('AI · 续写'), findsOneWidget);
      expect(find.textContaining('已自动带入上章梗概 · 第一章 雨夜工牌'), findsOneWidget);
    });
  });
}
