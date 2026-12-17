import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/draft_store.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/st_models.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/data/tavern_repo.dart';
import 'package:fotext/ui/localizations.dart';
import 'package:fotext/ui/pages/chapter_editor_page.dart';
import 'package:fotext/ui/pages/system_prompt_page.dart';
import 'package:fotext/ui/pages/tavern_chat_page.dart';
import 'package:fotext/ui/pages/world_setting_page.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/common.dart';
import 'package:fotext/ui/widgets/draft_binding.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap({
  required FotextSettings settings,
  required FotextStore store,
  required BookRepo repo,
  required ProviderVault vault,
  required LlmClient llm,
  TavernRepo? tavernRepo,
  required Widget child,
}) => MultiProvider(
  providers: [
    Provider<FotextStore>.value(value: store),
    Provider<BookRepo>.value(value: repo),
    Provider<TavernRepo>.value(value: tavernRepo ?? TavernRepo(store: store)),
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

  group('TextDraftStore 单元测试', () {
    test('单字段与多字段读写、基线清理、前缀/片段删除与开关控制', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final store = TextDraftStore(prefs);

      expect(store.count, 0);
      await store.write('k1', '草稿内容', baseline: '原文');
      expect(store.read('k1'), '草稿内容');
      expect(store.count, 1);

      // 回到基线时自动移除
      await store.write('k1', '原文', baseline: '原文');
      expect(store.read('k1'), isNull);
      expect(store.count, 0);

      // 多字段表单
      await store.writeMap(
        'form:b1:c1',
        const {'a': '改后', 'b': '原样'},
        baseline: const {'a': '原样', 'b': '原样'},
      );
      expect(store.readMap('form:b1:c1'), const {'a': '改后', 'b': '原样'});

      await store.write('ai_req:c1:polish', '更冷峻');
      expect(store.count, 2);

      // 关闭后不读不写
      store.enabled = false;
      expect(store.read('ai_req:c1:polish'), isNull);
      await store.write('ai_req:c1:polish', '新内容');
      store.enabled = true;
      expect(store.read('ai_req:c1:polish'), '更冷峻');

      // 按包含片段清理
      await store.removeContaining('c1');
      expect(store.count, 0);

      // flushAll 忽略单个回调异常并继续执行
      var called = 0;
      void bad() => throw StateError('boom');
      void good() => called++;
      store
        ..registerFlusher(bad)
        ..registerFlusher(good)
        ..flushAll()
        ..unregisterFlusher(bad)
        ..unregisterFlusher(good);
      expect(called, 1);
    });

    test('FotextSettings.autoSaveDrafts 持久化并同步 drafts.enabled', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      expect(settings.autoSaveDrafts, isTrue);
      expect(settings.drafts.enabled, isTrue);

      settings.setAutoSaveDrafts(false);
      expect(settings.drafts.enabled, isFalse);
      expect(prefs.getBool('fotext.autoSaveDrafts'), isFalse);
      expect(FotextSettings(prefs).drafts.enabled, isFalse);
    });

    test('FormDraftBinding 只绑定非敏感字段，恢复后支持还原与提交清空', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final store = TextDraftStore(prefs);
      final base = TextEditingController(text: 'https://a.com');
      final models = TextEditingController(text: 'm1');
      final secret = TextEditingController(text: 'sk-secret');

      final b1 = FormDraftBinding(
        store: store,
        key: 'provider:p1',
        fields: {'base': base, 'models': models},
      );
      base.text = 'https://b.com';
      secret.text = 'sk-should-never-save';
      b1.dispose();
      base.dispose();
      models.dispose();
      secret.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(store.readMap('provider:p1'), {
        'base': 'https://b.com',
        'models': 'm1',
      });
      expect(prefs.getString('fotext.draft.provider:p1'), isNot(contains('sk-')));

      final base2 = TextEditingController(text: 'https://a.com');
      final models2 = TextEditingController(text: 'm1');
      final b2 = FormDraftBinding(
        store: store,
        key: 'provider:p1',
        fields: {'base': base2, 'models': models2},
      );
      expect(b2.restored, isTrue);
      expect(base2.text, 'https://b.com');
      b2.restoreBaseline();
      expect(base2.text, 'https://a.com');
      expect(b2.restored, isFalse);
      b2.clearAndDetach();
      b2.dispose();
      base2.dispose();
      models2.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(store.count, 0);
    });
  });

  group('UI 自动保存集成测试', () {
    testWidgets('showFrostedInputDialog 意外关闭自动恢复，点还原与取消/确定会清理草稿', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final vault = ProviderVault(store);
      final llm = LlmClient(providersLoader: () async => const []);
      late BuildContext hostCtx;

      await tester.pumpWidget(
        _wrap(
          settings: settings,
          store: store,
          repo: repo,
          vault: vault,
          llm: llm,
          child: Builder(
            builder: (context) {
              hostCtx = context;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 第一次打开，输入后直接 pop（模拟返回键 / 误触外部关闭）
      final f1 = showFrostedInputDialog(
        hostCtx,
        title: '简介',
        initial: '旧简介',
        multiline: true,
        draftKey: 'book_synopsis:b1',
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '半截未保存的新简介');
      await tester.pump();
      Navigator.of(hostCtx).pop();
      await tester.pumpAndSettle();
      expect(await f1, isNull);

      // 第二次打开：自动恢复草稿并显示还原条
      final f2 = showFrostedInputDialog(
        hostCtx,
        title: '简介',
        initial: '旧简介',
        multiline: true,
        draftKey: 'book_synopsis:b1',
      );
      await tester.pumpAndSettle();
      expect(find.text('半截未保存的新简介'), findsOneWidget);
      expect(find.text('已恢复上次自动保存的内容'), findsOneWidget);

      // 点击「还原」回到旧简介
      await tester.tap(find.text('还原'));
      await tester.pumpAndSettle();
      expect(find.text('旧简介'), findsOneWidget);

      // 重新输入后点「取消」显式放弃
      await tester.enterText(find.byType(TextField), '临时放弃');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await f2, isNull);
      expect(settings.drafts.read('book_synopsis:b1'), isNull);
    });

    testWidgets('AI 写作要求弹窗误关后恢复，提交后清理草稿', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final vault = ProviderVault(store);
      final llm = LlmClient(providersLoader: () async => const []);
      final book = await repo.createBook(title: '测试书');
      final ws = (await repo.workspace(book.id))!;
      final ch = ws.chapters.first;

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
          child: ChapterEditorPage(bookId: book.id, chapterId: ch.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('续写'));
      await tester.pumpAndSettle();
      final sheetFields = find.descendant(
        of: find.byType(SingleChildScrollView).last,
        matching: find.byType(TextField),
      );
      await tester.enterText(sheetFields.first, '下一段让主角推开地下室铁门');
      await tester.pump();
      // 误关弹窗
      Navigator.of(tester.element(find.text('开始写作'))).pop();
      await tester.pumpAndSettle();

      // 再次打开：已自动恢复
      await tester.tap(find.text('续写'));
      await tester.pumpAndSettle();
      expect(find.text('下一段让主角推开地下室铁门'), findsOneWidget);
      expect(find.text('已恢复上次自动保存的内容'), findsOneWidget);

      // 点「开始写作」提交后应清空草稿
      await tester.tap(find.text('开始写作'));
      await tester.pumpAndSettle();
      expect(settings.drafts.read('ai_req:${ch.id}:continueWriting'), isNull);
    });

    testWidgets('世界观与系统提示词页编辑后自动落盘', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'fotext.autoSaveMs': 400,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final vault = ProviderVault(store);
      final llm = LlmClient(providersLoader: () async => const []);
      final book = await repo.createBook(title: '世界观书');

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
          child: WorldSettingPage(bookId: book.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '蒸汽与灵气共存的民国架空');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      final savedBook = await repo.book(book.id);
      expect(savedBook?.worldNote, contains('蒸汽与灵气共存的民国架空'));

      // 系统提示词页（写作模式）
      await tester.pumpWidget(
        _wrap(
          settings: settings,
          store: store,
          repo: repo,
          vault: vault,
          llm: llm,
          child: const SystemPromptPage(initialMode: SystemPromptMode.writing),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '请使用克制短句写作');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(settings.writingSystemPrompt, '请使用克制短句写作');
    });

    testWidgets('酒馆聊天输入草稿退出重进后自动恢复', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final tavernRepo = TavernRepo(store: store);
      final vault = ProviderVault(store);
      final llm = LlmClient(providersLoader: () async => const []);
      const char = StCharacter(id: 'char-1', name: '林雾');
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
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          vault: vault,
          llm: llm,
          child: TavernChatPage(chatId: chat.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('点击输入对话或 / 指令…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '我推开酒馆木门坐下');
      await tester.pump();
      // 模拟直接离开页面（未点发送）
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      expect(settings.drafts.read('tavern_chat:${chat.id}'), '我推开酒馆木门坐下');

      // 重新进入聊天页：底部触发条直接显示草稿
      await tester.pumpWidget(
        _wrap(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          vault: vault,
          llm: llm,
          child: TavernChatPage(chatId: chat.id),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('草稿：我推开酒馆木门坐下'), findsOneWidget);
    });
  });
}
