import 'dart:math' as math;

/// 全项目通用的 id 生成：时间戳 + 随机后缀，保证同一毫秒内也不撞。
String newId([String prefix = '']) {
  final now = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final rand = math.Random().nextInt(1 << 32).toRadixString(36);
  return prefix.isEmpty ? '$now-$rand' : '$prefix-$now-$rand';
}

/// 中文稿子的字数口径：去掉所有空白与换行后的字符数。
///
/// 英文单词的字母也各算一个字——这是中文写作软件通行的「字符数」口径，
/// 章节目标、今日净增和整书统计都走同一份，别各算各的。
int countWords(String text) {
  var count = 0;
  for (final code in text.runes) {
    if (code == 0x20 ||
        code == 0x0A ||
        code == 0x0D ||
        code == 0x09 ||
        code == 0x3000) {
      continue;
    }
    count++;
  }
  return count;
}

/// 中文排版里算「两格」的标点，用于段首缩进与统计提示。
bool isWidePunctuation(int rune) {
  const wide = <int>{
    0x3001, 0x3002, 0x300A, 0x300B, 0x300C, 0x300D, 0x300E, 0x300F, //
    0x3010, 0x3011, 0x3014, 0x3015, 0x2018, 0x2019, 0x201C, 0x201D,
    0x2014, 0x2026, 0xFF01, 0xFF08, 0xFF09, 0xFF0C, 0xFF1A, 0xFF1B,
    0xFF1F, 0xFF5E,
  };
  return wide.contains(rune);
}

/// 作品（一本书）。
class Book {
  const Book({
    required this.id,
    required this.title,
    this.author = '',
    this.synopsis = '',
    this.genre = '',
    this.accentArgb = 0xFF4E9EF5,
    this.pinned = false,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.wordCount = 0,
    this.dailyGoal = 2000,
    this.styleNote = '',
    this.povNote = '',
    this.worldNote = '',
    this.systemPrompt = '',
    this.coverPath = '',
  });

  final String id;
  final String title;
  final String author;
  final String synopsis;
  final String genre;

  /// 封面主色（0xAARRGGBB），书架网格用同一色相生成渐变封面。
  final int accentArgb;
  final bool pinned;
  final int createdAt;
  final int updatedAt;

  /// 全书字数缓存，改稿后由 repo 重算。
  final int wordCount;

  /// 每日码字目标，书架上的 `今日 +3200 / 2000` 用它。
  final int dailyGoal;

  /// 作品总设定：文风基调（发给 AI 的第一层）。
  final String styleNote;

  /// 叙事视角（第一人称 / 第三人称限知……）。
  final String povNote;

  /// 核心世界观常驻卡（不靠关键词触发，每一轮都带）。
  final String worldNote;

  /// 本书专属系统提示词（优先于全局写作系统提示词，像 Chatbox 会话系统提示词一样原样置顶发送）。
  final String systemPrompt;
  final String coverPath;

  Book copyWith({
    String? title,
    String? author,
    String? synopsis,
    String? genre,
    int? accentArgb,
    bool? pinned,
    int? createdAt,
    int? updatedAt,
    int? wordCount,
    int? dailyGoal,
    String? styleNote,
    String? povNote,
    String? worldNote,
    String? systemPrompt,
    String? coverPath,
  }) => Book(
    id: id,
    title: title ?? this.title,
    author: author ?? this.author,
    synopsis: synopsis ?? this.synopsis,
    genre: genre ?? this.genre,
    accentArgb: accentArgb ?? this.accentArgb,
    pinned: pinned ?? this.pinned,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    wordCount: wordCount ?? this.wordCount,
    dailyGoal: dailyGoal ?? this.dailyGoal,
    styleNote: styleNote ?? this.styleNote,
    povNote: povNote ?? this.povNote,
    worldNote: worldNote ?? this.worldNote,
    systemPrompt: systemPrompt ?? this.systemPrompt,
    coverPath: coverPath ?? this.coverPath,
  );
}

/// 分卷。
class Volume {
  const Volume({
    required this.id,
    required this.bookId,
    required this.title,
    this.sortIndex = 0,
    this.note = '',
  });

  final String id;
  final String bookId;
  final String title;
  final int sortIndex;

  /// 卷大纲：AI 拼上下文时作为「本卷剧情链」的一段。
  final String note;

  Volume copyWith({String? title, int? sortIndex, String? note}) => Volume(
    id: id,
    bookId: bookId,
    title: title ?? this.title,
    sortIndex: sortIndex ?? this.sortIndex,
    note: note ?? this.note,
  );
}

