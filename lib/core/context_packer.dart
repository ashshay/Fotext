/// 长篇记忆与上下文拼装。
///
/// 写作 App 写长了最容易出的两种事故：AI 失忆（忘了十几章前发生过什么）
/// 与吃书（人物性格、地名、伤在左手还是右手前后不一）。这里用五层上下文
/// 把「不该忘的东西」压进 system：
///
/// 1. 作品总设定（书名 / 类型 / 文风 / 视角 / 世界观 / 简介 / 本卷大纲）
/// 2. 设定卡（关键词命中的 + alwaysOn 常驻的）
/// 3. 滚动剧情记忆链（当前章之前的摘要，就近优先）
/// 4. 衔接锚点（上一章末尾原文，保证语感与场景接得上）
/// 5. 写作焦点（当前章细纲 + 光标前正文 + 光标后正文 + 选中段落）
///
/// 再叠一条创作守则，并用 token 预算从最不关键的部分开始裁剪。
/// 整模块纯函数、不碰 IO，方便单测与在工作 isolate 里跑。
library;

import 'dart:math' as math;

import '../data/models.dart';
import '../data/st_models.dart';
import 'st/world_info_engine.dart';

/// 作品总设定里简介最多带多少字。
const int _synopsisChars = 200;

/// 设定卡细节最多带多少字。
const int _loreDetailChars = 200;

/// 某章没有摘要时，用正文前多少字兜底。
const int _summaryFallbackChars = 120;

/// 写作焦点里光标前带多少字。
const int _cursorBeforeChars = 1500;

/// 写作焦点里光标后带多少字。
const int _cursorAfterChars = 300;

/// 关键词扫描时，光标后额外扫多少字（润色选中段落时命名也会出现在后方）。
const int _scanAfterChars = 300;

/// 长篇写作内置默认创作守则（用户未自定义系统提示词时生效）。
const String defaultWritingSystemPrompt =
    '1. 只用第三人称复述事实：客观写发生过什么，不写“我”的内心独白，不替角色抒情。\n'
    '2. 不替作者决定情节：不新增大转折、不开新线索、不让重要人物退场或死亡，除非作者明确要求。\n'
    '3. 与下方作品总设定、设定卡严格一致：人物称呼、性格、能力边界、地名与时间线都不得漂移。\n'
    '4. 发现与前情摘要、衔接锚点或设定卡矛盾时，先指出矛盾点，再给出建议写法，不要擅自改写前文。';

/// 用户能临时勾掉哪几块（透明上下文预览胶囊里手动剔除）。
class PackOptions {
  const PackOptions({
    this.includeBookMeta = true,
    this.includeVolumeOutline = true,
    this.includeSummaries = true,
    this.includeAnchor = true,
    this.includeLore = true,
    this.includeOutline = true,
    this.includeWritingStyle = true,
    this.budgetTokens = 6000,
    this.loreScanWindow = 2000,
    this.anchorChars = 800,
    this.tailAnchorParagraphs,
    this.anchorInUserMessage = false,
    this.maxSummaries = 30,
    this.excludedLoreIds = const {},
    this.systemPromptOverride = '',
  });

  /// 第 1 层：作品总设定。
  final bool includeBookMeta;

  /// 第 1 层里的本卷大纲（`Volume.note`）。
  final bool includeVolumeOutline;

  /// 第 3 层：滚动剧情记忆链。
  final bool includeSummaries;

  /// 第 4 层：上一章末尾衔接锚点。
  final bool includeAnchor;

  /// 第 2 层：设定卡。
  final bool includeLore;

  /// 第 5 层里的当前章细纲。
  final bool includeOutline;

  /// 第 1 层里的文风基调与叙事视角（写作风格）。
  final bool includeWritingStyle;

  /// 全量 token 预算，超了就裁。
  final int budgetTokens;

  /// 关键词扫描窗口：光标前最多扫多少字。
  final int loreScanWindow;

  /// 衔接锚点带上一章末尾多少字（当 [tailAnchorParagraphs] 为 null 时生效）。
  final int anchorChars;

  /// 当非空且 > 0 时，改为按上一章末尾自然段数提取衔接锚点（1–20）。
  final int? tailAnchorParagraphs;

