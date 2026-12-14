import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/context_packer.dart';
import 'package:fotext/data/models.dart';

// ── 固定夹具 ─────────────────────────────────────────────────────

const Book kBook = Book(
  id: 'book-1',
  title: '雨夜长街',
  genre: '悬疑',
  synopsis: '旧城连环失踪案十年之后，刑警沈砚回到雨夜长街。',
  styleNote: '冷峻白描，短句，少形容词。',
  povNote: '第三人称限知，只跟沈砚。',
  worldNote: '旧城终年落雨，警局没有预算修排水。',
);

const Volume kVolume = Volume(
  id: 'vol-1',
  bookId: 'book-1',
  title: '第一卷 · 雨',
  note: '沈砚追查失踪案，在渡口与林雪对峙。',
);

const LoreCard kShen = LoreCard(
  id: 'l-shen',
  bookId: 'book-1',
  kind: LoreKind.character,
  name: '沈砚',
  keywords: '沈队长,老沈',
  summary: '刑警队长，右手有旧伤。',
  detail: '话少，审人时习惯转笔。',
);

const LoreCard kStreet = LoreCard(
  id: 'l-street',
  bookId: 'book-1',
  kind: LoreKind.place,
  name: 'Rain Street',
  keywords: 'Downpour Alley',
  summary: '常年下雨的旧街。',
);

const LoreCard kCity = LoreCard(
  id: 'l-city',
  bookId: 'book-1',
  kind: LoreKind.place,
  name: '旧城',
  alwaysOn: true,
  summary: '永远在下雨的南方小城。',
);

const LoreCard kLin = LoreCard(
  id: 'l-lin',
  bookId: 'book-1',
  kind: LoreKind.character,
  name: '林雪',
  summary: '档案室管理员，记得每一份卷宗。',
  enabled: false,
);

/// 名字与关键词都只有一个字，按规则不该触发。
const LoreCard kInk = LoreCard(
  id: 'l-ink',
  bookId: 'book-1',
  kind: LoreKind.item,
  name: '墨',
  keywords: '墨',
);

Chapter buildChapter({
  required int index,
  String title = '',
  String content = '',
  String summary = '',
  String outline = '',
  int cursorOffset = 0,
}) => Chapter(
  id: 'ch-$index',
  bookId: 'book-1',
  volumeId: 'vol-1',
  title: title.isEmpty ? '第 $index 章' : title,
  content: content,
  sortIndex: index,
  summary: summary,
  outline: outline,
  cursorOffset: cursorOffset,
);

PackRequest buildRequest({
  required List<Chapter> chapters,
  List<LoreCard> lore = const [],
  Chapter? current,
  int? cursorOffset,
  String selection = '',
  List<String> promptCardBodies = const [],
  PackOptions options = const PackOptions(),
}) {
  final target = current ?? chapters.last;
  return PackRequest(
    book: kBook,
    volumes: const <Volume>[kVolume],
    chapters: chapters,
    currentChapter: target,
    lore: lore,
    cursorOffset: cursorOffset ?? target.content.length,
    selection: selection,
    promptCardBodies: promptCardBodies,
    options: options,
  );
}

/// 一套「五层都能出块」的常规数据：两章前情 + 当前章 + 命中一张卡。
List<Chapter> standardChapters() => <Chapter>[
  buildChapter(
    index: 0,
    title: '雨夜的敲门声',
    content: '沈砚在雨里站了两个小时，鞋里全是水。' * 6,
    summary: '沈砚接到匿名电话，赶到长街尽头，只捡到一枚湿透的工牌。',
  ),
  buildChapter(
    index: 1,
    title: '渡口',
    content: '渡口的灯坏了一半，水面黑得像一块布。' * 6,
    summary: '沈砚与林雪在渡口对峙，林雪提到十年前那份没归档的卷宗。',
  ),
  buildChapter(
    index: 2,
    title: '雨夜',
    content: '他把档案袋放在桌上，抽出最上面那张照片。' * 4,
    outline: '沈砚打开档案袋，在照片背面看到「渡口仓库」四个字。',
  ),
];

Iterable<ContextBlockKind> kindsOf(ContextPack pack) =>
    pack.blocks.map((block) => block.kind);

ContextBlock blockOfKind(ContextPack pack, ContextBlockKind kind) =>
    pack.blocks.firstWhere((block) => block.kind == kind);

