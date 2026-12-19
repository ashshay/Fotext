import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/core/st/png_chunk_codec.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/st_models.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/data/tavern_repo.dart';
import 'package:fotext/data/updater.dart';
import 'package:fotext/ui/app_root.dart';
import 'package:fotext/ui/chrome.dart';
import 'package:fotext/ui/localizations.dart';
import 'package:fotext/ui/pages/book_studio_page.dart';
import 'package:fotext/ui/pages/chapter_editor_page.dart';
import 'package:fotext/ui/pages/tavern_character_page.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/book_cover.dart';
import 'package:fotext/ui/widgets/diff_review_card.dart';
import 'package:fotext/ui/widgets/image_picker_helper.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements LlmAdapter {
  _StubAdapter(this.reply);

  final String reply;

  @override
  LlmProtocol get protocol => LlmProtocol.openai;

  @override
  Stream<LlmChunk> stream(LlmRequest request, {LlmCancelToken? cancelToken}) =>
      Stream<LlmChunk>.value(
        LlmChunk(
          delta: reply,
          finishReason: 'stop',
          promptTokens: 120,
          completionTokens: 40,
          done: true,
        ),
      );

  @override
  Future<List<String>> listModels(ProviderConfig provider) async => const [];

  @override
  Future<({int ttftMs, double tokensPerSecond, String sample})> ping(
    LlmRequest request,
  ) async => (ttftMs: 1, tokensPerSecond: 1.0, sample: 'ok');
}

Widget _wrapPage({
  required FotextSettings settings,
  required FotextStore store,
  required BookRepo repo,
  required TavernRepo tavernRepo,
  required ProviderVault vault,
  required LlmClient llm,
  required Widget child,
  Size size = const Size(412, 915),
}) => MultiProvider(
  providers: [
    Provider<FotextStore>.value(value: store),
    Provider<BookRepo>.value(value: repo),
    Provider<TavernRepo>.value(value: tavernRepo),
    ChangeNotifierProvider<StudioState>(create: (_) => StudioState()),
    Provider<LlmClient>.value(value: llm),
    ChangeNotifierProvider<ProviderVault>.value(value: vault),
    ChangeNotifierProvider<FotextSettings>.value(value: settings),
    ChangeNotifierProvider<ChromeController>(create: (_) => ChromeController()),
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
        size: size,
        isMobile: true,
        child: body ?? const SizedBox.shrink(),
      ),
    ),
    home: child,
  ),
);