  /// 为 true 时把衔接锚点移入当轮 `userMessage` 而不写入 `system`，避免破坏稳定前缀缓存。
  final bool anchorInUserMessage;

  /// 最多带多少章前情摘要。
  final int maxSummaries;

  /// 用户在预览里手动剔除的设定卡。
  final Set<String> excludedLoreIds;

  /// 用户自定义的系统提示词（留空则走 [defaultWritingSystemPrompt]）。
  final String systemPromptOverride;

  PackOptions copyWith({
    bool? includeBookMeta,
    bool? includeVolumeOutline,
    bool? includeSummaries,
    bool? includeAnchor,
    bool? includeLore,
    bool? includeOutline,
    bool? includeWritingStyle,
    int? budgetTokens,
    int? loreScanWindow,
    int? anchorChars,
    int? tailAnchorParagraphs,
    bool? anchorInUserMessage,
    int? maxSummaries,
    Set<String>? excludedLoreIds,
    String? systemPromptOverride,
  }) => PackOptions(
    includeBookMeta: includeBookMeta ?? this.includeBookMeta,
    includeVolumeOutline: includeVolumeOutline ?? this.includeVolumeOutline,
    includeSummaries: includeSummaries ?? this.includeSummaries,
    includeAnchor: includeAnchor ?? this.includeAnchor,
    includeLore: includeLore ?? this.includeLore,
    includeOutline: includeOutline ?? this.includeOutline,
    includeWritingStyle: includeWritingStyle ?? this.includeWritingStyle,
    budgetTokens: budgetTokens ?? this.budgetTokens,
    loreScanWindow: loreScanWindow ?? this.loreScanWindow,
    anchorChars: anchorChars ?? this.anchorChars,
    tailAnchorParagraphs: tailAnchorParagraphs ?? this.tailAnchorParagraphs,
    anchorInUserMessage: anchorInUserMessage ?? this.anchorInUserMessage,
    maxSummaries: maxSummaries ?? this.maxSummaries,
    excludedLoreIds: excludedLoreIds ?? this.excludedLoreIds,
    systemPromptOverride: systemPromptOverride ?? this.systemPromptOverride,
  );
}

/// 一次拼装请求。所有数据都由调用方从 repo 取好，这里只做纯计算。
class PackRequest {
  const PackRequest({
    required this.book,
    required this.volumes,
    required this.chapters,
    required this.currentChapter,
    required this.lore,
    required this.cursorOffset,
    this.selection = '',
    this.promptCardBodies = const [],
    this.stLoreEntries = const [],
    this.instructionOverride = '',
    this.options = const PackOptions(),
  });

  final Book book;

  /// 全书分卷，按任意顺序传都行，按 `sortIndex` 自己找当前卷。
  final List<Volume> volumes;

  /// 全书章节，理论上应按 `sortIndex` 升序；乱序也能用（内部会稳定排序）。
  final List<Chapter> chapters;

  final Chapter currentChapter;
  final List<LoreCard> lore;

  /// 光标字符偏移；越界会被 clamp，不会抛。
  final int cursorOffset;

  /// 用户在正文里选中的段落（润色场景），空串表示续写。
  final String selection;

  /// 用户在工坊里挑的技能卡正文，按顺序进 user 消息。
  final List<String> promptCardBodies;

  /// 可选挂载的 SillyTavern 全局世界书条目（支持次关键词逻辑、正则与递归扫描）。
  final List<StLoreEntry> stLoreEntries;

  /// 可选覆写 user 消息末尾的创作指令（纯 AI 写作自定义字数与要求时避免与默认 300-600 字冲突）。
  final String instructionOverride;

  final PackOptions options;

