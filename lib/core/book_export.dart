/// 书籍导出打包逻辑：纯 Dart 实现，不依赖 Flutter 或文件系统，便于单测验证。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../data/models.dart';
import 'novel_format.dart';

/// 支持的书籍导出格式。
enum BookExportFormat {
  txt('合集 TXT', 'txt', '单文件纯文本，卷名居中、章节顺排，适合阅读器与投稿'),
  markdown('单文件 Markdown', 'md', '卷标题 #、章标题 ##，可直接再导入或用 Markdown 工具编辑'),
  splitTxtZip('分章 TXT 打包', 'zip', '按分卷目录拆分，每章独立 .txt 文件并打包为 ZIP'),
  splitMarkdownZip('分章 Markdown 打包', 'zip', '按分卷目录拆分，每章独立 .md 文件并打包为 ZIP');

  const BookExportFormat(this.label, this.extension, this.description);

  final String label;
  final String extension;
  final String description;

  bool get isZip => this == splitTxtZip || this == splitMarkdownZip;
  bool get isTxt => this == txt || this == splitTxtZip;
}

/// 书籍导出选项。
class BookExportOptions {
  const BookExportOptions({
    this.format = BookExportFormat.txt,
    this.volumeId,
    this.includeBookInfo = true,
    this.paragraphIndent = true,
    this.includeEmptyChapters = false,
  });

  final BookExportFormat format;

  /// 为 null 时导出整本书；非空时仅导出对应分卷。
  final String? volumeId;

  /// 是否附带书名、作者与简介（Markdown 单文件为前言简介以保持往返导入）。
  final bool includeBookInfo;

  /// TXT 导出时是否为正文段落自动补两个全角空格缩进。
  final bool paragraphIndent;

  /// 是否包含正文为空的章节。
  final bool includeEmptyChapters;

  BookExportOptions copyWith({
    BookExportFormat? format,
    String? volumeId,
    bool clearVolumeId = false,
    bool? includeBookInfo,
    bool? paragraphIndent,
    bool? includeEmptyChapters,
  }) => BookExportOptions(
    format: format ?? this.format,
    volumeId: clearVolumeId ? null : (volumeId ?? this.volumeId),
    includeBookInfo: includeBookInfo ?? this.includeBookInfo,
    paragraphIndent: paragraphIndent ?? this.paragraphIndent,
    includeEmptyChapters: includeEmptyChapters ?? this.includeEmptyChapters,
  );
}

/// 导出统计预览。
class BookExportStats {
  const BookExportStats({
    required this.volumeCount,
    required this.chapterCount,
    required this.skippedEmptyChapters,
    required this.wordCount,
  });

  final int volumeCount;
  final int chapterCount;
  final int skippedEmptyChapters;
  final int wordCount;
}

/// 打包完成的书籍导出产物。
class BookExportPayload {
  const BookExportPayload({
    required this.fileName,
    required this.bytes,
    required this.text,
    required this.stats,
  });

  final String fileName;
  final Uint8List bytes;

  /// 单文件文本格式（TXT / Markdown）的完整字符串；ZIP 格式为 null。
  final String? text;
  final BookExportStats stats;
}

final RegExp _invalidFileChars = RegExp(r'[<>:"/\\|?*\x00-\x1F]+');
final RegExp _multiSpaces = RegExp(r'\s+');

/// 清洗导出文件名或 ZIP 内部条目名，移除各平台非法路径字符。
String sanitizeExportFileName(
  String raw, {
  String fallback = '未命名作品',
  int maxRunes = 80,
}) {
  var clean = raw
      .replaceAll(_invalidFileChars, '_')
      .replaceAll(_multiSpaces, ' ')
      .trim();
  while (clean.startsWith('.')) {
    clean = clean.substring(1).trimLeft();
  }
  while (clean.endsWith('.') || clean.endsWith(' ')) {
    clean = clean.substring(0, clean.length - 1);
  }
  if (clean.isEmpty) return fallback;
  final runes = clean.runes.toList(growable: false);
  if (runes.length > maxRunes) {
    clean = String.fromCharCodes(runes.sublist(0, maxRunes)).trimRight();
  }
  return clean.isEmpty ? fallback : clean;
}