/// 章节。
class Chapter {
  const Chapter({
    required this.id,
    required this.bookId,
    required this.volumeId,
    required this.title,
    this.content = '',
    this.sortIndex = 0,
    this.wordCount = 0,
    this.status = 0,
    this.summary = '',
    this.outline = '',
    this.cursorOffset = 0,
    this.updatedAt = 0,
    this.createdAt = 0,
  });

  final String id;
  final String bookId;
  final String volumeId;
  final String title;
  final String content;
  final int sortIndex;
  final int wordCount;

  /// 0 = 草稿，1 = 定稿。
  final int status;

  /// 本章梗概（剧情摘要，可由 AI 总结后自动写入，供下一章续写时拼入前情记忆链）。
  final String summary;

  /// [summary] 的语义别名（章节梗概）。
  String get synopsis => summary;

  /// 本章细纲，AI 续写时参考。
  final String outline;

  /// 文本模式与阅读模式共享的光标 / 段落锚点（字符偏移）。
  final int cursorOffset;
  final int updatedAt;
  final int createdAt;

  Chapter copyWith({
    String? title,
    String? content,
    String? volumeId,
    int? sortIndex,
    int? wordCount,
    int? status,
    String? summary,
    String? outline,
    int? cursorOffset,
    int? updatedAt,
    int? createdAt,
  }) => Chapter(
    id: id,
    bookId: bookId,
    volumeId: volumeId ?? this.volumeId,
    title: title ?? this.title,
    content: content ?? this.content,
    sortIndex: sortIndex ?? this.sortIndex,
    wordCount: wordCount ?? this.wordCount,
    status: status ?? this.status,
    summary: summary ?? this.summary,
    outline: outline ?? this.outline,
    cursorOffset: cursorOffset ?? this.cursorOffset,
    updatedAt: updatedAt ?? this.updatedAt,
    createdAt: createdAt ?? this.createdAt,
  );
}

/// 历史快照（时光机）。
class ChapterSnapshot {
  const ChapterSnapshot({
    required this.id,
    required this.chapterId,
    required this.content,
    required this.createdAt,
    this.label = '',
    this.wordCount = 0,
  });

  final String id;
  final String chapterId;
  final String content;
  final int createdAt;
  final String label;
  final int wordCount;
}

/// 设定卡：人物 / 势力 / 地点 / 物品 / 概念。
enum LoreKind {
  character('人物'),
  faction('势力'),
  place('地点'),
  item('物品'),
  concept('概念');

  const LoreKind(this.label);

  final String label;

  static LoreKind byName(String name) => LoreKind.values.firstWhere(
    (k) => k.name == name,
    orElse: () => LoreKind.concept,
  );
}

class LoreCard {
  const LoreCard({
    required this.id,
    required this.bookId,
    required this.kind,
    required this.name,
    this.keywords = '',
    this.summary = '',
    this.detail = '',
    this.active = true,
    this.alwaysOn = false,
    this.enabled = true,
    this.updatedAt = 0,
  });

  final String id;
  final String bookId;
  final LoreKind kind;
  final String name;

  /// 逗号分隔的触发关键词；为空时用 [name] 本身。
  final String keywords;

  /// 一句话人设，拼上下文时优先发这句。
  final String summary;
  final String detail;

  /// 当前正文是否已自动触发挂载（仅 UI 状态，不入库）。
  final bool active;

  /// 常驻卡：不进关键词扫描，每轮都带。
  final bool alwaysOn;

  /// 用户手动关掉的卡不参与拼装。
  final bool enabled;
  final int updatedAt;

  List<String> get keywordList => keywords
      .split(RegExp(r'[,，;；\s]+'))
      .map((k) => k.trim())
      .where((k) => k.isNotEmpty)
      .toList(growable: false);

