import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/chapter_ai_helper.dart';
import 'package:fotext/core/context_packer.dart';
import 'package:fotext/data/models.dart';

void main() {
  const book = Book(
    id: 'b-1',
    title: '雨夜长街',
    genre: '悬疑',
    styleNote: '冷峻白描，短句。',
  );
  const volume = Volume(id: 'v-1', bookId: 'b-1', title: '第一卷');

  group('章节编号前缀与标题格式化', () {
    test('提取与剥离中英文编号前缀', () {
      expect(extractChapterNumberPrefix('第一章'), '第一章');
      expect(stripChapterNumberPrefix('第一章'), '');

      expect(extractChapterNumberPrefix('第一章 雨夜敲门'), '第一章');
      expect(stripChapterNumberPrefix('第一章 雨夜敲门'), '雨夜敲门');

      expect(extractChapterNumberPrefix('第12章 · 渡口对峙'), '第12章');
      expect(stripChapterNumberPrefix('第12章 · 渡口对峙'), '渡口对峙');

      expect(extractChapterNumberPrefix('第 3 回：风起'), '第3回');
      expect(stripChapterNumberPrefix('第 3 回：风起'), '风起');

      expect(extractChapterNumberPrefix('Chapter 4 Midnight'), 'Chapter 4');
      expect(stripChapterNumberPrefix('Chapter 4 Midnight'), 'Midnight');

      expect(extractChapterNumberPrefix('雨夜长街'), '');
      expect(stripChapterNumberPrefix('雨夜长街'), '雨夜长街');
    });

    test('formatChapterTitle 清洗引号/Markdown/序号且不重复拼接前缀', () {
      expect(
        formatChapterTitle('1. **《雨夜来信》**', prefix: '第一章'),
        '第一章 雨夜来信',
      );
      expect(
        formatChapterTitle('2、第一章 渡口七号仓', prefix: '第一章'),
        '第一章 渡口七号仓',
      );
      expect(
        formatChapterTitle('- 「湿透的工牌」'),
        '湿透的工牌',
      );
    });
  });

  group('parseTitleCandidates', () {
    test('剥离 think 思维链、寒暄与破折号说明并去重', () {
      const raw = '''
<think>
这章核心是沈砚在雨夜拿到染血工牌，并查到渡口仓库。
</think>
以下是为您生成的5个章节标题：
1. 《雨夜工牌》 —— 点明关键物证
2. **七号仓来电**
3. 第一章 渡口暗影
4. 雨夜工牌
5. 「失踪的卷宗」
''';
      final list = parseTitleCandidates(raw);
      expect(list, const ['雨夜工牌', '七号仓来电', '第一章 渡口暗影', '失踪的卷宗']);
      expect(
        list.map((t) => formatChapterTitle(t, prefix: '第二章')).toList(),
        const ['第二章 雨夜工牌', '第二章 七号仓来电', '第二章 渡口暗影', '第二章 失踪的卷宗'],
      );
    });
  });

  group('提示词组装', () {
    test('buildChapterTitleRequest 携带章节信息、梗概与风格偏好', () {
      const ch = Chapter(
        id: 'c-1',
        bookId: 'b-1',
        volumeId: 'v-1',
        title: '第一章',
        content: '雨一直下，沈砚在渡口捡起了一枚工牌。',
        summary: '沈砚冒雨追查线索，拾获关键工牌。',
      );
      final req = buildChapterTitleRequest(
        book: book,
        chapter: ch,
        styleHint: '四字悬疑',
        count: 5,
      );
      expect(req.system, contains('5 个'));
      expect(req.userMessage, contains('《雨夜长街》'));
      expect(req.userMessage, contains('拾获关键工牌'));
      expect(req.userMessage, contains('四字悬疑'));
    });

    test('buildChapterSummaryRequest 面向下一章续写并控制字数', () {
      const ch = Chapter(
        id: 'c-2',
        bookId: 'b-1',
        volumeId: 'v-1',
        title: '第二章 渡口',
        content: '沈砚推开七号仓的铁门，看见林雪站在积水里。',
      );
      final req = buildChapterSummaryRequest(
        book: book,
        chapter: ch,
        previousChapterSummary: '沈砚在长街捡到工牌。',
        requirement: '突出两人对峙细节',
        targetWords: 200,
      );
      expect(req.system, contains('下一章'));
      expect(req.userMessage, contains('沈砚在长街捡到工牌'));
      expect(req.userMessage, contains('突出两人对峙细节'));
      expect(req.userMessage, contains('200 字'));
    });

    test('超长正文 excerptChapterForEdit 保留首尾并压缩中段', () {
      final longText = '${'开篇甲' * 1200}${'中段乙' * 2000}${'结尾丙' * 800}';
      final excerpted = excerptChapterForEdit(
        longText,
        headChars: 100,
        tailChars: 80,
      );
      expect(excerpted, contains('开篇甲'));
      expect(excerpted, contains('中段略'));
      expect(excerpted, contains('结尾丙'));
      expect(excerpted.length, lessThan(longText.length));
    });
  });

  group('空新章承接上一章梗概续写', () {
    test('空白下一章自动带入上一章梗概并触发其提及的设定卡', () {
      const shenCard = LoreCard(
        id: 'l-shen',
        bookId: 'b-1',
        kind: LoreKind.character,
        name: '沈砚',
        summary: '刑警队长',
      );
      const ch1 = Chapter(
        id: 'c-1',
        bookId: 'b-1',
        volumeId: 'v-1',
        title: '第一章 雨夜工牌',
        sortIndex: 0,
        content: '雨夜里警笛远去。',
        summary: '沈砚在长街尽头捡到湿透的工牌，决定天亮后去渡口七号仓。',
      );
      const ch2 = Chapter(
        id: 'c-2',
        bookId: 'b-1',
        volumeId: 'v-1',
        title: '第二章',
        sortIndex: 1,
        content: '',
      );
      final pack = packContext(
        PackRequest(
          book: book,
          volumes: const [volume],
          chapters: const [ch1, ch2],
          currentChapter: ch2,
          lore: const [shenCard],
          cursorOffset: 0,
        ),
      );
      expect(pack.usedSummaries.map((c) => c.id), const ['c-1']);
      expect(pack.system, contains('沈砚在长街尽头捡到湿透的工牌'));
      expect(pack.hitLore.map((c) => c.id), const ['l-shen']);
    });

    test('空白新章预填本章梗概时作为当前章写作指引带入', () {
      const ch1 = Chapter(
        id: 'c-1',
        bookId: 'b-1',
        volumeId: 'v-1',
        title: '第一章',
        sortIndex: 0,
        content: '',
        summary: '林雪在档案室发现缺失的两页出入记录。',
      );
      final pack = packContext(
        PackRequest(
          book: book,
          volumes: const [volume],
          chapters: const [ch1],
          currentChapter: ch1,
          lore: const [],
          cursorOffset: 0,
        ),
      );
      expect(
        pack.blocks.any(
          (b) => b.label == '当前章梗概' && b.kind == ContextBlockKind.outline,
        ),
        isTrue,
      );
      expect(pack.system, contains('缺失的两页出入记录'));
    });
  });
}