  PackRequest copyWith({
    Book? book,
    List<Volume>? volumes,
    List<Chapter>? chapters,
    Chapter? currentChapter,
    List<LoreCard>? lore,
    int? cursorOffset,
    String? selection,
    List<String>? promptCardBodies,
    List<StLoreEntry>? stLoreEntries,
    String? instructionOverride,
    PackOptions? options,
  }) => PackRequest(
    book: book ?? this.book,
    volumes: volumes ?? this.volumes,
    chapters: chapters ?? this.chapters,
    currentChapter: currentChapter ?? this.currentChapter,
    lore: lore ?? this.lore,
    cursorOffset: cursorOffset ?? this.cursorOffset,
    selection: selection ?? this.selection,
    promptCardBodies: promptCardBodies ?? this.promptCardBodies,
    stLoreEntries: stLoreEntries ?? this.stLoreEntries,
    instructionOverride: instructionOverride ?? this.instructionOverride,
    options: options ?? this.options,
  );
}

/// 上下文里的一块。UI 的「上下文 6.4k · 命中 4 张设定卡」弹窗逐条列它。
class ContextBlock {
  const ContextBlock({
    required this.label,
    required this.content,
    this.tokens = 0,
    this.kind = ContextBlockKind.other,
  });

  /// 中文标签，UI 直接显示，例如「作品总设定」「设定卡·沈砚」。
  final String label;
  final String content;
  final int tokens;
  final ContextBlockKind kind;
}

/// 块属于哪一层，UI 用它做分组与配色。
enum ContextBlockKind {
  bookMeta,
  volumeOutline,
  summary,
  anchor,
  lore,
  outline,
  focus,
  style,
  instruction,
  other,
}

/// 拼装结果。
class ContextPack {
  const ContextPack({
    required this.system,
    required this.userMessage,
    required this.blocks,
    required this.hitLore,
    required this.usedSummaries,
    required this.estimatedTokens,
    required this.budgetTokens,
    required this.truncated,
    required this.anchorText,
  });

  /// 拼好的 system 提示（创作守则 + 五层）。
  final String system;

  /// 拼好的 user 消息（技能卡 + 指令）。
  final String userMessage;

  /// 逐块明细，顺序与 system 里出现的一致（末尾是 user 消息的指令块）。
  final List<ContextBlock> blocks;

  /// 本次真正带进 prompt 的设定卡（预算裁剪后被砍掉的不算）。
  final List<LoreCard> hitLore;

  /// 本次带上的前情摘要章节，按剧情先后（远 → 近）。
  final List<Chapter> usedSummaries;

  /// 全量估算（system + userMessage）。
  final int estimatedTokens;
  final int budgetTokens;

  /// 是否因为预算裁剪过。
  final bool truncated;

  /// 上一章末尾衔接锚点。
  final String anchorText;
}

/// 粗估 token：中文按 1 字 ≈ 1 token，英文按 4 字符 ≈ 1 token，标点按 1 token。
///
/// 空白（空格、换行、全角空格）不计。这是给预算裁剪用的廉价估算，
/// 不追求与具体模型的 tokenizer 一致，只要求单调：更长的文本不会更少。
int estimateTokens(String text) {
  if (text.isEmpty) return 0;
  var tokens = 0.0;
  var latinChars = 0;
  for (final rune in text.runes) {
    if (_isSpace(rune)) continue;
    if (_isWideRune(rune)) {
      tokens += 1;
      continue;
    }
    if (_isLatinRune(rune)) {
      latinChars++;
      continue;
    }
    tokens += 1;
  }
  tokens += latinChars / 4;
  return tokens.ceil();
}

/// 关键词触发：从 [scanText] 里扫设定卡的名字与关键词。
///
/// 规则：
/// * 名字或任一关键词（长度 ≥ 2）作为子串出现在 [scanText] 里即命中；
/// * `alwaysOn` 的卡无条件命中；
/// * `enabled == false` 的卡跳过；
/// * 被 [excludedIds] 排除的跳过；
/// * 大小写不敏感（英文名字 / 关键词）；
/// * 返回保持入参顺序，同 id 去重。
List<LoreCard> matchLore(
  String scanText,
  List<LoreCard> cards, {
  Set<String> excludedIds = const {},
}) {
  final haystack = scanText.toLowerCase();
  final hits = <LoreCard>[];
  final seenIds = <String>{};
  for (final card in cards) {
    if (!card.enabled) continue;
    if (excludedIds.contains(card.id)) continue;
    if (!seenIds.add(card.id)) continue;
    if (card.alwaysOn) {
      hits.add(card);
      continue;
    }
    if (_cardHits(haystack, card)) hits.add(card);
  }
  return hits;
}

