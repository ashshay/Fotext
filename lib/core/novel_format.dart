/// 中文小说排版、标点配对、TXT / Markdown 导入导出。
///
/// 这里是纯业务逻辑：不 import Flutter、不碰文件系统，单测可以直接跑。
/// 只依赖 `package:fotext/data/models.dart` 里的 [Book] / [Volume] / [Chapter]
/// 与字数口径 [countWords]。
library;

import 'package:fotext/data/models.dart';

/// 全角空格：中文稿纸的段首缩进就是两个它。
const String _fullWidthSpace = '\u3000';

/// 段首缩进用的两个全角空格。
const String _indentUnit = '$_fullWidthSpace$_fullWidthSpace';

/// 章节自动编号时用到的中文数字。
const List<String> _cnDigits = <String>[
  '零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十', //
];

/// `第X章 / 第X回 / 第X节`，允许中间有空格，允许 `正文` 前缀与 `卷三` 这样的卷号前缀。
final RegExp _numberedHeading = RegExp(
  r'^(?:正文\s*)?(?:卷\s*[0-9零一二三四五六七八九十百千两]+\s*)?'
  r'第\s*[0-9零一二三四五六七八九十百千两]+\s*[章回节]',
);

/// `Chapter 12 The End` 这类英文标题（大小写不敏感）。
final RegExp _englishHeading = RegExp(
  r'^chapter[\s._-]*\d+',
  caseSensitive: false,
);

/// 标题行长度上限：超长的多半是正文里恰好以「第一章」开头的句子，不当标题。
const int _maxHeadingLength = 48;

/// 句末标点，[excerpt] 用它挑截断点。
const String _sentenceEnds = '。！？…；.!?;';

// ---------------------------------------------------------------------------
// 段落
// ---------------------------------------------------------------------------

/// 按自然段切分：连续的换行视为段落分隔；返回去掉首尾空白后的非空段落。
///
/// 空串、纯空白文本都返回空列表；`\r\n`、`\r`、`\n` 三种换行一视同仁。
List<String> splitParagraphs(String text) {
  if (text.isEmpty) return const <String>[];
  final parts = text.split(_paragraphBreaks);
  final out = <String>[];
  for (final part in parts) {
    final trimmed = part.trim();
    if (trimmed.isNotEmpty) out.add(trimmed);
  }
  return out;
}

final RegExp _paragraphBreaks = RegExp(r'[\r\n]+');

/// 每段开头补两个全角空格（中文稿纸的段首缩进）；已有 indent 的段不重复加。
///
/// [indent] 传 `false` 时反过来剥掉每行已有的段首全角空格。
/// 空行、纯空格行原样保留；换行符（`\n` / `\r\n`）保持原样，不会被统一改掉。
/// 幂等：连续调用两次结果一致，「去缩进」同理。
String applyParagraphIndent(String text, {bool indent = true}) {
  if (text.isEmpty) return text;
  return _mapLines(text, (line) {
    var start = 0;
    while (start < line.length && line.codeUnitAt(start) == 0x3000) {
      start++;
    }
    final body = line.substring(start);
    if (!indent) return body;
    if (body.trim().isEmpty) return body;
    return '$_indentUnit$body';
  });
}

/// 选中文本里用换行切成段的「全角缩进规整」：给编辑器「段首缩进规整」按钮用。
///
/// 与 [applyParagraphIndent] 的区别：这里连行首的普通空格、Tab 一起清掉，
/// 再从两个全角空格重建缩进——用来收拾从网页或 TXT 里粘进来的乱缩进。
/// 空行不动；同样幂等。
String normalizeIndent(String text) {
  if (text.isEmpty) return text;
  return _mapLines(text, (line) {
    var start = 0;
    while (start < line.length) {
      final cu = line.codeUnitAt(start);
      if (cu == 0x3000 || cu == 0x20 || cu == 0x09) {
        start++;
      } else {
        break;
      }
    }
    final body = line.substring(start);
    if (body.trim().isEmpty) return body;
    return '$_indentUnit$body';
  });
}

// ---------------------------------------------------------------------------
// 选区包裹 / 摘要 / 编号
// ---------------------------------------------------------------------------