void main() {
  group('estimateTokens', () {
    test('纯中文一字一 token，量级合理', () {
      expect(estimateTokens('雨夜'), 2);
      final tokens = estimateTokens('雨下了一整夜，街灯把水洼照成一片碎金。');
      expect(tokens, greaterThan(10));
      expect(tokens, lessThan(40));
    });

    test('纯英文约 4 字符一 token', () {
      final tokens = estimateTokens('The rain kept falling all night long');
      expect(tokens, greaterThan(5));
      expect(tokens, lessThan(20));
    });

    test('中英混排与标点都计费', () {
      final mixed = estimateTokens('沈砚 said nothing，雨更大了。');
      expect(mixed, greaterThan(6));
      expect(mixed, lessThan(40));
    });

    test('更长文本不会更少（单调）', () {
      const short = '雨下了一整夜。';
      const long = '雨下了一整夜。他站在屋檐下，烟头亮了一下又灭了，远处有人在喊他的名字。';
      expect(estimateTokens(short), lessThanOrEqualTo(estimateTokens(long)));
      expect(
        estimateTokens('The rain fell.'),
        lessThanOrEqualTo(
          estimateTokens('The rain fell and nobody came back to the street.'),
        ),
      );
      expect(estimateTokens(''), 0);
    });
  });

  group('matchLore', () {
    test('名字命中', () {
      expect(matchLore('沈砚推门进来，抖了抖伞上的水。', const <LoreCard>[kShen]), <LoreCard>[
        kShen,
      ]);
    });

    test('关键词命中', () {
      expect(matchLore('老沈点了根烟，没说话。', const <LoreCard>[kShen]), <LoreCard>[
        kShen,
      ]);
    });

    test('alwaysOn 无条件命中', () {
      expect(matchLore('完全无关的一句话。', const <LoreCard>[kCity]), <LoreCard>[
        kCity,
      ]);
    });

    test('enabled == false 的卡跳过', () {
      expect(matchLore('林雪站在渡口。', const <LoreCard>[kLin]), isEmpty);
    });

    test('excludedIds 排除', () {
      expect(
        matchLore(
          '沈砚推门',
          const <LoreCard>[kShen],
          excludedIds: const <String>{'l-shen'},
        ),
        isEmpty,
      );
    });

    test('英文名字与关键词大小写不敏感', () {
      expect(
        matchLore('walking down RAIN STREET at midnight', const <LoreCard>[
          kStreet,
        ]),
        <LoreCard>[kStreet],
      );
      expect(
        matchLore('拐进 downpour alley', const <LoreCard>[kStreet]),
        <LoreCard>[kStreet],
      );
    });

    test('长度 1 的名字与关键词不触发', () {
      expect(matchLore('他磨了一整夜墨。', const <LoreCard>[kInk]), isEmpty);
    });

    test('保持入参顺序并去重', () {
      const cards = <LoreCard>[kStreet, kShen, kShen];
      final hits = matchLore('Rain Street 尽头，沈砚停下了。', cards);
      expect(hits.map((card) => card.id).toList(), <String>[
        'l-street',
        'l-shen',
      ]);
    });
  });

  group('packContext 五层', () {
    test('bookMeta / lore / summary / anchor / focus 依次出现', () {
      final chapters = standardChapters();
      final pack = packContext(
        buildRequest(chapters: chapters, lore: const <LoreCard>[kShen, kCity]),
      );

      final kinds = kindsOf(pack).toList();
      final order = <ContextBlockKind>[
        ContextBlockKind.bookMeta,
        ContextBlockKind.lore,
        ContextBlockKind.summary,
        ContextBlockKind.anchor,
        ContextBlockKind.focus,
      ];
      var lastIndex = -1;
      for (final kind in order) {
        final index = kinds.indexOf(kind);
        expect(
          index,
          greaterThan(lastIndex),
          reason: '${kind.name} 缺失或顺序不对：$kinds',
        );
        lastIndex = index;
      }

      expect(pack.system.contains('【创作守则】'), isTrue);
      expect(pack.system.contains('第三人称'), isTrue);
      expect(pack.system.contains('## 作品总设定'), isTrue);
      expect(pack.system.contains('## 设定卡·沈砚'), isTrue);
      expect(pack.system.contains('## 上一章末尾（衔接锚点）'), isTrue);
      expect(pack.system.contains('## 写作焦点'), isTrue);
      expect(pack.system.contains('## 当前章细纲'), isTrue);

      // alwaysOn 常驻卡排在命中卡之前
      final alwaysOnIndex = pack.blocks.indexWhere((b) => b.label == '设定卡·旧城');
      final matchedIndex = pack.blocks.indexWhere((b) => b.label == '设定卡·沈砚');
      expect(alwaysOnIndex, greaterThanOrEqualTo(0));
      expect(matchedIndex, greaterThan(alwaysOnIndex));
      expect(pack.hitLore.map((card) => card.id).toList(), <String>[
        'l-city',
        'l-shen',
      ]);

      // 摘要按剧情先后（远 → 近），锚点来自上一章
      expect(pack.usedSummaries.map((c) => c.title).toList(), <String>[
        '雨夜的敲门声',
        '渡口',
      ]);
      expect(pack.anchorText.endsWith('布。'), isTrue);

      // token 明细与总量
      expect(pack.blocks.every((block) => block.tokens > 0), isTrue);
      expect(
        pack.estimatedTokens,
        estimateTokens(pack.system) + estimateTokens(pack.userMessage),
      );
      expect(pack.truncated, isFalse);
      expect(pack.budgetTokens, 6000);
    });

    test('user 消息：技能卡编号在前，续写指令在后', () {
      final chapters = standardChapters();
      final continues = packContext(buildRequest(chapters: chapters));
      expect(continues.userMessage, '请顺着【写作焦点】续写 300-600 字，不要复述前文。');

      final withCards = packContext(
        buildRequest(
          chapters: chapters,
          promptCardBodies: const <String>['多用环境音铺陈。', '不要写内心独白。'],
        ),
      );
      expect(withCards.userMessage.startsWith('【技能卡】'), isTrue);
      expect(withCards.userMessage.contains('1. 多用环境音铺陈。'), isTrue);
      expect(withCards.userMessage.contains('2. 不要写内心独白。'), isTrue);
      expect(
        withCards.userMessage.endsWith('请顺着【写作焦点】续写 300-600 字，不要复述前文。'),
        isTrue,
      );

      final polishing = packContext(
        buildRequest(chapters: chapters, selection: '雨停了，他还在原地。'),
      );
      expect(polishing.userMessage, '请处理【用户选中的段落】');
      expect(polishing.blocks.any((block) => block.label == '用户选中的段落'), isTrue);
      expect(
        polishing.blocks
            .firstWhere((block) => block.label == '用户选中的段落')
            .content,
        '雨停了，他还在原地。',
      );
    });
  });

  group('packContext 预算裁剪', () {
    test('超预算时先砍最远的摘要，focus 永远还在', () {
      final chapters = <Chapter>[
        for (var i = 0; i < 3; i++)
          buildChapter(
            index: i,
            title: '第${i + 1}夜',
            content: '雨落在屋檐上，沈砚把伞收起来。' * 8,
            summary:
                '第 ${i + 1} 夜：沈砚沿着长街往渡口走，在仓库门口遇到林雪，两人交换了十年前那份卷宗的复印件，'
                '线索指向码头七号仓，而档案室的出入记录被人撕掉了整整两页。',
          ),
        buildChapter(
          index: 3,
          title: '雨夜',
          content: '他把档案袋放在桌上，抽出最上面那张照片。' * 4,
          outline: '沈砚打开档案袋，在照片背面看到「渡口仓库」四个字。',
        ),
      ];
      final base = buildRequest(
        chapters: chapters,
        lore: const <LoreCard>[kShen],
      );

      // 先看看不裁剪时的完整形态
      final full = packContext(
        base.copyWith(options: base.options.copyWith(budgetTokens: 1000000)),
      );
      expect(full.truncated, isFalse);
      expect(full.usedSummaries.length, 3);

      // 预算刚好少掉最远那条摘要的量：只该砍它一条，其余全部保留
      final budget =
          full.estimatedTokens - estimateTokens(chapters[0].summary) + 1;

      final trimmed = packContext(
        base.copyWith(options: base.options.copyWith(budgetTokens: budget)),
      );
      expect(trimmed.truncated, isTrue);
      expect(trimmed.estimatedTokens, lessThanOrEqualTo(budget));
      expect(
        trimmed.blocks.any((block) => block.kind == ContextBlockKind.focus),
        isTrue,
      );
      expect(
        trimmed.blocks.any((block) => block.kind == ContextBlockKind.bookMeta),
        isTrue,
      );
      expect(trimmed.usedSummaries.map((c) => c.title).toList(), <String>[
        '第2夜',
        '第3夜',
      ]);
      expect(trimmed.usedSummaries.any((c) => c.title == '第1夜'), isFalse);
      expect(
        trimmed.blocks.any((block) => block.label.startsWith('第 1 章')),
        isFalse,
      );
    });

    test('预算极小：先摘要、再锚点、最后非常驻卡，1/5 层永不砍', () {
      final chapters = standardChapters();
      final base = buildRequest(
        chapters: chapters,
        lore: const <LoreCard>[kShen, kCity],
      );
      final starved = packContext(
        base.copyWith(options: base.options.copyWith(budgetTokens: 1)),
      );

      expect(starved.truncated, isTrue);
      expect(kindsOf(starved), isNot(contains(ContextBlockKind.summary)));
      expect(starved.usedSummaries, isEmpty);
      expect(kindsOf(starved), isNot(contains(ContextBlockKind.anchor)));
      expect(starved.anchorText, isEmpty);
      // 非 alwaysOn 的设定卡被砍，常驻卡留下
      expect(starved.hitLore.map((card) => card.id).toList(), <String>[
        'l-city',
      ]);
      // 第 1 层与第 5 层始终在
      expect(kindsOf(starved), contains(ContextBlockKind.bookMeta));
      expect(kindsOf(starved), contains(ContextBlockKind.focus));
      expect(starved.estimatedTokens, greaterThan(1));
    });
  });

  group('packContext 开关', () {
    test('includeXxx == false 逐条生效', () {
      final chapters = standardChapters();
      final base = buildRequest(
        chapters: chapters,
        lore: const <LoreCard>[kShen, kCity],
      );

      final full = packContext(base);
      expect(kindsOf(full), contains(ContextBlockKind.bookMeta));
      expect(kindsOf(full), contains(ContextBlockKind.lore));
      expect(kindsOf(full), contains(ContextBlockKind.summary));
      expect(kindsOf(full), contains(ContextBlockKind.anchor));
      expect(kindsOf(full), contains(ContextBlockKind.outline));
      expect(
        blockOfKind(full, ContextBlockKind.bookMeta).content.contains('文风基调'),
        isTrue,
      );
      expect(
        blockOfKind(full, ContextBlockKind.bookMeta).content.contains('本卷大纲'),
        isTrue,
      );

      final noMeta = packContext(
        base.copyWith(options: base.options.copyWith(includeBookMeta: false)),
      );
      expect(kindsOf(noMeta), isNot(contains(ContextBlockKind.bookMeta)));

      final noVolume = packContext(
        base.copyWith(
          options: base.options.copyWith(includeVolumeOutline: false),
        ),
      );
      expect(
        blockOfKind(
          noVolume,
          ContextBlockKind.bookMeta,
        ).content.contains('本卷大纲'),
        isFalse,
      );

      final noStyle = packContext(
        base.copyWith(
          options: base.options.copyWith(includeWritingStyle: false),
        ),
      );
      final styleMeta = blockOfKind(noStyle, ContextBlockKind.bookMeta).content;
      expect(styleMeta.contains('文风基调'), isFalse);
      expect(styleMeta.contains('叙事视角'), isFalse);
      expect(styleMeta.contains('世界观'), isTrue);

      final noSummaries = packContext(
        base.copyWith(options: base.options.copyWith(includeSummaries: false)),
      );
      expect(kindsOf(noSummaries), isNot(contains(ContextBlockKind.summary)));
      expect(noSummaries.usedSummaries, isEmpty);

      final noAnchor = packContext(
        base.copyWith(options: base.options.copyWith(includeAnchor: false)),
      );
      expect(kindsOf(noAnchor), isNot(contains(ContextBlockKind.anchor)));
      expect(noAnchor.anchorText, isEmpty);

      final noLore = packContext(
        base.copyWith(options: base.options.copyWith(includeLore: false)),
      );
      expect(kindsOf(noLore), isNot(contains(ContextBlockKind.lore)));
      expect(noLore.hitLore, isEmpty);

      final noOutline = packContext(
        base.copyWith(options: base.options.copyWith(includeOutline: false)),
      );
      expect(kindsOf(noOutline), isNot(contains(ContextBlockKind.outline)));
      expect(kindsOf(noOutline), contains(ContextBlockKind.focus));
    });
  });

  group('packContext 光标与兜底', () {
    test('cursorOffset 负数与超长都被 clamp，不抛', () {
      final chapters = standardChapters();
      final base = buildRequest(chapters: chapters, cursorOffset: -50);

      final negative = packContext(base);
      final negativeFocus = negative.blocks
          .firstWhere((block) => block.label == '写作焦点')
          .content;
      expect(negativeFocus.contains('（尚未落笔，从头写）'), isTrue);
      expect(negativeFocus.contains('（光标已在章末，无后续正文）'), isFalse);

      final overflow = packContext(
        buildRequest(chapters: chapters, cursorOffset: 999999),
      );
      final overflowFocus = overflow.blocks
          .firstWhere((block) => block.label == '写作焦点')
          .content;
      expect(overflowFocus.contains('（光标已在章末，无后续正文）'), isTrue);
      expect(overflow.estimatedTokens, greaterThan(0));

      final exact = packContext(
        buildRequest(chapters: chapters, cursorOffset: 20),
      );
      final exactFocus = exact.blocks
          .firstWhere((block) => block.label == '写作焦点')
          .content;
      expect(exactFocus.contains('（尚未落笔，从头写）'), isFalse);
      expect(exactFocus.contains('（光标已在章末，无后续正文）'), isFalse);
    });

    test('一章摘要都没有时用正文前 120 字兜底', () {
      final longBody = '沈砚推开门，雨声涌进来。' * 20;
      final shortBody = '只有一句。';
      final chapters = <Chapter>[
        buildChapter(index: 0, title: '开门', content: longBody),
        buildChapter(index: 1, title: '一句', content: shortBody),
        buildChapter(index: 2, title: '雨夜', content: '他把档案袋放在桌上。' * 4),
      ];
      final pack = packContext(buildRequest(chapters: chapters));

      expect(pack.usedSummaries.length, 2);
      final summaryBlocks = pack.blocks
          .where((block) => block.kind == ContextBlockKind.summary)
          .toList();
      expect(summaryBlocks.length, 2);
      expect(summaryBlocks.first.content.length, lessThanOrEqualTo(120));
      expect(longBody.startsWith(summaryBlocks.first.content), isTrue);
      expect(summaryBlocks.last.content, shortBody);

      // maxSummaries 只留最近的两条
      final capped = packContext(
        buildRequest(
          chapters: chapters,
          options: const PackOptions(maxSummaries: 1),
        ),
      );
      expect(capped.usedSummaries.length, 1);
      expect(capped.usedSummaries.single.title, '一句');
    });
  });

  group('packContext 规模', () {
    test('500 章 + 200 张设定卡在 300ms 内返回', () {
      final chapters = <Chapter>[
        for (var i = 0; i < 500; i++)
          buildChapter(
            index: i,
            title: '第 $i 章',
            content: '雨落在旧城的屋檐上，沈砚把伞收起来，听见远处有人在喊他的名字。' * 4,
            summary: '第 $i 章：沈砚在雨里追一条线索，线索最后指向渡口仓库。',
          ),
      ];
      final lore = <LoreCard>[
        for (var i = 0; i < 200; i++)
          LoreCard(
            id: 'l-$i',
            bookId: 'book-1',
            kind: LoreKind.character,
            name: '配角$i',
            keywords: '关键词$i,别名$i',
            summary: '第 $i 号配角。',
            detail: '习惯性动作与人际关系' * 10,
            alwaysOn: i % 50 == 0,
          ),
      ];
      final current = chapters.last.copyWith(
        outline: '沈砚遇见关键词7、关键词42，还听见配角13的名字。',
      );
      final request = buildRequest(
        chapters: chapters,
        lore: lore,
        current: current,
        cursorOffset: current.content.length,
      );

      packContext(request); // 预热，别把 JIT 冷启动算进断言
      final stopwatch = Stopwatch()..start();
      final pack = packContext(request);
      stopwatch.stop();

      expect(pack.blocks, isNotEmpty);
      expect(pack.hitLore.length, greaterThanOrEqualTo(3));
      expect(
        stopwatch.elapsedMilliseconds,
        lessThan(300),
        reason: '实际耗时 ${stopwatch.elapsedMilliseconds}ms',
      );
    });
  });
}