/// 拼装上下文（纯函数，不碰 IO）。
ContextPack packContext(PackRequest request) {
  final options = request.options;
  final book = request.book;
  final chapter = request.currentChapter;

  final ordered = _orderChapters(request.chapters);
  final position = _currentPosition(ordered, chapter);
  final before = <Chapter>[for (var i = 0; i < position; i++) ordered[i]];

  final cursor = _clampCursor(chapter.content, request.cursorOffset);
  final selection = request.selection.trim();

  // ── 第 2 层：设定卡 ─────────────────────────────────────────────
  final prevSummary = (options.includeSummaries && before.isNotEmpty)
      ? before.last.summary.trim()
      : '';
  final scanText = _buildScanText(
    chapter,
    cursor,
    request.selection,
    options.loreScanWindow,
    previousSummary: prevSummary,
  );
  final matched = options.includeLore
      ? matchLore(scanText, request.lore, excludedIds: options.excludedLoreIds)
      : const <LoreCard>[];

  final head = <_Block>[];
  if (options.includeBookMeta) {
    head.add(
      _Block(
        '作品总设定',
        _bookMetaBody(book, request, options),
        ContextBlockKind.bookMeta,
      ),
    );
  }

  final alwaysOnLore = <_Block>[];
  final normalLore = <_Block>[];
  for (final card in matched) {
    final block = _Block(
      '设定卡·${card.name}',
      _loreBody(card),
      ContextBlockKind.lore,
      card: card,
    );
    if (card.alwaysOn) {
      alwaysOnLore.add(block);
    } else {
      normalLore.add(block);
    }
  }

  // 可选挂载的 SillyTavern 全局世界书条目（次关键词逻辑 / 正则 / 递归）
  if (options.includeLore && request.stLoreEntries.isNotEmpty) {
    final wi = WorldInfoEngine.evaluate(
      WorldInfoRequest(
        entries: request.stLoreEntries,
        recentMessages: [scanText],
        globalScanDepth: 1,
        tokenBudget: math.max(512, options.budgetTokens ~/ 3),
        recursiveScanning: true,
        maxRecursionSteps: 3,
      ),
    );
    for (final hit in wi.activated) {
      final label = hit.entry.name.trim().isEmpty
          ? '世界书·#${hit.entry.uid}'
          : '世界书·${hit.entry.name.trim()}';
      final block = _Block(label, hit.renderedContent, ContextBlockKind.lore);
      if (hit.entry.constant) {
        alwaysOnLore.add(block);
      } else {
        normalLore.add(block);
      }
    }
  }

  // ── 第 3 层：滚动剧情记忆链（就近优先，渲染时按剧情先后） ────────
  final summaryPairs = <_SummaryEntry>[];
  if (options.includeSummaries && options.maxSummaries > 0) {
    for (var i = before.length - 1; i >= 0; i--) {
      if (summaryPairs.length >= options.maxSummaries) break;
      final entry = _summaryEntry(before[i], i + 1);
      if (entry != null) summaryPairs.add(entry);
    }
  }

  // ── 第 4 层：衔接锚点 ───────────────────────────────────────────
  var anchorText = '';
  _Block? anchorBlock;
  if (options.includeAnchor && before.isNotEmpty) {
    final paraCount = options.tailAnchorParagraphs;
    if (paraCount != null) {
      anchorText = paraCount <= 0
          ? ''
          : _tailParagraphs(before.last.content, paraCount).trim();
    } else {
      anchorText = _tailChars(before.last.content, options.anchorChars).trim();
    }
    if (anchorText.isNotEmpty) {
      anchorBlock = _Block('上一章末尾（衔接锚点）', anchorText, ContextBlockKind.anchor);
    }
  }

  // ── 第 5 层：写作焦点（永远不裁） ───────────────────────────────
  final focusBlocks = <_Block>[];
  if (options.includeOutline && chapter.outline.trim().isNotEmpty) {
    focusBlocks.add(
      _Block('当前章细纲', chapter.outline.trim(), ContextBlockKind.outline),
    );
  } else if (options.includeOutline &&
      chapter.content.trim().isEmpty &&
      chapter.summary.trim().isNotEmpty) {
    focusBlocks.add(
      _Block('当前章梗概', chapter.summary.trim(), ContextBlockKind.outline),
    );
  }
  final beforeText = _tailChars(
    _slice(chapter.content, 0, cursor),
    _cursorBeforeChars,
  );
  final afterText = _headChars(
    _slice(chapter.content, cursor, chapter.content.length),
    _cursorAfterChars,
  );
  focusBlocks.add(
    _Block('写作焦点', _focusBody(beforeText, afterText), ContextBlockKind.focus),
  );
  if (selection.isNotEmpty) {
    focusBlocks.add(_Block('用户选中的段落', selection, ContextBlockKind.focus));
  }

  // ── user 消息：技能卡 + 指令（不参与裁剪） ──────────────────────
  final cards = <String>[
    for (final body in request.promptCardBodies)
      if (body.trim().isNotEmpty) body.trim(),
  ];
  final customInstruction = request.instructionOverride.trim();
  final instruction = customInstruction.isNotEmpty
      ? customInstruction
      : selection.isEmpty
      ? '请顺着【写作焦点】续写 300-600 字，不要复述前文。'
      : '请处理【用户选中的段落】';
  String buildUserMessage() => _assembleUserMessage(
    cards,
    instruction,
    tailAnchor: options.anchorInUserMessage ? anchorBlock?.content : null,
  );
  final tail = <_Block>[
    for (var i = 0; i < cards.length; i++)
      _Block('技能卡 ${i + 1}', cards[i], ContextBlockKind.instruction),
    _Block('创作指令', instruction, ContextBlockKind.instruction),
  ];

  List<_Block> systemBlocks() => <_Block>[
    ...head,
    ...alwaysOnLore,
    ...normalLore,
    for (final entry in summaryPairs.reversed) entry.block,
    if (!options.anchorInUserMessage) ?anchorBlock,
    ...focusBlocks,
  ];

  List<_Block> allBlocks() => <_Block>[
    ...systemBlocks(),
    if (options.anchorInUserMessage) ?anchorBlock,
    ...tail,
  ];

  // ── 预算裁剪：最便宜的先砍 ─────────────────────────────────────
  // 顺序固定为「第 3 层最远的摘要 → 第 4 层锚点 → 第 2 层非 alwaysOn 设定卡」，
  // 每次只砍一块并重算；第 1 层和第 5 层永不参与。
  var truncated = false;
  var system = _assembleSystem(
    book,
    systemBlocks(),
    systemPromptOverride: options.systemPromptOverride,
  );
  var userMessage = buildUserMessage();
  var total = estimateTokens(system) + estimateTokens(userMessage);
  while (total > options.budgetTokens) {
    if (summaryPairs.isNotEmpty) {
      summaryPairs.removeLast(); // 列表是「近 → 远」，末尾即最远的一条
    } else if (anchorBlock != null) {
      anchorBlock = null;
    } else if (normalLore.isNotEmpty) {
      normalLore.removeLast();
    } else {
      break; // 已无可砍，第 1 / 5 层撑住的底价就这样
    }
    truncated = true;
    system = _assembleSystem(
      book,
      systemBlocks(),
      systemPromptOverride: options.systemPromptOverride,
    );
    userMessage = buildUserMessage();
    total = estimateTokens(system) + estimateTokens(userMessage);
  }

  final blocks = <ContextBlock>[
    for (final block in allBlocks())
      ContextBlock(
        label: block.label,
        content: block.content,
        tokens: estimateTokens(block.content),
        kind: block.kind,
      ),
  ];

  return ContextPack(
    system: system,
    userMessage: userMessage,
    blocks: blocks,
    hitLore: <LoreCard>[
      for (final block in <_Block>[...alwaysOnLore, ...normalLore]) ?block.card,
    ],
    usedSummaries: <Chapter>[
      for (final entry in summaryPairs.reversed) entry.chapter,
    ],
    estimatedTokens: total,
    budgetTokens: options.budgetTokens,
    truncated: truncated,
    anchorText: anchorBlock == null ? '' : anchorText,
  );
}