/// 在选区两侧插入成对符号，并把光标（或选区）留在中间：
/// 返回新文本 + 新选区（start 是左边的开符号之后，end 是右边闭符号之前）。
///
/// 选区越界会被夹到 `0..text.length`，`selectionStart > selectionEnd` 时自动交换；
/// 没有选区（start == end）时插入一对空符号并把光标放在中间，例如 `「」`。
({String text, int selectionStart, int selectionEnd}) wrapSelection(
  String text,
  int selectionStart,
  int selectionEnd,
  String open,
  String close,
) {
  final length = text.length;
  var start = selectionStart < 0 ? 0 : selectionStart;
  var end = selectionEnd < 0 ? 0 : selectionEnd;
  if (start > length) start = length;
  if (end > length) end = length;
  if (start > end) {
    final tmp = start;
    start = end;
    end = tmp;
  }
  final buffer = StringBuffer()
    ..write(text.substring(0, start))
    ..write(open)
    ..write(text.substring(start, end))
    ..write(close)
    ..write(text.substring(end));
  return (
    text: buffer.toString(),
    selectionStart: start + open.length,
    selectionEnd: end + open.length,
  );
}

/// 一句话摘要：取前 [maxChars] 个字并在句号处尽量截断。
///
/// 换行与连续空白先压成一个空格；窗口内找得到句末标点（且不太靠前）就在那里收尾，
/// 否则硬截断并用「…」收尾。空文本返回空串，[maxChars] <= 0 也返回空串。
String excerpt(String text, {int maxChars = 40}) {
  if (maxChars <= 0) return '';
  final flat = text.replaceAll(_whitespaceRun, ' ').trim();
  if (flat.isEmpty) return '';
  final runes = flat.runes.toList(growable: false);
  if (runes.length <= maxChars) return flat;
  final limit = maxChars;
  var cut = -1;
  for (var i = limit - 1; i >= 0; i--) {
    if (_isSentenceEnd(runes[i])) {
      cut = i;
      break;
    }
  }
  if (cut >= 0 && cut + 1 > limit ~/ 2) {
    return String.fromCharCodes(runes.sublist(0, cut + 1));
  }
  return '${String.fromCharCodes(runes.sublist(0, limit)).trimRight()}…';
}

final RegExp _whitespaceRun = RegExp(r'\s+');

bool _isSentenceEnd(int rune) =>
    _sentenceEnds.contains(String.fromCharCode(rune));

/// 章节标题的自动编号：`第N章` 的中文数字。
///
/// 1 -> 一、10 -> 十、12 -> 十二、101 -> 一百零一、110 -> 一百一十，
/// 支持到万亿级；0 返回「零」，负数前面加「负」。
String cnNumber(int value) {
  if (value == 0) return '零';
  if (value < 0) return '负${cnNumber(-value)}';
  const groupNames = <String>['', '万', '亿', '万亿'];
  final sections = <int>[];
  var rest = value;
  while (rest > 0) {
    sections.add(rest % 10000);
    rest ~/= 10000;
  }
  final buffer = StringBuffer();
  var needZero = false;
  for (var group = sections.length - 1; group >= 0; group--) {
    final section = sections[group];
    if (section == 0) {
      if (buffer.isNotEmpty) needZero = true;
      continue;
    }
    if (buffer.isNotEmpty && (needZero || section < 1000)) {
      buffer.write('零');
    }
    buffer.write(_cnSection(section));
    if (group < groupNames.length) buffer.write(groupNames[group]);
    needZero = false;
  }
  var out = buffer.toString();
  // 中文习惯：10..19 说「十X」而不是「一十X」
  if (out.startsWith('一十')) out = out.substring(1);
  return out;
}

String _cnSection(int section) {
  const units = <String>['', '十', '百', '千'];
  const weights = <int>[1000, 100, 10, 1];
  final buffer = StringBuffer();
  var started = false;
  var pendingZero = false;
  for (var i = 0; i < 4; i++) {
    final digit = (section ~/ weights[i]) % 10;
    if (digit == 0) {
      if (started) pendingZero = true;
      continue;
    }
    if (pendingZero) {
      buffer.write('零');
      pendingZero = false;
    }
    buffer.write(_cnDigits[digit]);
    buffer.write(units[3 - i]);
    started = true;
  }
  return buffer.toString();
}

/// 从正文猜章节标题（导入时没标题的块，取前 20 字）。
///
/// 取第一个非空段落的前 20 个字符（按 rune 切，不会把 emoji 劈坏）；
/// 正文为空时返回「未命名」。
String guessChapterTitle(String content) {
  final paragraphs = splitParagraphs(content);
  if (paragraphs.isEmpty) return '未命名';
  return _takeRunes(paragraphs.first, 20).trim();
}

// ---------------------------------------------------------------------------
// 导入
// ---------------------------------------------------------------------------

/// 导入解析结果里的一章。
class ImportedChapter {
  const ImportedChapter({required this.title, required this.content});

  final String title;
  final String content;