  LoreCard copyWith({
    LoreKind? kind,
    String? name,
    String? keywords,
    String? summary,
    String? detail,
    bool? active,
    bool? alwaysOn,
    bool? enabled,
    int? updatedAt,
  }) => LoreCard(
    id: id,
    bookId: bookId,
    kind: kind ?? this.kind,
    name: name ?? this.name,
    keywords: keywords ?? this.keywords,
    summary: summary ?? this.summary,
    detail: detail ?? this.detail,
    active: active ?? this.active,
    alwaysOn: alwaysOn ?? this.alwaysOn,
    enabled: enabled ?? this.enabled,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// 批注 / 伏笔：阅读模式长按段落挂上的标签。
enum AnnotationKind {
  foreshadow('伏笔'),
  revise('待改'),
  note('批注'),
  ai('AI 批注');

  const AnnotationKind(this.label);

  final String label;

  static AnnotationKind byName(String name) => AnnotationKind.values.firstWhere(
    (k) => k.name == name,
    orElse: () => AnnotationKind.note,
  );
}

class Annotation {
  const Annotation({
    required this.id,
    required this.bookId,
    required this.chapterId,
    required this.kind,
    required this.body,
    this.paragraphIndex = 0,
    this.charOffset = 0,
    this.quote = '',
    this.resolved = false,
    this.createdAt = 0,
  });

  final String id;
  final String bookId;
  final String chapterId;
  final AnnotationKind kind;
  final String body;

  /// 挂在哪一段（0 基的自然段序号），用于阅读态高亮与「在这里编辑」。
  final int paragraphIndex;
  final int charOffset;

  /// 该段开头几十个字，段落被改动后仍能认出位置。
  final String quote;
  final bool resolved;
  final int createdAt;

  Annotation copyWith({bool? resolved, String? body, int? paragraphIndex}) =>
      Annotation(
        id: id,
        bookId: bookId,
        chapterId: chapterId,
        kind: kind,
        body: body ?? this.body,
        paragraphIndex: paragraphIndex ?? this.paragraphIndex,
        charOffset: charOffset,
        quote: quote,
        resolved: resolved ?? this.resolved,
        createdAt: createdAt,
      );
}

/// 灵感碎片。
class Spark {
  const Spark({
    required this.id,
    required this.text,
    this.tag = '',
    this.bookId = '',
    this.archived = false,
    this.createdAt = 0,
  });

  final String id;
  final String text;
  final String tag;

  /// 已收入某本书的灵感留痕。
  final String bookId;
  final bool archived;
  final int createdAt;

  Spark copyWith({String? text, String? tag, String? bookId, bool? archived}) =>
      Spark(
        id: id,
        text: text ?? this.text,
        tag: tag ?? this.tag,
        bookId: bookId ?? this.bookId,
        archived: archived ?? this.archived,
        createdAt: createdAt,
      );
}

/// 工坊技能卡 / 文风样章 / 系统提示词模板。
enum PromptKind {
  skill('技能卡'),
  style('文风样章'),
  system('系统提示词');

  const PromptKind(this.label);

  final String label;

  static PromptKind byName(String name) => PromptKind.values.firstWhere(
    (k) => k.name == name,
    orElse: () => PromptKind.skill,
  );
}

class PromptCard {
  const PromptCard({
    required this.id,
    required this.title,
    required this.body,
    this.kind = PromptKind.skill,
    this.builtin = false,
    this.updatedAt = 0,
  });

  final String id;
  final String title;
  final String body;
  final PromptKind kind;
  final bool builtin;
  final int updatedAt;

  PromptCard copyWith({
    String? title,
    String? body,
    PromptKind? kind,
    int? updatedAt,
  }) => PromptCard(
    id: id,
    title: title ?? this.title,
    body: body ?? this.body,
    kind: kind ?? this.kind,
    builtin: builtin,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// 每日码字统计的一行。
class WritingDay {
  const WritingDay({required this.day, required this.chars});

  /// `2026-12-13`
  final String day;
  final int chars;
}

/// 跟书走的写作共创多轮对话楼层（按章节断点分组，支持多候选 Swipes，
/// 发送上下文时仅携带当前生效候选 [activeText]，避免废弃版本膨胀 token）。
class BookChatMessage {
  const BookChatMessage({
    required this.id,
    required this.bookId,
    required this.chapterId,
    required this.chapterTitle,
    required this.seq,
    required this.role,
    this.swipes = const [''],
    this.swipeIndex = 0,
    this.reasoningSwipes = const [''],
    this.model = '',
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.cachedTokens = 0,
    this.systemSent = '',
    this.userSent = '',
    this.interrupted = false,
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String bookId;
  final String chapterId;
  final String chapterTitle;
  final int seq;

  /// `'user'` 或 `'assistant'`。
  final String role;
  final List<String> swipes;
  final int swipeIndex;
  final List<String> reasoningSwipes;
  final String model;
  final int promptTokens;
  final int completionTokens;
  final int cachedTokens;
  final String systemSent;
  final String userSent;
  final bool interrupted;
  final int createdAt;
  final int updatedAt;

  bool get isUser => role == 'user';
  int get swipeCount => swipes.isEmpty ? 1 : swipes.length;
  int get safeSwipeIndex =>
      swipes.isEmpty ? 0 : swipeIndex.clamp(0, swipes.length - 1);
  String get activeText => swipes.isEmpty ? '' : swipes[safeSwipeIndex];
  String get activeReasoning {
    final idx = safeSwipeIndex;
    if (idx < 0 || idx >= reasoningSwipes.length) return '';
    return reasoningSwipes[idx];
  }

  BookChatMessage copyWith({
    String? chapterId,
    String? chapterTitle,
    int? seq,
    List<String>? swipes,
    int? swipeIndex,
    List<String>? reasoningSwipes,
    String? model,
    int? promptTokens,
    int? completionTokens,
    int? cachedTokens,
    String? systemSent,
    String? userSent,
    bool? interrupted,
    int? updatedAt,
  }) => BookChatMessage(
    id: id,
    bookId: bookId,
    chapterId: chapterId ?? this.chapterId,
    chapterTitle: chapterTitle ?? this.chapterTitle,
    seq: seq ?? this.seq,
    role: role,
    swipes: swipes ?? this.swipes,
    swipeIndex: swipeIndex ?? this.swipeIndex,
    reasoningSwipes: reasoningSwipes ?? this.reasoningSwipes,
    model: model ?? this.model,
    promptTokens: promptTokens ?? this.promptTokens,
    completionTokens: completionTokens ?? this.completionTokens,
    cachedTokens: cachedTokens ?? this.cachedTokens,
    systemSent: systemSent ?? this.systemSent,
    userSent: userSent ?? this.userSent,
    interrupted: interrupted ?? this.interrupted,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  BookChatMessage withActiveText(String text, {String? reasoning}) {
    final list = swipes.isEmpty ? <String>[''] : List<String>.of(swipes);
    final idx = safeSwipeIndex;
    list[idx] = text;
    final rList = List<String>.of(reasoningSwipes);
    while (rList.length < list.length) {
      rList.add('');
    }
    if (reasoning != null) rList[idx] = reasoning;
    return copyWith(swipes: list, swipeIndex: idx, reasoningSwipes: rList);
  }

  BookChatMessage appendSwipe(String text, {String reasoning = ''}) {
    final list = <String>[...swipes, text];
    final rList = List<String>.of(reasoningSwipes);
    while (rList.length < list.length - 1) {
      rList.add('');
    }
    rList.add(reasoning);
    return copyWith(
      swipes: list,
      swipeIndex: list.length - 1,
      reasoningSwipes: rList,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'bookId': bookId,
    'chapterId': chapterId,
    'chapterTitle': chapterTitle,
    'seq': seq,
    'role': role,
    'swipes': swipes,
    'swipeIndex': swipeIndex,
    'reasoningSwipes': reasoningSwipes,
    'model': model,
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'cachedTokens': cachedTokens,
    'systemSent': systemSent,
    'userSent': userSent,
    'interrupted': interrupted,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static BookChatMessage fromJson(Map<String, Object?> json) {
    final rawSwipes = (json['swipes'] as List?) ?? const [''];
    final swipes = rawSwipes.isEmpty
        ? const ['']
        : <String>[for (final s in rawSwipes) '$s'];
    final rawReasoning = (json['reasoningSwipes'] as List?) ?? const [];
    return BookChatMessage(
      id: '${json['id'] ?? ''}',
      bookId: '${json['bookId'] ?? ''}',
      chapterId: '${json['chapterId'] ?? ''}',
      chapterTitle: '${json['chapterTitle'] ?? ''}',
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      role: '${json['role'] ?? 'user'}',
      swipes: swipes,
      swipeIndex: (json['swipeIndex'] as num?)?.toInt() ?? 0,
      reasoningSwipes: <String>[for (final r in rawReasoning) '$r'],
      model: '${json['model'] ?? ''}',
      promptTokens: (json['promptTokens'] as num?)?.toInt() ?? 0,
      completionTokens: (json['completionTokens'] as num?)?.toInt() ?? 0,
      cachedTokens: (json['cachedTokens'] as num?)?.toInt() ?? 0,
      systemSent: '${json['systemSent'] ?? ''}',
      userSent: '${json['userSent'] ?? ''}',
      interrupted: json['interrupted'] == true,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}