// ── 内部实现 ─────────────────────────────────────────────────────

/// 内部可变块：拼装期间会被裁掉，最后才转成 [ContextBlock]。
class _Block {
  _Block(this.label, this.content, this.kind, {this.card});

  final String label;
  final String content;
  final ContextBlockKind kind;

  /// 设定卡块对应的那张卡，其它块为 null。
  final LoreCard? card;
}

/// 一条前情摘要：章节 + 已渲染好的块。
class _SummaryEntry {
  _SummaryEntry(this.chapter, this.block);

  final Chapter chapter;
  final _Block block;
}

bool _cardHits(String haystack, LoreCard card) {
  if (haystack.isEmpty) return false;
  final name = card.name.trim();
  if (name.length >= 2 && haystack.contains(name.toLowerCase())) return true;
  for (final keyword in card.keywordList) {
    if (keyword.length < 2) continue;
    if (haystack.contains(keyword.toLowerCase())) return true;
  }
  return false;
}

/// 关键词扫描文本：本章细纲 + 选中段落 + 光标前 [window] 字 + 光标后少量。
///
/// 若当前章尚未落笔且没写细纲，则顺带扫描上一章梗概与本章梗概，确保刚开新章
/// 点续写时，上一章涉及的人物/地点设定卡也能自动命中挂载。
String _buildScanText(
  Chapter chapter,
  int cursor,
  String selection,
  int window, {
  String previousSummary = '',
}) {
  final buffer = StringBuffer();
  if (chapter.outline.trim().isNotEmpty) buffer.writeln(chapter.outline);
  if (chapter.content.trim().isEmpty && chapter.outline.trim().isEmpty) {
    if (previousSummary.isNotEmpty) buffer.writeln(previousSummary);
    if (chapter.summary.trim().isNotEmpty) buffer.writeln(chapter.summary);
  }
  if (selection.trim().isNotEmpty) buffer.writeln(selection);
  final span = window < 0 ? 0 : window;
  final start = math.max(0, cursor - span);
  buffer.write(_slice(chapter.content, start, cursor));
  buffer.write(
    _slice(
      chapter.content,
      cursor,
      math.min(chapter.content.length, cursor + _scanAfterChars),
    ),
  );
  return buffer.toString();
}