  /// 本章字数，口径同全项目：[countWords]（去空白后的字符数）。
  int get wordCount => countWords(content);
}

/// 导入解析结果里的一本书。
class ImportedBook {
  const ImportedBook({required this.title, required this.chapters});

  final String title;
  final List<ImportedChapter> chapters;

  /// 全书字数，等于各章 [ImportedChapter.wordCount] 之和。
  int get totalWords => chapters.fold(0, (sum, c) => sum + c.wordCount);
}

/// 解析 TXT / Markdown 全文为分章结构。
///
/// 识别规则（按优先级）：
/// 1. Markdown 标题 `#` / `##`（`##` 及更深一级一律算章）；
/// 2. `第X章` / `第X回` / `第X节`，允许 `第 1 章` 这种带空格的写法，
///    也允许 `正文 卷三 第十章` 这种带前缀的写法；
/// 3. `Chapter N` 英文写法。
///
/// 同一个文件里同时出现 `#` 与 `##` 时，`#` 视为**卷标题**（导出格式就这么写），
/// 但标题本身看起来像章（`# 第一章 归途`）时仍算一章，方便吃用户自己写的 Markdown。
/// 一个标题都没识别到时，整篇作为一章，标题用 [fallbackTitle] 或「正文」。
/// 书名取 [fallbackTitle]、[fileName]（去扩展名）、文件首行里第一个非空的。
///
/// 每章正文保留原有换行，只裁掉首尾空白；没有正文的空章节直接丢掉；
/// 首个标题之前的前言（导出的简介、书名行）不单独成章。
ImportedBook parseNovelText(
  String raw, {
  String? fallbackTitle,
  String? fileName,
}) {
  final lines = _splitLines(raw);
  var hasDeepHeading = false;
  for (final line in lines) {
    final md = _markdownHeading(line.text.trim());
    if (md != null && md.level >= 2) {
      hasDeepHeading = true;
      break;
    }
  }

  final chapters = <ImportedChapter>[];
  final buffer = StringBuffer();
  String? currentTitle;

  void flush() {
    final title = currentTitle;
    if (title == null) return;
    final content = buffer.toString().trim();
    buffer.clear();
    currentTitle = null;
    if (content.isEmpty) return;
    chapters.add(ImportedChapter(title: title, content: content));
  }

  for (final line in lines) {
    final heading = _chapterHeading(line.text, hasDeepHeading: hasDeepHeading);
    if (heading != null) {
      flush();
      currentTitle = heading;
      continue;
    }
    if (currentTitle != null) {
      buffer.write(line.text);
      buffer.write(line.sep);
    }
  }
  flush();

  final fallback = fallbackTitle?.trim() ?? '';
  if (chapters.isEmpty) {
    final content = raw.trim();
    if (content.isNotEmpty) {
      chapters.add(
        ImportedChapter(
          title: fallback.isNotEmpty ? fallback : '正文',
          content: content,
        ),
      );
    }
  }

  return ImportedBook(
    title: _deriveBookTitle(
      lines: lines,
      fallbackTitle: fallback,
      fileName: fileName,
    ),
    chapters: chapters,
  );
}

// ---------------------------------------------------------------------------
// 导出
// ---------------------------------------------------------------------------

/// 导出为分卷章节的 Markdown（卷标题 `# 卷名`，章标题 `## 章名`）。
///
/// 章节按 `volumeId` 归卷、卷按 `sortIndex` 排序、章按 `sortIndex` 排序；
/// 找不到对应卷的章统一放在末尾的「未分卷」小节（没有卷时直接以 `##` 起头）。
/// 输出可以被 [parseNovelText] 原样读回：章数与章标题不变。
/// [includeSynopsis] 为真且书有简介时，简介写在整个文档最前面（回读时算前言，不入章）。
String exportMarkdown(
  Book book,
  List<Volume> volumes,
  List<Chapter> chapters, {
  bool includeSynopsis = true,
}) {
  final buffer = StringBuffer();
  final synopsis = book.synopsis.trim();
  if (includeSynopsis && synopsis.isNotEmpty) {
    buffer
      ..write(synopsis)
      ..write('\n\n');
  }

  final byVolume = <String, List<Chapter>>{};
  for (final chapter in chapters) {
    byVolume.putIfAbsent(chapter.volumeId, () => <Chapter>[]).add(chapter);
  }

  final orderedVolumes = <Volume>[...volumes]
    ..sort((a, b) {
      final byIndex = a.sortIndex.compareTo(b.sortIndex);
      return byIndex != 0 ? byIndex : a.title.compareTo(b.title);
    });

  for (final volume in orderedVolumes) {
    final list = byVolume.remove(volume.id);
    if (list == null || list.isEmpty) continue;
    buffer
      ..write('# ')
      ..write(_titleOr(volume.title, '未命名卷'))
      ..write('\n\n');
    for (final chapter in _sortedChapters(list)) {
      _writeMarkdownChapter(buffer, chapter);
    }
  }

  if (byVolume.isNotEmpty) {
    if (orderedVolumes.isNotEmpty) {
      buffer
        ..write('# 未分卷')
        ..write('\n\n');
    }
    final rest = <Chapter>[];
    for (final list in byVolume.values) {
      rest.addAll(list);
    }
    for (final chapter in _sortedChapters(rest)) {
      _writeMarkdownChapter(buffer, chapter);
    }
  }
  return buffer.toString();
}

