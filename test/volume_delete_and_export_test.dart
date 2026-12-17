import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/book_export.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/core/novel_format.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/models.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/ui/localizations.dart';
import 'package:fotext/ui/pages/book_studio_page.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/book_export_sheet.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap({
  required FotextSettings settings,
  required FotextStore store,
  required BookRepo repo,
  required Widget child,
}) => MultiProvider(
  providers: [
    Provider<FotextStore>.value(value: store),
    Provider<BookRepo>.value(value: repo),
    ChangeNotifierProvider<StudioState>(create: (_) => StudioState()),
    Provider<LlmClient>(create: (_) => LlmClient(providersLoader: () async => const [])),
    ChangeNotifierProvider<ProviderVault>(create: (_) => ProviderVault(store)),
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

  group('分卷删除仓储逻辑', () {
    test('删除非空分卷默认连同章节/快照/批注一起删除并重算全书字数', () async {
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final book = await repo.createBook(title: '长夜', withFirstChapter: false);
      final v1 = (await repo.workspace(book.id))!.volumes.first;
      final v2 = await repo.createVolume(book.id, title: '第二卷');
      final c1 = await repo.createChapter(
        bookId: book.id,
        volumeId: v1.id,
        title: '第一章',
        content: '一二三四',
      );
      await repo.createChapter(
        bookId: book.id,
        volumeId: v2.id,
        title: '第二章',
        content: '五六',
      );
      await repo.recomputeBookWords(book.id);
      await repo.snapshot(c1, label: '快照');
      await repo.saveAnnotation(
        Annotation(
          id: 'n1',
          bookId: book.id,
          chapterId: c1.id,
          kind: AnnotationKind.foreshadow,
          body: '伏笔',
        ),
      );

      await repo.deleteVolume(v1);

      final ws = (await repo.workspace(book.id))!;
      expect(ws.volumes.map((v) => v.id), [v2.id]);
      expect(ws.chapters.map((c) => c.title), ['第二章']);
      expect(ws.book.wordCount, 2);
      expect(await repo.snapshots(c1.id), isEmpty);
      expect(await repo.annotationsOfBook(book.id), isEmpty);
    });

    test('删除分卷时可把章节移至另一卷并保留正文与字数', () async {
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final book = await repo.createBook(title: '长夜', withFirstChapter: false);
      final v1 = (await repo.workspace(book.id))!.volumes.first;
      final v2 = await repo.createVolume(book.id, title: '第二卷');
      await repo.createChapter(
        bookId: book.id,
        volumeId: v1.id,
        title: '卷一甲',
        content: '甲甲甲',
      );
      await repo.createChapter(
        bookId: book.id,
        volumeId: v1.id,
        title: '卷一乙',
        content: '乙乙',
      );
      await repo.createChapter(
        bookId: book.id,
        volumeId: v2.id,
        title: '卷二甲',
        content: '丙',
      );
      await repo.recomputeBookWords(book.id);

      await repo.deleteVolume(v1, moveChaptersToVolumeId: v2.id);

      final ws = (await repo.workspace(book.id))!;
      expect(ws.volumes.map((v) => v.id), [v2.id]);
      expect(ws.chaptersOf(v2.id).map((c) => c.title), ['卷二甲', '卷一甲', '卷一乙']);
      expect(ws.book.wordCount, 6);

      await expectLater(
        () => repo.deleteVolume(v2, moveChaptersToVolumeId: v2.id),
        throwsArgumentError,
      );
      await expectLater(
        () => repo.deleteVolume(v2, moveChaptersToVolumeId: 'missing'),
        throwsArgumentError,
      );
    });
  });

  group('书籍导出纯逻辑', () {
    test('sanitizeExportFileName 过滤非法字符与边界情况', () {
      expect(sanitizeExportFileName('雨夜/来客:一*?<>|'), '雨夜_来客_一_');
      expect(sanitizeExportFileName('  ...  '), '未命名作品');
      expect(sanitizeExportFileName('  长夜   将明. '), '长夜 将明');
      final long = List<String>.filled(120, '书').join();
      expect(sanitizeExportFileName(long).runes.length, 80);
    });

    test('TXT / Markdown / 分章 ZIP（含单卷、空章过滤与重名去重）', () {
      const book = Book(
        id: 'b1',
        title: '雨夜/纪事',
        author: '林某',
        genre: '悬疑',
        synopsis: '一段简介。',
      );
      const volumes = [
        Volume(id: 'v1', bookId: 'b1', title: '第一卷', sortIndex: 0),
        Volume(id: 'v2', bookId: 'b1', title: '第二卷', sortIndex: 1),
      ];
      const chapters = [
        Chapter(
          id: 'c1',
          bookId: 'b1',
          volumeId: 'v1',
          title: '第一章 雨起',
          content: '雨落下来。',
          sortIndex: 0,
        ),
        Chapter(
          id: 'c2',
          bookId: 'b1',
          volumeId: 'v1',
          title: '第二章 空章',
          content: '   ',
          sortIndex: 1,
        ),
        Chapter(
          id: 'c3',
          bookId: 'b1',
          volumeId: 'v2',
          title: '第三章 天晴',
          content: '太阳出来。',
          sortIndex: 2,
        ),
      ];

      // 1. TXT（默认跳过空章、含书名简介与缩进）
      final txt = buildBookExportPayload(
        book,
        volumes,
        chapters,
        const BookExportOptions(format: BookExportFormat.txt),
      );
      expect(txt.fileName, '雨夜_纪事.txt');
      expect(txt.stats.chapterCount, 2);
      expect(txt.stats.skippedEmptyChapters, 1);
      expect(txt.stats.volumeCount, 2);
      expect(txt.text, contains('雨夜/纪事'));
      expect(txt.text, contains('作者：林某'));
      expect(txt.text, contains('一段简介。'));
      expect(txt.text, contains('　　雨落下来。'));
      expect(txt.text, isNot(contains('第二章 空章')));

      // 2. Markdown 往返导入一致
      final md = buildBookExportPayload(
        book,
        volumes,
        chapters,
        const BookExportOptions(format: BookExportFormat.markdown),
      );
      expect(md.fileName, '雨夜_纪事.md');
      final parsed = parseNovelText(md.text!, fallbackTitle: '雨夜纪事');
      expect(parsed.chapters.map((c) => c.title), ['第一章 雨起', '第三章 天晴']);

      // 3. 整书分章 Markdown ZIP（按分卷建目录）
      final zip = buildBookExportPayload(
        book,
        volumes,
        chapters,
        const BookExportOptions(
          format: BookExportFormat.splitMarkdownZip,
          includeEmptyChapters: true,
        ),
      );
      expect(zip.fileName, '雨夜_纪事-分章md.zip');
      expect(zip.text, isNull);
      final archive = ZipDecoder().decodeBytes(zip.bytes);
      final names = archive.files.map((f) => f.name).toList();
      expect(names, contains('00_作品简介.md'));
      expect(names, contains('01_第一卷/01_第一章 雨起.md'));
      expect(names, contains('01_第一卷/02_第二章 空章.md'));
      expect(names, contains('02_第二卷/01_第三章 天晴.md'));
      final ch1Entry = archive.findFile('01_第一卷/01_第一章 雨起.md')!;
      expect(utf8.decode(ch1Entry.content as List<int>), contains('雨落下来。'));

      // 4. 单卷分章 TXT ZIP（直接落在根目录，无卷目录）
      final volZip = buildBookExportPayload(
        book,
        volumes,
        chapters,
        const BookExportOptions(
          format: BookExportFormat.splitTxtZip,
          volumeId: 'v2',
          includeBookInfo: false,
          paragraphIndent: false,
        ),
      );
      expect(volZip.fileName, '雨夜_纪事-第二卷-分章txt.zip');
      final volArchive = ZipDecoder().decodeBytes(volZip.bytes);
      expect(volArchive.files.map((f) => f.name), ['01_第三章 天晴.txt']);
      final ch3Text = utf8.decode(volArchive.files.single.content as List<int>);
      expect(ch3Text, contains('太阳出来。'));
      expect(ch3Text, isNot(contains('　　')));
    });
  });

  group('UI 集成：分卷删除与书籍导出', () {
    testWidgets('BookStudioPage 支持移走章节删分卷、删完最后分卷显示引导、并可打开导出弹窗', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final book = await repo.createBook(title: '测试长篇', withFirstChapter: false);
      final v1 = (await repo.workspace(book.id))!.volumes.first;
      final v2 = await repo.createVolume(book.id, title: '第二卷');
      await repo.createChapter(
        bookId: book.id,
        volumeId: v1.id,
        title: '唯一章',
        content: '一点正文',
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
          child: BookStudioPage(bookId: book.id),
        ),
      );
      await tester.pumpAndSettle();

      // 点顶栏导出按钮打开导出弹窗
      await tester.tap(find.byTooltip('导出书籍'));
      await tester.pumpAndSettle();
      expect(find.text('导出书籍'), findsOneWidget);
      expect(find.text('整本书'), findsOneWidget);
      Navigator.of(tester.element(find.text('导出书籍'))).pop();
      await tester.pumpAndSettle();

      // 打开第一卷的「分卷操作」→ 删除这一卷 → 移至第二卷
      await tester.tap(find.byTooltip('分卷操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除这一卷'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅删分卷，章节移至「第二卷」'));
      await tester.pumpAndSettle();

      final afterMove = (await repo.workspace(book.id))!;
      expect(afterMove.volumes.length, 1);
      expect(afterMove.volumes.single.id, v2.id);
      expect(afterMove.chaptersOf(v2.id).map((c) => c.title), ['唯一章']);

      // 删除最后一卷（一并删除）
      await tester.tap(find.byTooltip('分卷操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除这一卷'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      expect(find.text('还没有分卷'), findsOneWidget);
      expect(find.text('新建分卷'), findsOneWidget);
    });

    testWidgets('showBookExportSheet 正确调用文件保存回调并透出文件名与字节', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = FotextSettings(prefs);
      final store = MemoryStore();
      final repo = BookRepo(store: store);
      final book = await repo.createBook(title: '归途', withFirstChapter: false);
      final v1 = (await repo.workspace(book.id))!.volumes.first;
      await repo.createChapter(
        bookId: book.id,
        volumeId: v1.id,
        title: '第一章',
        content: '风雪夜归人。',
      );
      await repo.recomputeBookWords(book.id);
      final ws = (await repo.workspace(book.id))!;

      String? savedName;
      Uint8List? savedBytes;
      late BuildContext hostCtx;

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          settings: settings,
          store: store,
          repo: repo,
          child: Builder(
            builder: (context) {
              hostCtx = context;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final future = showBookExportSheet(
        hostCtx,
        workspace: ws,
        fileSaver: ({
          required String dialogTitle,
          required String fileName,
          required Uint8List bytes,
        }) async {
          savedName = fileName;
          savedBytes = bytes;
          return '/tmp/$fileName';
        },
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('单文件 Markdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导出 .md 文件'));
      await tester.pumpAndSettle();
      await future;

      expect(savedName, '归途.md');
      expect(utf8.decode(savedBytes!), contains('风雪夜归人。'));
    });
  });
}