/// 第 1 层：作品总设定。
String _bookMetaBody(Book book, PackRequest request, PackOptions options) {
  final lines = <String>[];
  if (book.title.trim().isNotEmpty) lines.add('书名：${book.title.trim()}');
  if (book.genre.trim().isNotEmpty) lines.add('类型：${book.genre.trim()}');
  if (options.includeWritingStyle && book.styleNote.trim().isNotEmpty) {
    lines.add('文风基调：${book.styleNote.trim()}');
  }
  if (options.includeWritingStyle && book.povNote.trim().isNotEmpty) {
    lines.add('叙事视角：${book.povNote.trim()}');
  }
  if (book.worldNote.trim().isNotEmpty) {
    lines.add('世界观：${book.worldNote.trim()}');
  }
  if (book.synopsis.trim().isNotEmpty) {
    lines.add('简介：${_headChars(book.synopsis.trim(), _synopsisChars)}');
  }
  if (options.includeVolumeOutline) {
    final volume = _volumeFor(request.volumes, request.currentChapter.volumeId);
    final note = volume?.note.trim() ?? '';
    if (volume != null && note.isNotEmpty) {
      final title = volume.title.trim();
      lines.add(title.isEmpty ? '本卷大纲：$note' : '本卷大纲 · $title：$note');
    }
  }
  if (lines.isEmpty) return '（尚未填写作品设定）';
  return lines.join('\n');
}

/// 第 2 层：一张设定卡的正文（名字 + 一句话人设 + 细节）。
String _loreBody(LoreCard card) {
  final summary = card.summary.trim();
  final detail = card.detail.trim();
  return <String>[
    '名称：${card.name.trim()}',
    '类型：${card.kind.label}',
    if (summary.isNotEmpty) '一句话：$summary',
    if (detail.isNotEmpty) '细节：${_headChars(detail, _loreDetailChars)}',
  ].join('\n');
}

