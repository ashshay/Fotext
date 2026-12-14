import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/text_diff.dart';

/// 把 spans 序列化成一行，便于整体比对（DiffSpan 没有重写 ==，按 kind+text 比）。
String dump(List<DiffSpan> spans) =>
    spans.map((s) => '${s.kind.name}:${s.text}').join(' | ');

/// 相邻同类、空串检查。
void expectCoalesced(List<DiffSpan> spans) {
  for (final span in spans) {
    expect(span.text, isNotEmpty, reason: '合并后不应有空串');
  }
  for (var i = 1; i < spans.length; i++) {
    expect(spans[i].kind, isNot(spans[i - 1].kind), reason: '合并后不应有相邻同类 span');
  }
}

void main() {
  group('wordDiff', () {
    test('完全相同 → 只有 equal，stats 为 0/0，similarity 约 1.0', () {
      const text = '雨下了一整夜，他没有睡。';
      final spans = wordDiff(text, text);
      expect(spans.length, 1);
      expect(spans.single.kind, DiffKind.equal);
      expect(spans.single.isEqual, isTrue);
      expect(spans.single.text, text);
      expect(diffStats(text, text), (added: 0, removed: 0));
      expect(similarity(text, text), closeTo(1.0, 1e-9));

      // 空串边界
      expect(wordDiff('', ''), isEmpty);
      expect(diffStats('', ''), (added: 0, removed: 0));
      expect(similarity('', ''), closeTo(1.0, 1e-9));
    });

    test('纯新增一段 / 纯删除一段，两侧还原原文', () {
      const before = '第一段。';
      const after = '第一段。第二段。';

      final grown = wordDiff(before, after);
      expect(textOfOldSide(grown), before);
      expect(textOfNewSide(grown), after);
      expect(diffStats(before, after), (added: '第二段。'.length, removed: 0));
      expect(grown.any((s) => s.kind == DiffKind.insert), isTrue);
      expect(grown.any((s) => s.kind == DiffKind.delete), isFalse);
      expect(similarity(before, after), inInclusiveRange(0.0, 1.0));

      final shrunk = wordDiff(after, before);
      expect(textOfOldSide(shrunk), after);
      expect(textOfNewSide(shrunk), before);
      expect(diffStats(after, before), (added: 0, removed: '第二段。'.length));
      expect(shrunk.any((s) => s.kind == DiffKind.delete), isTrue);
      expect(shrunk.any((s) => s.kind == DiffKind.insert), isFalse);

      // 完全不沾 → 相似度 0
      expect(similarity('甲乙丙', '丁戊己'), closeTo(0.0, 1e-9));
    });

    test('中文句子里改几个字：insert/delete 拼起来正好是新/旧文本', () {
      const oldText = '他推开门，看见院子里的老槐树还立着。';
      const newText = '他推开门，看见院子里的老槐树已经倒了。';
      final spans = wordDiff(oldText, newText);

      expect(textOfOldSide(spans), oldText);
      expect(textOfNewSide(spans), newText);

      final inserted = spans
          .where((s) => s.kind == DiffKind.insert)
          .map((s) => s.text)
          .join();
      final removed = spans
          .where((s) => s.kind == DiffKind.delete)
          .map((s) => s.text)
          .join();
      final kept = spans
          .where((s) => s.kind == DiffKind.equal)
          .map((s) => s.text)
          .join();
      expect(inserted, '已经倒了');
      expect(removed, '还立着');
      expect(kept, '他推开门，看见院子里的老槐树。');

      // 汉字逐字成 token，标点也独立；句号是公共后缀，不参与增删
      final stats = diffStats(oldText, newText);
      expect(stats.added, 4);
      expect(stats.removed, 3);
      // 公共 token 15 个（前 14 字 + 句号），较长序列 19 个
      expect(similarity(oldText, newText), closeTo(15 / 19, 1e-9));
    });

    test('coalesce 后没有相邻同类、没有空串，且幂等', () {
      const oldText = '第一章：风起。他走了。';
      const newText = '第一章：雨落。她没有走。';
      final raw = wordDiff(oldText, newText);
      final merged = coalesce(raw);

      expectCoalesced(merged);
      expect(textOfOldSide(merged), oldText);
      expect(textOfNewSide(merged), newText);
      expect(dump(coalesce(merged)), dump(merged));

      // 空 span 会被吃掉
      final dirty = <DiffSpan>[
        const DiffSpan(DiffKind.equal, ''),
        const DiffSpan(DiffKind.equal, '甲'),
        const DiffSpan(DiffKind.equal, '乙'),
        const DiffSpan(DiffKind.insert, ''),
        const DiffSpan(DiffKind.insert, '丙'),
        const DiffSpan(DiffKind.delete, '丁'),
        const DiffSpan(DiffKind.delete, '戊'),
      ];
      final cleaned = coalesce(dirty);
      expectCoalesced(cleaned);
      expect(dump(cleaned), 'equal:甲乙 | insert:丙 | delete:丁戊');
    });

    test('超长输入（> 20000 token）走退化分支，2 秒内返回', () {
      String build(int count, String tail) {
        final buffer = StringBuffer();
        for (var i = 0; i < count; i++) {
          buffer.write(String.fromCharCode(0x4E00 + (i % 1500)));
        }
        buffer.write(tail);
        return buffer.toString();
      }

      final oldBig = build(21000, '');
      final newBig = build(21000, '结尾');
      expect(oldBig.length, greaterThan(kDiffTokenLimit));

      final watch = Stopwatch()..start();
      final spans = wordDiff(oldBig, newBig);
      watch.stop();

      expect(watch.elapsedMilliseconds, lessThan(2000));
      // 退化分支：整段删除 + 整段插入
      expect(spans.length, 2);
      expect(spans.first.kind, DiffKind.delete);
      expect(spans.last.kind, DiffKind.insert);
      expect(textOfOldSide(spans), oldBig);
      expect(textOfNewSide(spans), newBig);
      expect(diffStats(oldBig, newBig), (added: 21002, removed: 21000));
    });

    test('段落调换能被 paragraphDiff 识别成一次删 + 一次插', () {
      const oldText = '第一段落。\n\n第二段落。\n\n第三段落。';
      const newText = '第二段落。\n\n第一段落。\n\n第三段落。';
      final spans = coalesce(paragraphDiff(oldText, newText));

      final removed = spans
          .where((s) => s.kind == DiffKind.delete)
          .map((s) => s.text)
          .join();
      final inserted = spans
          .where((s) => s.kind == DiffKind.insert)
          .map((s) => s.text)
          .join();

      expect(removed, isNotEmpty);
      expect(inserted, isNotEmpty);
      // 被移动的那一段在两侧各出现一次，内容完全一致
      expect(removed, inserted);
      expect(removed.contains('段落'), isTrue);
      // 没动过的第三段一定落在公共部分
      expect(
        spans
            .where((s) => s.isEqual)
            .map((s) => s.text)
            .join()
            .contains('第三段落。'),
        isTrue,
      );
      // 还原能力
      expect(textOfOldSide(spans), oldText);
      expect(textOfNewSide(spans), newText);

      // 段序没变时全是 equal
      expect(paragraphDiff(oldText, oldText).single.kind, DiffKind.equal);
    });

    test('diffForReview 与 coalesce(wordDiff(...)) 完全一致', () {
      const cases = <List<String>>[
        ['雨夜。', '雨夜。他推开门。'],
        ['她笑了，然后哭了。', '她哭了，然后笑了。'],
        ['第一段。\n\n第二段。', '第一段。\n\n第二段。\n\n第三段。'],
        ['', '新写的一段。'],
        ['删掉的一整段。', ''],
        ['abc def', 'abc  xyz'],
      ];
      for (final pair in cases) {
        expect(
          dump(diffForReview(pair[0], pair[1])),
          dump(coalesce(wordDiff(pair[0], pair[1]))),
          reason: 'case: ${pair[0]} -> ${pair[1]}',
        );
      }

      // 还原性在合并后依然成立
      const oldText = '清晨的雾还没有散，她提着灯走进院子。';
      const newText = '清晨的雾散尽了，她提着灯走进院子，抬头看天。';
      final review = diffForReview(oldText, newText);
      expect(textOfOldSide(review), oldText);
      expect(textOfNewSide(review), newText);
      expectCoalesced(review);
    });
  });
}