void _writeMarkdownChapter(StringBuffer buffer, Chapter chapter) {
  buffer
    ..write('## ')
    ..write(_titleOr(chapter.title, '未命名章节'))
    ..write('\n\n');
  final body = chapter.content.trim();
  if (body.isNotEmpty) {
    buffer
      ..write(body)
      ..write('\n\n');
  }
}

/// 导出为合集 TXT（卷标题居中一行，章标题一行，正文按 [paragraphIndent] 决定是否缩进）。
///
/// 卷标题按显示宽度居中（汉字算两格），章标题独占一行，正文段首默认补两个全角空格。
/// [includeBookInfo] 为真时在文件开头写入书名、作者（如有）与简介（如有）。
/// 输出是给人读的纯文本，回读靠 [parseNovelText] 的 `第X章` / `#` 规则。
String exportPlainText(
  Book book,
  List<Volume> volumes,
  List<Chapter> chapters, {
  bool paragraphIndent = true,
  bool includeBookInfo = false,
}) {
  final buffer = StringBuffer();
  if (includeBookInfo) {
    buffer
      ..write(_titleOr(book.title, '未命名作品'))
      ..write('\n');
    final author = book.author.trim();
    if (author.isNotEmpty) {
      buffer
        ..write('作者：$author')
        ..write('\n');
    }
    final synopsis = book.synopsis.trim();
    if (synopsis.isNotEmpty) {
      buffer
        ..write('\n')
        ..write(synopsis)
        ..write('\n');
    }
    buffer.write('\n====================\n\n');
  }
  final byVolume = <String, List<Chapter>>{};
  for (final chapter in chapters) {
    byVolume.putIfAbsent(chapter.volumeId, () => <Chapter>[]).add(chapter);
  }

  final orderedVolumes = <Volume>[...volumes]
    ..sort((a, b) {
      final byIndex = a.sortIndex.compareTo(b.sortIndex);
      return byIndex != 0 ? byIndex : a.title.compareTo(b.title);
    });

  for (final volume in orderedVolumes) {
    final list = byVolume.remove(volume.id);
    if (list == null || list.isEmpty) continue;
    buffer
      ..write(_centerLine(_titleOr(volume.title, '未命名卷')))
      ..write('\n\n');
    for (final chapter in _sortedChapters(list)) {
      _writePlainChapter(buffer, chapter, paragraphIndent);
    }
  }

  if (byVolume.isNotEmpty) {
    if (orderedVolumes.isNotEmpty) {
      buffer
        ..write(_centerLine('未分卷'))
        ..write('\n\n');
    }
    final rest = <Chapter>[];
    for (final list in byVolume.values) {
      rest.addAll(list);
    }
    for (final chapter in _sortedChapters(rest)) {
      _writePlainChapter(buffer, chapter, paragraphIndent);
    }
  }
  return buffer.toString();
}

void _writePlainChapter(StringBuffer buffer, Chapter chapter, bool indent) {
  buffer
    ..write(_titleOr(chapter.title, '未命名章节'))
    ..write('\n\n');
  final body = chapter.content.trim();
  if (body.isEmpty) return;
  buffer
    ..write(indent ? applyParagraphIndent(body) : body)
    ..write('\n\n');
}

List<Chapter> _sortedChapters(List<Chapter> chapters) {
  final sorted = <Chapter>[...chapters];
  sorted.sort((a, b) {
    final byIndex = a.sortIndex.compareTo(b.sortIndex);
    return byIndex != 0 ? byIndex : a.title.compareTo(b.title);
  });
  return sorted;
}

String _titleOr(String title, String fallback) {
  final trimmed = title.trim();
  return trimmed.isEmpty ? fallback : trimmed;
}