/// 第 3 层的一条摘要：优先用 `summary`，没有就用正文前 [_summaryFallbackChars] 字。
_SummaryEntry? _summaryEntry(Chapter chapter, int ordinal) {
  final summary = chapter.summary.trim();
  final body = summary.isNotEmpty
      ? summary
      : _headChars(chapter.content.trim(), _summaryFallbackChars);
  if (body.isEmpty) return null;
  final title = chapter.title.trim();
  final label = title.isEmpty ? '第 $ordinal 章' : '第 $ordinal 章 · $title';
  return _SummaryEntry(chapter, _Block(label, body, ContextBlockKind.summary));
}

/// 第 5 层：写作焦点正文（光标前 + 光标后）。
String _focusBody(String beforeText, String afterText) {
  final buffer = StringBuffer()
    ..writeln('【光标前】')
    ..writeln(beforeText.isEmpty ? '（尚未落笔，从头写）' : beforeText)
    ..writeln('【光标后】')
    ..write(afterText.isEmpty ? '（光标已在章末，无后续正文）' : afterText);
  return buffer.toString();
}

/// 拼 system：若用户配置了单书或全局系统提示词，则像 Chatbox 一样原样置顶透传
/// （不再套「你在协助作者写… / 【创作守则】」外框稀释权重）；未配置时走内置默认创作守则。
String _assembleSystem(
  Book book,
  List<_Block> blocks, {
  String systemPromptOverride = '',
}) {
  final custom = book.systemPrompt.trim().isNotEmpty
      ? book.systemPrompt.trim()
      : systemPromptOverride.trim();
  final buffer = StringBuffer();
  if (custom.isNotEmpty) {
    buffer.write(custom);
  } else {
    final title = book.title.trim();
    buffer
      ..writeln(
        title.isEmpty ? '你在协助作者写一部长篇中文小说。' : '你在协助作者写一部长篇中文小说《$title》。',
      )
      ..writeln()
      ..writeln('【创作守则】')
      ..write(defaultWritingSystemPrompt);
  }
  for (final block in blocks) {
    buffer
      ..writeln()
      ..writeln()
      ..writeln('## ${block.label}')
      ..write(block.content);
  }
  return buffer.toString();
}

/// 拼 user 消息：可选当轮尾部衔接参考 + 技能卡逐条编号 + 末尾指令。
String _assembleUserMessage(
  List<String> cards,
  String instruction, {
  String? tailAnchor,
}) {
  final buffer = StringBuffer();
  final anchor = tailAnchor?.trim() ?? '';
  if (anchor.isNotEmpty) {
    buffer
      ..writeln('【上一章末尾衔接参考（仅作当轮前情参考，不要求紧接续写）】')
      ..writeln(anchor)
      ..writeln();
  }
  if (cards.isNotEmpty) {
    buffer.writeln('【技能卡】');
    for (var i = 0; i < cards.length; i++) {
      buffer.writeln('${i + 1}. ${cards[i]}');
    }
    buffer.writeln();
  }
  buffer.write(instruction);
  return buffer.toString();
}

/// 取末尾最多 [count] 个非空自然段，保留段落间空行。
String _tailParagraphs(String text, int count) {
  if (count <= 0 || text.trim().isEmpty) return '';
  final paragraphs = <String>[];
  for (final raw in text.split(RegExp(r'[\r\n]+'))) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty) paragraphs.add(trimmed);
  }
  if (paragraphs.isEmpty) return '';
  final start = math.max(0, paragraphs.length - count);
  return paragraphs.sublist(start).join('\n\n');
}

/// 稳定排序：按 `sortIndex` 升序，同序号保持入参顺序。
List<Chapter> _orderChapters(List<Chapter> chapters) {
  final indices = List<int>.generate(chapters.length, (i) => i);
  indices.sort((a, b) {
    final byIndex = chapters[a].sortIndex.compareTo(chapters[b].sortIndex);
    return byIndex != 0 ? byIndex : a.compareTo(b);
  });
  return <Chapter>[for (final i in indices) chapters[i]];
}