({Volume? selectedVolume, List<Volume> volumes, List<Chapter> chapters, int skippedEmpty})
_selectScope(
  List<Volume> allVolumes,
  List<Chapter> allChapters,
  BookExportOptions options,
) {
  final orderedVolumes = <Volume>[...allVolumes]
    ..sort((a, b) {
      final byIndex = a.sortIndex.compareTo(b.sortIndex);
      return byIndex != 0 ? byIndex : a.title.compareTo(b.title);
    });

  Volume? selectedVolume;
  final targetId = options.volumeId?.trim();
  final List<Volume> scopedVolumes;
  final Iterable<Chapter> scopedChapters;
  if (targetId != null && targetId.isNotEmpty) {
    for (final v in orderedVolumes) {
      if (v.id == targetId) {
        selectedVolume = v;
        break;
      }
    }
    if (selectedVolume == null) {
      return (
        selectedVolume: null,
        volumes: const <Volume>[],
        chapters: const <Chapter>[],
        skippedEmpty: 0,
      );
    }
    scopedVolumes = <Volume>[selectedVolume];
    scopedChapters = allChapters.where((c) => c.volumeId == selectedVolume!.id);
  } else {
    scopedVolumes = orderedVolumes;
    scopedChapters = allChapters;
  }

  final included = <Chapter>[];
  var skipped = 0;
  for (final chapter in scopedChapters) {
    if (!options.includeEmptyChapters && chapter.content.trim().isEmpty) {
      skipped++;
      continue;
    }
    included.add(chapter);
  }
  included.sort((a, b) {
    final byIndex = a.sortIndex.compareTo(b.sortIndex);
    return byIndex != 0 ? byIndex : a.title.compareTo(b.title);
  });

  return (
    selectedVolume: selectedVolume,
    volumes: scopedVolumes,
    chapters: included,
    skippedEmpty: skipped,
  );
}

/// 计算当前导出选项下的预计卷数、章数、跳过空章数与总字数。
BookExportStats countBookExportStats(
  Book book,
  List<Volume> volumes,
  List<Chapter> chapters,
  BookExportOptions options,
) {
  final scope = _selectScope(volumes, chapters, options);
  return _statsFor(scope.volumes, scope.chapters, scope.skippedEmpty);
}

BookExportStats _statsFor(
  List<Volume> volumes,
  List<Chapter> chapters,
  int skippedEmpty,
) {
  final volumeIds = <String>{for (final v in volumes) v.id};
  final nonEmptyVolumes = <String>{};
  var words = 0;
  for (final chapter in chapters) {
    words += countWords(chapter.content);
    nonEmptyVolumes.add(
      volumeIds.contains(chapter.volumeId) ? chapter.volumeId : '__orphan__',
    );
  }
  return BookExportStats(
    volumeCount: nonEmptyVolumes.length,
    chapterCount: chapters.length,
    skippedEmptyChapters: skippedEmpty,
    wordCount: words,
  );
}

/// 按 [options] 生成可直接落盘或复制的书籍导出产物。
BookExportPayload buildBookExportPayload(
  Book book,
  List<Volume> volumes,
  List<Chapter> chapters,
  BookExportOptions options,
) {
  final scope = _selectScope(volumes, chapters, options);
  final stats = _statsFor(scope.volumes, scope.chapters, scope.skippedEmpty);
  final bookBase = sanitizeExportFileName(book.title, fallback: '未命名作品');
  final baseName = scope.selectedVolume == null
      ? bookBase
      : '$bookBase-${sanitizeExportFileName(scope.selectedVolume!.title, fallback: '未命名卷', maxRunes: 40)}';

  switch (options.format) {
    case BookExportFormat.txt:
      final content = exportPlainText(
        book,
        scope.volumes,
        scope.chapters,
        paragraphIndent: options.paragraphIndent,
        includeBookInfo: options.includeBookInfo,
      );
      return BookExportPayload(
        fileName: '$baseName.txt',
        bytes: Uint8List.fromList(utf8.encode(content)),
        text: content,
        stats: stats,
      );
    case BookExportFormat.markdown:
      final content = exportMarkdown(
        book,
        scope.volumes,
        scope.chapters,
        includeSynopsis: options.includeBookInfo,
      );
      return BookExportPayload(
        fileName: '$baseName.md',
        bytes: Uint8List.fromList(utf8.encode(content)),
        text: content,
        stats: stats,
      );
    case BookExportFormat.splitTxtZip:
    case BookExportFormat.splitMarkdownZip:
      final isMarkdown = options.format == BookExportFormat.splitMarkdownZip;
      final ext = isMarkdown ? 'md' : 'txt';
      final archive = _buildSplitArchive(
        book: book,
        volumes: scope.volumes,
        chapters: scope.chapters,
        singleVolume: scope.selectedVolume != null,
        selectedVolume: scope.selectedVolume,
        options: options,
        stats: stats,
        isMarkdown: isMarkdown,
        ext: ext,
      );
      final encoded = ZipEncoder().encode(archive);
      return BookExportPayload(
        fileName: '$baseName-分章$ext.zip',
        bytes: Uint8List.fromList(encoded),
        text: null,
        stats: stats,
      );
  }
}