Future<void> _flushDiskIo(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('书架封面与酒馆角色卡头像存储', () {
    test('BookRepo 支持自定义封面落盘、覆盖清理、配色切换与删书清理', () async {
      final tempDir = Directory.systemTemp.createTempSync('fotext_cover_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = MemoryStore();
      final repo = BookRepo(store: store, assetsRootOverride: tempDir);
      final book = await repo.createBook(title: '封面测试');

      final first = await repo.updateBookCover(
        book,
        imageBytes: PngChunkCodec.fallbackPng,
        imageExt: 'png',
      );
      expect(first.coverPath, isNotEmpty);
      expect(File(first.coverPath).existsSync(), isTrue);

      // 再次替换应写入新文件名避免缓存冲突，并清理旧文件
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final second = await repo.updateBookCover(
        first,
        imageBytes: PngChunkCodec.fallbackPng,
        imageExt: 'png',
        accentArgb: 0xFFE06C9F,
      );
      expect(second.coverPath, isNot(equals(first.coverPath)));
      expect(File(second.coverPath).existsSync(), isTrue);
      expect(File(first.coverPath).existsSync(), isFalse);
      expect(second.accentArgb, 0xFFE06C9F);

      // 恢复默认封面会删除托管文件并置空 coverPath
      final cleared = await repo.updateBookCover(second, clearImage: true);
      expect(cleared.coverPath, isEmpty);
      expect(File(second.coverPath).existsSync(), isFalse);

      // 删书时同步清理托管封面
      final third = await repo.updateBookCover(
        cleared,
        imageBytes: PngChunkCodec.fallbackPng,
      );
      expect(File(third.coverPath).existsSync(), isTrue);
      await repo.deleteBook(third.id);
      expect(File(third.coverPath).existsSync(), isFalse);
    });

    test('TavernRepo 支持自定义角色卡头像落盘、替换防缓存、重置与删卡清理', () async {
      final tempDir = Directory.systemTemp.createTempSync('fotext_avatar_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = MemoryStore();
      final repo = TavernRepo(store: store, assetsRootOverride: tempDir);
      const char = StCharacter(id: 'char-1', name: '林栖');
      await repo.saveCharacter(char);

      final first = await repo.updateCharacterAvatar(
        char,
        imageBytes: PngChunkCodec.fallbackPng,
        imageExt: 'png',
      );
      expect(first.avatarPath, isNotEmpty);
      expect(File(first.avatarPath).existsSync(), isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 2));
      final second = await repo.updateCharacterAvatar(
        first,
        imageBytes: PngChunkCodec.fallbackPng,
        imageExt: 'png',
      );
      expect(second.avatarPath, isNot(equals(first.avatarPath)));
      expect(File(second.avatarPath).existsSync(), isTrue);
      expect(File(first.avatarPath).existsSync(), isFalse);

      final reset = await repo.updateCharacterAvatar(second, clearAvatar: true);
      expect(reset.avatarPath, isEmpty);
      expect(File(second.avatarPath).existsSync(), isFalse);

      final third = await repo.updateCharacterAvatar(
        reset,
        imageBytes: PngChunkCodec.fallbackPng,
      );
      expect(File(third.avatarPath).existsSync(), isTrue);
      await repo.deleteCharacter(third.id);
      expect(File(third.avatarPath).existsSync(), isFalse);
    });
  });

  group('UI 集成：书架封面与酒馆角色卡头像自定义', () {
    testWidgets('书架长按菜单与作品工作台均可自定义封面、切换配色并恢复默认', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('fotext_cover_ui_');
      addTearDown(() async {
        debugImagePickerOverride = null;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } on Object {
          // Windows 文件句柄异步释放时忽略临时目录清理错误。
        }
      });
      debugImagePickerOverride = () async => (
        name: 'custom_cover.png',
        ext: 'png',
        bytes: PngChunkCodec.fallbackPng,
      );

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final updater = FotextUpdater(prefs, autoCheck: false);
      final store = MemoryStore();
      final repo = BookRepo(store: store, assetsRootOverride: tempDir);
      final tavernRepo = TavernRepo(store: store, assetsRootOverride: tempDir);
      final vault = ProviderVault(store);
      await vault.load();
      final llm = LlmClient(providersLoader: () async => vault.enabled);
      final book = await repo.createBook(title: '雪夜行舟');

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        FotextApp(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          studio: StudioState(),
          llm: llm,
          vault: vault,
          updater: updater,
        ),
      );
      await tester.pumpAndSettle();

      // 1. 书架长按打开「自定义封面」并选图保存
      await tester.longPress(find.byType(BookCover).first);
      await tester.pumpAndSettle();
      expect(find.text('自定义封面'), findsOneWidget);
      await tester.tap(find.text('自定义封面'));
      await tester.pumpAndSettle();
      expect(find.text('选择本地图片'), findsOneWidget);

      await tester.tap(find.text('选择本地图片'));
      await tester.pumpAndSettle();
      expect(find.text('恢复默认封面'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await _flushDiskIo(tester);
      final afterImg = (await repo.book(book.id))!;
      expect(afterImg.coverPath, isNotEmpty);
      expect(File(afterImg.coverPath).existsSync(), isTrue);
      expect(find.byType(Image), findsWidgets);

      // 2. 在 BookStudioPage 点击封面缩略图，恢复默认封面并更换配色
      await tester.pumpWidget(
        _wrapPage(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          vault: vault,
          llm: llm,
          child: BookStudioPage(bookId: book.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('book-studio-cover-trigger')));
      await tester.pumpAndSettle();
      expect(find.text('恢复默认封面'), findsOneWidget);
      await tester.tap(find.text('恢复默认封面'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('book-cover-color-ffe06c9f')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await _flushDiskIo(tester);

      final afterReset = (await repo.book(book.id))!;
      expect(afterReset.coverPath, isEmpty);
      expect(afterReset.accentArgb, 0xFFE06C9F);
      expect(File(afterImg.coverPath).existsSync(), isFalse);
    });

    testWidgets('酒馆角色详情页、首页长按菜单与编辑器均支持自定义角色头像并恢复默认', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('fotext_avatar_ui_');
      addTearDown(() async {
        debugImagePickerOverride = null;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } on Object {
          // Windows 文件句柄异步释放时忽略临时目录清理错误。
        }
      });
      debugImagePickerOverride = () async => (
        name: 'avatar.png',
        ext: 'png',
        bytes: PngChunkCodec.fallbackPng,
      );

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final updater = FotextUpdater(prefs, autoCheck: false);
      final store = MemoryStore();
      final repo = BookRepo(store: store, assetsRootOverride: tempDir);
      final tavernRepo = TavernRepo(store: store, assetsRootOverride: tempDir);
      final vault = ProviderVault(store);
      await vault.load();
      final llm = LlmClient(providersLoader: () async => vault.enabled);

      const char = StCharacter(
        id: 'char-ui-1',
        name: '苏明月',
        description: '客栈掌柜',
      );
      await tavernRepo.saveCharacter(char);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. 酒馆首页长按角色卡打开「自定义头像」
      await tester.pumpWidget(
        FotextApp(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          studio: StudioState(),
          llm: llm,
          vault: vault,
          updater: updater,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('酒馆').first);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('苏明月'));
      await tester.pumpAndSettle();
      expect(find.text('自定义头像'), findsOneWidget);
      await tester.tap(find.text('自定义头像'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择本地图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await _flushDiskIo(tester);
      final fromHome = (await tavernRepo.character('char-ui-1'))!;
      expect(fromHome.avatarPath, isNotEmpty);
      expect(File(fromHome.avatarPath).existsSync(), isTrue);

      // 2. 角色详情页直接点头像更换新头像（应生成新路径避免旧缓存）
      await tester.pumpWidget(
        _wrapPage(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          vault: vault,
          llm: llm,
          child: const TavernCharacterPage(characterId: 'char-ui-1'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('tavern-char-avatar-trigger')));
      await tester.pumpAndSettle();
      expect(find.text('自定义角色头像'), findsOneWidget);
      expect(find.text('更换头像图片'), findsOneWidget);
      await tester.tap(find.text('更换头像图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await _flushDiskIo(tester);

      final saved = (await tavernRepo.character('char-ui-1'))!;
      expect(saved.avatarPath, isNotEmpty);
      expect(saved.avatarPath, isNot(equals(fromHome.avatarPath)));
      expect(File(saved.avatarPath).existsSync(), isTrue);
      expect(find.byType(Image), findsWidgets);

      // 3. 进入角色编辑器恢复默认头像
      await tester.tap(find.text('编辑角色卡'));
      await tester.pump(const Duration(seconds: 4));
      await _flushDiskIo(tester);
      expect(find.text('更换头像'), findsOneWidget);
      expect(find.text('恢复默认头像'), findsOneWidget);
      await tester.tap(find.text('恢复默认头像'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await _flushDiskIo(tester);

      final cleared = (await tavernRepo.character('char-ui-1'))!;
      expect(cleared.avatarPath, isEmpty);
      expect(File(saved.avatarPath).existsSync(), isFalse);
    });
  });

  group('编辑器续写定位、滚动条与回到顶部按钮', () {
    testWidgets('续写时生成框紧跟前一段正文后出现，写全章仍保持置顶', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs)
        ..setModelRoute(const ModelRoute(text: 'p1::m1'));
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final tavernRepo = TavernRepo(store: store);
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
      final llm = LlmClient(
        providersLoader: () async => vault.enabled,
        adapters: {LlmProtocol.openai: _StubAdapter('这是紧接上文续写出的新段落。')},
      );

      final book = await repo.createBook(title: '续写定位书', withFirstChapter: false);
      final vol = (await repo.workspace(book.id))!.volumes.first;
      final longBody = List<String>.generate(
        35,
        (i) => '第${i + 1}段：窗外雨声渐密，长街尽头一盏孤灯在风里摇晃不定。',
      ).join('\n\n');
      final ch = await repo.createChapter(
        bookId: book.id,
        volumeId: vol.id,
        title: '第一章 雨夜',
        content: longBody,
      );

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapPage(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          vault: vault,
          llm: llm,
          child: ChapterEditorPage(bookId: book.id, chapterId: ch.id),
        ),
      );
      await tester.pumpAndSettle();

      // 触发续写
      await tester.tap(find.text('续写'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始写作'));
      await tester.pumpAndSettle();

      // 生成框必须出现在正文 TextField 之后，而不是顶部
      final fieldRect = tester.getRect(find.byType(TextField).first);
      final cardRect = tester.getRect(find.byType(DiffReviewCard));
      expect(cardRect.top, greaterThanOrEqualTo(fieldRect.bottom));
      expect(find.text('接续上文生成'), findsOneWidget);
      expect(find.text('当前原稿'), findsNothing);
      expect(find.textContaining('这是紧接上文续写出的新段落'), findsOneWidget);

      // 并且视口已滚动到正文末尾与生成框衔接处，不会跳回 offset 0
      final editorScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const ValueKey('chapter-editor-write-scrollbar')),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(editorScrollable.position.pixels, greaterThan(0));

      // 放弃续写后触发「写全章」，确认整章替换模式仍保持在顶部
      await tester.tap(find.text('✕ 放弃'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('写全章'));
      await tester.pumpAndSettle();
      final reqField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.hintText?.contains('输入本章梗概与要求') ?? false),
      );
      await tester.enterText(reqField, '重写这一章的开局');
      await tester.tap(find.text('开始写作'));
      await tester.pumpAndSettle();

      final fullCardRect = tester.getRect(find.byType(DiffReviewCard));
      final fullFieldRect = tester.getRect(find.byType(TextField).first);
      expect(fullCardRect.bottom, lessThanOrEqualTo(fullFieldRect.top));
      expect(find.text('当前原稿'), findsOneWidget);
    });

    testWidgets('编辑模式带交互式滚动条，编辑态与阅读态向上回滑时顶部出现回到顶部按钮', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final tavernRepo = TavernRepo(store: store);
      final vault = ProviderVault(store);
      await vault.load();
      final llm = LlmClient(providersLoader: () async => vault.enabled);

      final book = await repo.createBook(title: '滚动体验书', withFirstChapter: false);
      final vol = (await repo.workspace(book.id))!.volumes.first;
      final longBody = List<String>.generate(
        50,
        (i) => '第${i + 1}段：石阶湿滑，风从巷口灌进来，吹得檐下铁马叮当作响。',
      ).join('\n\n');
      final ch = await repo.createChapter(
        bookId: book.id,
        volumeId: vol.id,
        title: '第一章 长街',
        content: longBody,
      );

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapPage(
          settings: settings,
          store: store,
          repo: repo,
          tavernRepo: tavernRepo,
          vault: vault,
          llm: llm,
          child: ChapterEditorPage(bookId: book.id, chapterId: ch.id),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 编辑模式存在显式滚动条，且初始在顶部时不显示回到顶部按钮
      final scrollbarFinder = find.byKey(
        const ValueKey('chapter-editor-write-scrollbar'),
      );
      expect(scrollbarFinder, findsOneWidget);
      final scrollbar = tester.widget<Scrollbar>(scrollbarFinder);
      expect(scrollbar.thumbVisibility, isTrue);
      expect(
        find.byKey(const ValueKey('scroll-back-to-top-button')),
        findsNothing,
      );

      // 2. 先向下浏览（pixels 增大），按钮保持隐藏
      final writeScrollView = find.byType(SingleChildScrollView).first;
      await tester.drag(writeScrollView, const Offset(0, -600));
      await tester.pumpAndSettle();
      final writeScrollState = tester.state<ScrollableState>(
        find.descendant(
          of: scrollbarFinder,
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(writeScrollState.position.pixels, greaterThan(300));
      expect(
        find.byKey(const ValueKey('scroll-back-to-top-button')),
        findsNothing,
      );

      // 3. 向上回滑（手指向下滑、内容向顶部滚动），顶部弹出「回到顶部」按钮
      await tester.drag(writeScrollView, const Offset(0, 120));
      await tester.pumpAndSettle();
      final backBtn = find.byKey(const ValueKey('scroll-back-to-top-button'));
      expect(backBtn, findsOneWidget);
      expect(find.text('回到顶部'), findsOneWidget);
      expect(tester.getRect(backBtn).top, lessThan(160));

      // 4. 点击回到顶部：平滑回到 0 并自动隐藏
      await tester.tap(backBtn);
      await tester.pumpAndSettle();
      expect(writeScrollState.position.pixels, closeTo(0, 1.0));
      expect(backBtn, findsNothing);

      // 5. 切到阅读模式同样验证向上回滑出现顶部「回到顶部」按钮
      await tester.tap(find.byType(ModePill));
      await tester.pumpAndSettle();
      final readList = find.byType(ListView).first;
      await tester.drag(readList, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.drag(readList, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(backBtn, findsOneWidget);
      await tester.tap(backBtn);
      await tester.pumpAndSettle();
      final readScrollState = tester.state<ScrollableState>(
        find.descendant(
          of: readList,
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(readScrollState.position.pixels, closeTo(0, 1.0));
      expect(backBtn, findsNothing);
    });
  });
}