/// 当前章在时序里的位置；找不到时按 `sortIndex` 落点，再不行排到最后。
int _currentPosition(List<Chapter> ordered, Chapter current) {
  for (var i = 0; i < ordered.length; i++) {
    if (ordered[i].id == current.id) return i;
  }
  for (var i = 0; i < ordered.length; i++) {
    if (ordered[i].sortIndex > current.sortIndex) return i;
  }
  return ordered.length;
}

/// 当前卷：按 id 找，找不到就退回 `sortIndex` 最大的那卷。
Volume? _volumeFor(List<Volume> volumes, String volumeId) {
  for (final volume in volumes) {
    if (volume.id == volumeId) return volume;
  }
  if (volumes.isEmpty) return null;
  var best = volumes.first;
  for (final volume in volumes) {
    if (volume.sortIndex > best.sortIndex) best = volume;
  }
  return best;
}

/// 光标偏移 clamp：负数归零、超长归尾，并且不落在代理对中间。
int _clampCursor(String content, int cursorOffset) {
  final length = content.length;
  if (cursorOffset <= 0) return 0;
  if (cursorOffset >= length) return length;
  final unit = content.codeUnitAt(cursorOffset);
  if (unit >= 0xDC00 && unit <= 0xDFFF) return cursorOffset - 1;
  return cursorOffset;
}

/// 取安全子串（越界自动收拢）。
String _slice(String text, int start, int end) {
  if (text.isEmpty) return '';
  final from = start < 0 ? 0 : start;
  final to = end > text.length ? text.length : end;
  if (to <= from) return '';
  return text.substring(from, to);
}

/// 前 [maxChars] 个字符（按 code point 计，不切断代理对）。
String _headChars(String text, int maxChars) {
  if (maxChars <= 0 || text.isEmpty) return '';
  if (text.length <= maxChars) return text;
  var index = 0;
  var seen = 0;
  while (index < text.length && seen < maxChars) {
    final unit = text.codeUnitAt(index);
    final isHigh = unit >= 0xD800 && unit <= 0xDBFF;
    index += isHigh && index + 1 < text.length ? 2 : 1;
    seen++;
  }
  return text.substring(0, index);
}

/// 后 [maxChars] 个字符（按 code point 计，不切断代理对）。
String _tailChars(String text, int maxChars) {
  if (maxChars <= 0 || text.isEmpty) return '';
  if (text.length <= maxChars) return text;
  var index = text.length;
  var seen = 0;
  while (index > 0 && seen < maxChars) {
    final unit = text.codeUnitAt(index - 1);
    final isLow = unit >= 0xDC00 && unit <= 0xDFFF;
    index -= isLow && index - 2 >= 0 ? 2 : 1;
    seen++;
  }
  return text.substring(index);
}

bool _isSpace(int rune) =>
    rune == 0x20 ||
    rune == 0x09 ||
    rune == 0x0A ||
    rune == 0x0D ||
    rune == 0x0B ||
    rune == 0x0C ||
    rune == 0xA0 ||
    rune == 0x85 ||
    rune == 0x3000;

/// 中日韩文字与全角标点：一个字 ≈ 一个 token。
bool _isWideRune(int rune) =>
    (rune >= 0x3400 && rune <= 0x4DBF) || // 扩展 A
    (rune >= 0x4E00 && rune <= 0x9FFF) || // 基本区
    (rune >= 0xF900 && rune <= 0xFAFF) || // 兼容表意
    (rune >= 0x3040 && rune <= 0x30FF) || // 假名
    (rune >= 0xAC00 && rune <= 0xD7AF) || // 谚文
    (rune >= 0x20000 && rune <= 0x2FA1F) || // 扩展 B 及以后
    (rune >= 0x3000 && rune <= 0x303F) || // 中日韩标点
    (rune >= 0xFF00 && rune <= 0xFFEF); // 全角字符

bool _isLatinRune(int rune) =>
    (rune >= 0x30 && rune <= 0x39) || // 0-9
    (rune >= 0x41 && rune <= 0x5A) || // A-Z
    (rune >= 0x61 && rune <= 0x7A) || // a-z
    rune == 0x5F; // _
