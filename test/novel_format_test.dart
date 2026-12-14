import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/novel_format.dart';
import 'package:fotext/data/models.dart';

List<String> titlesOf(ImportedBook book) =>
    book.chapters.map((c) => c.title).toList();

Book sampleBook({String synopsis = '这是一个关于雨夜的故事。'}) =>
    Book(id: 'b1', title: '测试书', author: '某人', synopsis: synopsis);

Volume sampleVolume({
  String id = 'v1',
  String title = '卷一',
  int sortIndex = 0,
}) => Volume(id: id, bookId: 'b1', title: title, sortIndex: sortIndex);

Chapter sampleChapter({
  required String id,
  required String title,
  required String content,
  String volumeId = 'v1',
  int sortIndex = 0,
}) => Chapter(
  id: id,
  bookId: 'b1',
  volumeId: volumeId,
  title: title,
  content: content,
  sortIndex: sortIndex,
);

void main() {
  group('parseNovelText', () {
    test('至少 5 种标题写法都能识别', () {
      const raw = '''
第一章 雨夜
正文一。

第 1 章
正文二。

第十二回 风起
正文三。

# 第四章 归途
正文四。

## 第七节
正文五。

Chapter 12 The End
正文六。

正文 卷三 第十章
正文七。
''';
      final book = parseNovelText(raw, fallbackTitle: '测试书');
      expect(titlesOf(book), <String>[
        '第一章 雨夜',
        '第 1 章',
        '第十二回 风起',
        '第四章 归途',
        '第七节',
        'Chapter 12 The End',
        '正文 卷三 第十章',
      ]);
      expect(book.chapters.length, 7);
      expect(book.chapters[0].content, '正文一。');
      expect(book.chapters[6].content, '正文七。');
      expect(book.title, '测试书');
      expect(book.totalWords, greaterThan(0));
    });

    test('没有标题时整篇一章，标题回退正确', () {
      final book = parseNovelText('　　只有正文的一段。\n\n第二段。', fallbackTitle: '我的书');
      expect(book.chapters.length, 1);
      expect(book.chapters.single.title, '我的书');
      expect(book.title, '我的书');
      expect(book.chapters.single.content, '只有正文的一段。\n\n第二段。');
      expect(book.chapters.single.wordCount, countWords('只有正文的一段。\n\n第二段。'));

      // 没有 fallbackTitle 时用「正文」
      final plain = parseNovelText('随便一段正文。');
      expect(plain.chapters.single.title, '正文');

      // 书名可以从文件名推
      final fromFile = parseNovelText('随便一段正文。', fileName: r'D:\稿件\无名书.txt');
      expect(fromFile.title, '无名书');

      // 空文本 → 没有章节
      expect(parseNovelText('   \n\n  ').chapters, isEmpty);
    });

    test('空章节被丢掉，正文换行保持原样', () {
      const raw =
          '第一章 有内容\r\n第一段。\r\n\r\n第二段。\r\n\r\n第二章 空章\r\n\r\n第三章 又有了\r\n内容。';
      final book = parseNovelText(raw);
      expect(titlesOf(book), <String>['第一章 有内容', '第三章 又有了']);
      expect(book.chapters.first.content, '第一段。\r\n\r\n第二段。');
      expect(book.chapters.last.content, '内容。');
    });
  });

  group('导出与往返', () {
    test('exportMarkdown → parseNovelText 往返章节数与标题一致', () {
      final book = sampleBook();
      final volume = sampleVolume();
      final chapters = <Chapter>[
        sampleChapter(
          id: 'c1',
          title: '第一章 雨夜',
          content: '雨下了一整夜。\n\n他推开门。',
          sortIndex: 0,
        ),
        sampleChapter(id: 'c2', title: '第二章 天亮', content: '天亮了。', sortIndex: 1),
      ];

      final markdown = exportMarkdown(book, <Volume>[volume], chapters);
      expect(markdown.contains('# 卷一'), isTrue);
      expect(markdown.contains('## 第一章 雨夜'), isTrue);

      final parsed = parseNovelText(markdown, fallbackTitle: '测试书');
      expect(parsed.chapters.length, chapters.length);
      expect(titlesOf(parsed), <String>['第一章 雨夜', '第二章 天亮']);
      expect(parsed.chapters.first.content, '雨下了一整夜。\n\n他推开门。');
      expect(parsed.chapters.last.content, '天亮了。');
      expect(parsed.title, '测试书');

      // 不带简介时同样稳定
      final noSynopsis = exportMarkdown(
        book,
        <Volume>[volume],
        chapters,
        includeSynopsis: false,
      );
      final parsed2 = parseNovelText(noSynopsis, fallbackTitle: '测试书');
      expect(titlesOf(parsed2), titlesOf(parsed));
    });

    test('没有卷时章标题照样往返', () {
      final book = sampleBook(synopsis: '');
      final chapters = <Chapter>[
        sampleChapter(id: 'c1', volumeId: '', title: '开头', content: '正文一。'),
        sampleChapter(id: 'c2', volumeId: '', title: '结尾', content: '正文二。'),
      ];
      final markdown = exportMarkdown(book, const <Volume>[], chapters);
      final parsed = parseNovelText(markdown, fallbackTitle: '测试书');
      expect(titlesOf(parsed), <String>['开头', '结尾']);
    });

    test('applyParagraphIndent 加/去缩进幂等', () {
      const source = '第一段。\n\n第二段。\n\n\n第三段。';
      final indented = applyParagraphIndent(source);
      expect(indented, '　　第一段。\n\n　　第二段。\n\n\n　　第三段。');
      expect(applyParagraphIndent(indented), indented);

      final stripped = applyParagraphIndent(indented, indent: false);
      expect(stripped, source);
      expect(applyParagraphIndent(stripped, indent: false), stripped);

      // 本来就带缩进的段落不会变成四个空格
      expect(applyParagraphIndent('　　已经有缩进。'), '　　已经有缩进。');
      // 只有一格的补到两格
      expect(applyParagraphIndent('　一格缩进。'), '　　一格缩进。');
      // 空白行原样
      expect(applyParagraphIndent('甲。\n   \n乙。'), '　　甲。\n   \n　　乙。');
      expect(applyParagraphIndent(''), '');
    });

    test('normalizeIndent 顺手清掉半角缩进', () {
      const raw = '  第一段。\n\t第二段。\n　第三段。\n\n';
      expect(normalizeIndent(raw), '　　第一段。\n　　第二段。\n　　第三段。\n\n');
      expect(normalizeIndent(normalizeIndent(raw)), normalizeIndent(raw));
    });

    test('wrapSelection 三种情形', () {
      // 1) 无选区（光标）：插入一对符号，光标停在中间
      final caret = wrapSelection('天气好', 1, 1, '「', '」');
      expect(caret.text, '天「」气好');
      expect(caret.selectionStart, 2);
      expect(caret.selectionEnd, 2);

      // 2) 有选区：包住选区，选区仍是原来那段文字
      final middle = wrapSelection('他说没事', 1, 3, '「', '」');
      expect(middle.text, '他「说没」事');
      expect(middle.selectionStart, 2);
      expect(middle.selectionEnd, 4);
      expect(
        middle.text.substring(middle.selectionStart, middle.selectionEnd),
        '说没',
      );

      // 3) 选区在末尾
      final tail = wrapSelection('全文结尾', 2, 4, '（', '）');
      expect(tail.text, '全文（结尾）');
      expect(tail.selectionStart, 3);
      expect(tail.selectionEnd, 5);

      // 反选 / 越界也会被夹住
      final reversed = wrapSelection('甲乙丙', 3, 1, '【', '】');
      expect(reversed.text, '甲【乙丙】');
      final clamped = wrapSelection('甲乙丙', 0, 99, '“', '”');
      expect(clamped.text, '“甲乙丙”');
    });

    test('splitParagraphs 处理 CRLF、连续空行、纯空白段', () {
      expect(splitParagraphs('甲\r\n\r\n乙\r\n丙'), <String>['甲', '乙', '丙']);
      expect(splitParagraphs('甲\n\n\n\n乙'), <String>['甲', '乙']);
      expect(splitParagraphs('  甲  \n\t乙\t'), <String>['甲', '乙']);
      expect(splitParagraphs('  \n\t\n '), isEmpty);
      expect(splitParagraphs(''), isEmpty);
      expect(splitParagraphs('单段'), <String>['单段']);
    });

    test('500 章导出：耗时可接受，章数与首末章标题正确', () {
      final book = sampleBook(synopsis: '');
      final volume = sampleVolume();
      final chapters = List<Chapter>.generate(
        500,
        (i) => sampleChapter(
          id: 'c$i',
          title: '第${i + 1}章 标题$i',
          content: '这是第${i + 1}章的正文。\n\n第二段。',
          sortIndex: i,
        ),
        growable: false,
      );

      final watch = Stopwatch()..start();
      final markdown = exportMarkdown(book, <Volume>[volume], chapters);
      final plain = exportPlainText(book, <Volume>[volume], chapters);
      final parsed = parseNovelText(markdown, fallbackTitle: '测试书');
      watch.stop();

      expect(watch.elapsedMilliseconds, lessThan(3000));
      expect(parsed.chapters.length, 500);
      expect(parsed.chapters.first.title, '第1章 标题0');
      expect(parsed.chapters.last.title, '第500章 标题499');
      expect(parsed.chapters.first.content, '这是第1章的正文。\n\n第二段。');
      expect(plain.contains('第二段。'), isTrue);
      expect(plain.contains('　　这是第500章的正文。'), isTrue);
      expect(plain.length, greaterThan(markdown.length ~/ 2));
    });
  });

  group('小工具', () {
    test('cnNumber 常用编号', () {
      expect(cnNumber(0), '零');
      expect(cnNumber(1), '一');
      expect(cnNumber(9), '九');
      expect(cnNumber(10), '十');
      expect(cnNumber(11), '十一');
      expect(cnNumber(12), '十二');
      expect(cnNumber(20), '二十');
      expect(cnNumber(21), '二十一');
      expect(cnNumber(101), '一百零一');
      expect(cnNumber(110), '一百一十');
      expect(cnNumber(111), '一百一十一');
      expect(cnNumber(500), '五百');
      expect(cnNumber(1000), '一千');
      expect(cnNumber(10000), '一万');
      expect(cnNumber(10001), '一万零一');
      expect(cnNumber(12000), '一万二千');
    });

    test('excerpt 在句号处截断', () {
      expect(excerpt(''), '');
      expect(excerpt('短句。'), '短句。');
      final long =
          '他推开门，看见院子里的老槐树还立着，像一整个冬天都没有走。'
          '雨还在下，屋檐的水一串串落下来。他忽然想起很多年前也是这样。';
      final summary = excerpt(long, maxChars: 30);
      expect(summary.runes.length, lessThanOrEqualTo(30));
      expect(summary.endsWith('。'), isTrue);
      expect(long.startsWith(summary), isTrue);

      // 没有句末标点时硬截断 + 省略号
      final runOfOne = List<String>.filled(60, '一').join();
      final noStop = excerpt(runOfOne, maxChars: 10);
      expect(noStop, '${List<String>.filled(10, '一').join()}…');
      expect(excerpt('多行\n\n文本。'), '多行 文本。');
    });

    test('guessChapterTitle 取前 20 字', () {
      expect(guessChapterTitle(''), '未命名');
      expect(guessChapterTitle('　　雨夜来客\n\n后面的正文。'), '雨夜来客');
      final long = guessChapterTitle(List<String>.filled(50, '一').join());
      expect(long.runes.length, 20);
      expect(long, List<String>.filled(20, '一').join());
    });
  });
}