String _centerLine(String text, {int width = 36}) {
  final display = _displayWidth(text);
  if (display >= width) return text;
  final pad = (width - display) ~/ 2;
  return '${List<String>.filled(pad, ' ').join()}$text';
}

int _displayWidth(String text) {
  var total = 0;
  for (final rune in text.runes) {
    total += rune > 0x2E80 ? 2 : 1;
  }
  return total;
}

// ---------------------------------------------------------------------------
// 内部工具
// ---------------------------------------------------------------------------

class _Line {
  const _Line(this.text, this.sep);

  final String text;
  final String sep;
}

/// 按行切分，同时保留每行原本的换行串（`\n` / `\r\n` / `\r`），拼回去等于原文。
List<_Line> _splitLines(String text) {
  final out = <_Line>[];
  final n = text.length;
  var i = 0;
  while (i <= n) {
    final start = i;
    while (i < n && text.codeUnitAt(i) != 0x0A && text.codeUnitAt(i) != 0x0D) {
      i++;
    }
    final body = text.substring(start, i);
    final sepStart = i;
    while (i < n &&
        (text.codeUnitAt(i) == 0x0A || text.codeUnitAt(i) == 0x0D)) {
      i++;
    }
    out.add(_Line(body, text.substring(sepStart, i)));
    if (i >= n) break;
  }
  return out;
}

/// 逐行变换，换行原样保留。
String _mapLines(String text, String Function(String line) transform) {
  final buffer = StringBuffer();
  final n = text.length;
  var i = 0;
  while (i <= n) {
    final start = i;
    while (i < n && text.codeUnitAt(i) != 0x0A && text.codeUnitAt(i) != 0x0D) {
      i++;
    }
    buffer.write(transform(text.substring(start, i)));
    if (i >= n) break;
    final sepStart = i;
    while (i < n &&
        (text.codeUnitAt(i) == 0x0A || text.codeUnitAt(i) == 0x0D)) {
      i++;
    }
    buffer.write(text.substring(sepStart, i));
  }
  return buffer.toString();
}

({int level, String title})? _markdownHeading(String text) {
  var hashes = 0;
  while (hashes < text.length &&
      hashes < 6 &&
      text.codeUnitAt(hashes) == 0x23) {
    hashes++;
  }
  if (hashes == 0) return null;
  final title = text.substring(hashes).trim();
  if (title.isEmpty) return null;
  return (level: hashes, title: title);
}

bool _looksNumbered(String text) =>
    _numberedHeading.hasMatch(text) || _englishHeading.hasMatch(text);

/// 判断一行能不能当章节标题；返回去掉 Markdown 井号后的标题文本。
String? _chapterHeading(String rawLine, {required bool hasDeepHeading}) {
  final text = rawLine.trim();
  if (text.isEmpty || text.length > _maxHeadingLength) return null;
  final markdown = _markdownHeading(text);
  if (markdown != null) {
    // 同时存在 ## 时，# 默认是卷标题；但它自己看着像章（# 第一章）时照章处理
    if (markdown.level == 1 &&
        hasDeepHeading &&
        !_looksNumbered(markdown.title)) {
      return null;
    }
    return markdown.title;
  }
  if (_numberedHeading.hasMatch(text)) return text;
  if (_englishHeading.hasMatch(text)) return text;
  return null;
}

String _deriveBookTitle({
  required List<_Line> lines,
  required String fallbackTitle,
  String? fileName,
}) {
  if (fallbackTitle.isNotEmpty) return fallbackTitle;
  final fromFile = _fileNameBase(fileName);
  if (fromFile.isNotEmpty) return fromFile;
  for (final line in lines) {
    final text = line.text.trim();
    if (text.isEmpty) continue;
    // 首行本身就是章节标题时不当书名用
    if (_chapterHeading(text, hasDeepHeading: true) != null) break;
    final markdown = _markdownHeading(text);
    final title = markdown != null ? markdown.title : text;
    return _takeRunes(title, 40).trim();
  }
  return '未命名';
}

String _fileNameBase(String? fileName) {
  var name = fileName?.trim() ?? '';
  if (name.isEmpty) return '';
  final slash = name.lastIndexOf('/');
  final backslash = name.lastIndexOf(r'\');
  final cut = slash > backslash ? slash : backslash;
  if (cut >= 0 && cut + 1 < name.length) name = name.substring(cut + 1);
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  return name.trim();
}

String _takeRunes(String text, int count) {
  if (count <= 0) return '';
  final runes = text.runes.toList(growable: false);
  if (runes.length <= count) return text;
  return String.fromCharCodes(runes.sublist(0, count));
}