Archive _buildSplitArchive({
  required Book book,
  required List<Volume> volumes,
  required List<Chapter> chapters,
  required bool singleVolume,
  required Volume? selectedVolume,
  required BookExportOptions options,
  required BookExportStats stats,
  required bool isMarkdown,
  required String ext,
}) {
  final archive = Archive();
  final usedPaths = <String>{};

  void addText(String desiredPath, String content) {
    final unique = _uniqueArchivePath(desiredPath, usedPaths);
    usedPaths.add(unique);
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(unique, bytes.length, bytes));
  }

  if (options.includeBookInfo) {
    final info = _buildInfoDocument(
      book: book,
      selectedVolume: selectedVolume,
      stats: stats,
      isMarkdown: isMarkdown,
    );
    if (info.isNotEmpty) {
      addText('00_作品简介.$ext', info);
    }
  }

  final byVolume = <String, List<Chapter>>{};
  for (final chapter in chapters) {
    byVolume.putIfAbsent(chapter.volumeId, () => <Chapter>[]).add(chapter);
  }

  final volWidth = volumes.length >= 100 ? 3 : 2;
  var volOrdinal = 0;

  void writeChapterList(String dirPrefix, List<Chapter> list) {
    final chWidth = list.length >= 100 ? 3 : 2;
    for (var i = 0; i < list.length; i++) {
      final chapter = list[i];
      final num = '${i + 1}'.padLeft(chWidth, '0');
      final title = chapter.title.trim().isEmpty
          ? '未命名章节'
          : chapter.title.trim();
      final safeTitle = sanitizeExportFileName(
        title,
        fallback: '未命名章节',
        maxRunes: 60,
      );
      final bodyRaw = chapter.content.trim();
      final body = isMarkdown
          ? (bodyRaw.isEmpty ? '' : '$bodyRaw\n')
          : (bodyRaw.isEmpty
                ? ''
                : '${options.paragraphIndent ? applyParagraphIndent(bodyRaw) : bodyRaw}\n');
      final content = isMarkdown ? '# $title\n\n$body' : '$title\n\n$body';
      addText('$dirPrefix${num}_$safeTitle.$ext', content);
    }
  }

  for (final volume in volumes) {
    final list = byVolume.remove(volume.id);
    if (list == null || list.isEmpty) continue;
    volOrdinal++;
    if (singleVolume) {
      writeChapterList('', list);
    } else {
      final num = '$volOrdinal'.padLeft(volWidth, '0');
      final safeVol = sanitizeExportFileName(
        volume.title,
        fallback: '未命名卷',
        maxRunes: 50,
      );
      writeChapterList('${num}_$safeVol/', list);
    }
  }

  if (byVolume.isNotEmpty) {
    final rest = <Chapter>[];
    for (final list in byVolume.values) {
      rest.addAll(list);
    }
    rest.sort((a, b) {
      final byIndex = a.sortIndex.compareTo(b.sortIndex);
      return byIndex != 0 ? byIndex : a.title.compareTo(b.title);
    });
    writeChapterList(volumes.isNotEmpty && !singleVolume ? '未分卷/' : '', rest);
  }

  return archive;
}

String _buildInfoDocument({
  required Book book,
  required Volume? selectedVolume,
  required BookExportStats stats,
  required bool isMarkdown,
}) {
  final title = book.title.trim().isEmpty ? '未命名作品' : book.title.trim();
  final author = book.author.trim();
  final genre = book.genre.trim();
  final synopsis = book.synopsis.trim();
  final buf = StringBuffer();
  if (isMarkdown) {
    buf.writeln('# $title');
    buf.writeln();
    if (selectedVolume != null) {
      buf.writeln('- 分卷：${selectedVolume.title.trim()}');
    }
    if (author.isNotEmpty) buf.writeln('- 作者：$author');
    if (genre.isNotEmpty) buf.writeln('- 类型：$genre');
    buf.writeln('- 统计：${stats.chapterCount} 章 · ${stats.wordCount} 字');
    if (synopsis.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('## 简介')
        ..writeln()
        ..writeln(synopsis);
    }
  } else {
    buf.writeln(title);
    if (selectedVolume != null) {
      buf.writeln('分卷：${selectedVolume.title.trim()}');
    }
    if (author.isNotEmpty) buf.writeln('作者：$author');
    if (genre.isNotEmpty) buf.writeln('类型：$genre');
    buf.writeln('统计：${stats.chapterCount} 章 · ${stats.wordCount} 字');
    if (synopsis.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('简介：')
        ..writeln(synopsis);
    }
  }
  return buf.toString();
}

String _uniqueArchivePath(String desired, Set<String> used) {
  if (!used.contains(desired)) return desired;
  final slash = desired.lastIndexOf('/');
  final dir = slash >= 0 ? desired.substring(0, slash + 1) : '';
  final file = slash >= 0 ? desired.substring(slash + 1) : desired;
  final dot = file.lastIndexOf('.');
  final stem = dot > 0 ? file.substring(0, dot) : file;
  final suffix = dot > 0 ? file.substring(dot) : '';
  var index = 2;
  while (true) {
    final candidate = '$dir$stem ($index)$suffix';
    if (!used.contains(candidate)) return candidate;
    index++;
  }
}
