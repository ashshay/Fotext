import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/chapter_ai_helper.dart' show stripChapterNumberPrefix;
import '../core/novel_format.dart' show cnNumber;
import '../ui/theme.dart' show dayKey;
import 'models.dart';
import 'store.dart';

/// 一部作品的完整工作台快照：书 + 分卷 + 章节（按 sortIndex 排好）。
class BookWorkspace {
  const BookWorkspace({
    required this.book,
    required this.volumes,
    required this.chapters,
  });

  final Book book;
  final List<Volume> volumes;
  final List<Chapter> chapters;

  List<Chapter> chaptersOf(String volumeId) =>
      chapters.where((c) => c.volumeId == volumeId).toList(growable: false);

  Chapter? get firstChapter => chapters.isEmpty ? null : chapters.first;

  int get totalWords => chapters.fold(0, (sum, c) => sum + c.wordCount);

  /// 这本书里当前所有章节的排序值上限：新章节排到最后。
  int get nextSortIndex => chapters.isEmpty ? 0 : chapters.last.sortIndex + 1;

  int get nextVolumeSortIndex =>
      volumes.isEmpty ? 0 : volumes.last.sortIndex + 1;
}

/// 书稿仓储：把 store 的原子操作拼成写作场景要用的动作。
///
/// 所有「字数」「今日码字」的记账都在这里做，UI 只负责喊一声保存，避免同一
/// 段增减去三个地方各算一次。
class BookRepo {
  BookRepo({required this.store, Directory? assetsRootOverride})
    : _assetsRootOverride = assetsRootOverride;

  final FotextStore store;
  final Directory? _assetsRootOverride;
  Directory? _cachedCoversRoot;

  /// 本地书籍封面根目录：`<appDocumentsDir>/book_covers`；在无平台通道的单测下返回 null。
  Future<Directory?> coverAssetsRoot() async {
    if (_assetsRootOverride != null) {
      if (!_assetsRootOverride.existsSync()) {
        _assetsRootOverride.createSync(recursive: true);
      }
      return _assetsRootOverride;
    }
    if (_cachedCoversRoot != null) return _cachedCoversRoot;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'book_covers'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _cachedCoversRoot = dir;
      return dir;
    } on Object {
      return null;
    }
  }

  /// 保存书籍封面字节，文件名带时间戳避免 Image.file 旧缓存串图，同时清理该书旧托管封面。
  Future<String> saveCoverBytes(
    String bookId,
    Uint8List bytes, {
    String ext = 'png',
    String? oldCoverPath,
  }) async {
    final root = await coverAssetsRoot();
    if (root == null || bytes.isEmpty) return '';
    final safeId = bookId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final safeExt = ext
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final finalExt = safeExt.isEmpty ? 'png' : safeExt;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final file = File(p.join(root.path, '${safeId}_$stamp.$finalExt'));
    await file.writeAsBytes(bytes, flush: true);
    if (oldCoverPath != null &&
        oldCoverPath.trim().isNotEmpty &&
        oldCoverPath != file.path) {
      await deleteManagedCover(oldCoverPath);
    }
    return file.path;
  }

  /// 仅删除位于书籍封面托管目录下的本地图片，绝不误删外部目录文件。
  Future<void> deleteManagedCover(String coverPath) async {
    final trimmed = coverPath.trim();
    if (trimmed.isEmpty) return;
    final root = await coverAssetsRoot();
    if (root == null) return;
    try {
      final rootAbs = p.canonicalize(root.path);
      final targetAbs = p.canonicalize(trimmed);
      if (!p.isWithin(rootAbs, targetAbs)) return;
      final file = File(targetAbs);
      if (file.existsSync()) await file.delete();
    } on Object {
      // 忽略清理失败，不影响主流程。
    }
  }

  /// 统一更新作品自定义封面（支持更换本地图片、清除封面图恢复默认渐变，以及切换封面配色）。
  Future<Book> updateBookCover(
    Book book, {
    Uint8List? imageBytes,
    String imageExt = 'png',
    bool clearImage = false,
    int? accentArgb,
  }) async {
    var nextCoverPath = book.coverPath;
    if (imageBytes != null && imageBytes.isNotEmpty) {
      final saved = await saveCoverBytes(
        book.id,
        imageBytes,
        ext: imageExt,
        oldCoverPath: book.coverPath,
      );
      if (saved.isNotEmpty) nextCoverPath = saved;
    } else if (clearImage) {
      await deleteManagedCover(book.coverPath);
      nextCoverPath = '';
    }
    final updated = book.copyWith(
      coverPath: nextCoverPath,
      accentArgb: accentArgb ?? book.accentArgb,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveBook(updated);
    return updated;
  }

  Future<List<Book>> books() => store.books();

  Future<Book?> book(String id) => store.book(id);

  Future<BookWorkspace?> workspace(String bookId) async {
    final book = await store.book(bookId);
    if (book == null) return null;
    final volumes = await store.volumes(bookId);
    final chapters = await store.chapters(bookId);
    return BookWorkspace(book: book, volumes: volumes, chapters: chapters);
  }

  /// 建一本新书，顺带给它一个空卷。
  ///
  /// [withFirstChapter] 为 false 时不再塞一个空的「第一章」——导入整本
  /// Markdown / TXT 时用得到，否则导进来的第一件事就是删掉这个空章。
  Future<Book> createBook({
    required String title,
    String author = '',
    String synopsis = '',
    String genre = '',
    int? accentArgb,
    int dailyGoal = 2000,
    String styleNote = '',
    String povNote = '',
    String worldNote = '',
    bool withFirstChapter = true,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final palette = coverPalette;
    final book = Book(
      id: newId('book'),
      title: title.trim().isEmpty ? '未命名作品' : title.trim(),
      author: author,
      synopsis: synopsis,
      genre: genre,
      accentArgb:
          accentArgb ?? palette[DateTime.now().microsecond % palette.length],
      dailyGoal: dailyGoal,
      styleNote: styleNote,
      povNote: povNote,
      worldNote: worldNote,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveBook(book);
    final volume = Volume(
      id: newId('vol'),
      bookId: book.id,
      title: '第一卷',
      sortIndex: 0,
    );
    await store.saveVolume(volume);
    if (withFirstChapter) {
      await createChapter(
        bookId: book.id,
        volumeId: volume.id,
        title: '第一章',
        sortIndex: 0,
      );
    }
    return book;
  }

  Future<void> saveBook(Book book) => store.saveBook(
    book.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
  );

  Future<void> deleteBook(String id) async {
    final existing = await store.book(id);
    await store.deleteBook(id);
    if (existing != null && existing.coverPath.isNotEmpty) {
      await deleteManagedCover(existing.coverPath);
    }
  }

  Future<Volume> createVolume(String bookId, {String? title}) async {
    final volumes = await store.volumes(bookId);
    final next = volumes.isEmpty ? 0 : volumes.last.sortIndex + 1;
    final volume = Volume(
      id: newId('vol'),
      bookId: bookId,
      title: (title == null || title.trim().isEmpty)
          ? '第${_cnNumber(next + 1)}卷'
          : title.trim(),
      sortIndex: next,
    );
    await store.saveVolume(volume);
    return volume;
  }

  Future<Chapter> createChapter({
    required String bookId,
    required String volumeId,
    String? title,
    int? sortIndex,
    String content = '',
  }) async {
    final chapters = await store.chapters(bookId);
    final next =
        sortIndex ?? (chapters.isEmpty ? 0 : chapters.last.sortIndex + 1);
    final now = DateTime.now().millisecondsSinceEpoch;
    final chapter = Chapter(
      id: newId('ch'),
      bookId: bookId,
      volumeId: volumeId,
      title: (title == null || title.trim().isEmpty)
          ? '第${_cnNumber(next + 1)}章'
          : title.trim(),
      content: content,
      sortIndex: next,
      wordCount: countWords(content),
      createdAt: now,
      updatedAt: now,
    );
    await store.saveChapter(chapter);
    await _touchBook(bookId);
    return chapter;
  }

  /// 保存正文。返回实际落盘的章节对象（带新字数与光标锚点）。
  ///
  /// [countTowardsToday] 为 true 时把正增量记进当天的码字统计；撤销回退造成的
  /// 负增量只扣全书字数，不动今日打卡（写作软件按净增记今日，写回去不算进度）。
  Future<Chapter> saveChapterContent(
    Chapter chapter,
    String content, {
    int? cursorOffset,
    bool countTowardsToday = true,
  }) async {
    final words = countWords(content);
    final delta = words - chapter.wordCount;
    final updated = chapter.copyWith(
      content: content,
      wordCount: words,
      cursorOffset: cursorOffset ?? chapter.cursorOffset,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveChapter(updated);
    if (delta != 0) {
      if (countTowardsToday && delta > 0) {
        await store.addWritingChars(dayKey(DateTime.now()), delta);
      }
      final book = await store.book(chapter.bookId);
      if (book != null) {
        final total = (book.wordCount + delta).clamp(0, 1 << 40);
        await store.saveBook(
          book.copyWith(wordCount: total, updatedAt: updated.updatedAt),
        );
      }
    }
    return updated;
  }

  Future<void> saveChapterMeta(Chapter chapter) async {
    await store.saveChapter(
      chapter.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
    );
    await _touchBook(chapter.bookId);
  }

  Future<void> deleteChapter(Chapter chapter) async {
    await store.deleteChapter(chapter.id);
    final book = await store.book(chapter.bookId);
    if (book != null) {
      final total = (book.wordCount - chapter.wordCount).clamp(0, 1 << 40);
      await store.saveBook(
        book.copyWith(
          wordCount: total,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  /// 把一章挪到另一卷（章节拖拽 / 卷内重排都走它）。
  Future<void> moveChapter(
    Chapter chapter, {
    required String volumeId,
    required int sortIndex,
  }) async {
    await store.saveChapter(
      chapter.copyWith(volumeId: volumeId, sortIndex: sortIndex),
    );
  }

  Future<void> reorderChapters(List<Chapter> ordered) async {
    for (var i = 0; i < ordered.length; i++) {
      final chapter = ordered[i];
      if (chapter.sortIndex == i) continue;
      await store.saveChapter(chapter.copyWith(sortIndex: i));
    }
  }

  /// 将多章按顺序合并到第一选中章中：合并前先给首章拍一张历史快照，其余章删除并重算全书字数。
  Future<Chapter?> mergeChapters(List<Chapter> selected) async {
    if (selected.length < 2) return selected.firstOrNull;
    final ordered = <Chapter>[...selected]
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    final primary = ordered.first;
    final rest = ordered.skip(1).toList(growable: false);
    if (primary.content.trim().isNotEmpty) {
      await snapshot(primary, label: '合并章节前', skipIfSame: false);
    }
    final parts = <String>[
      if (primary.content.trim().isNotEmpty) primary.content.trimRight(),
      for (final ch in rest)
        if (ch.content.trim().isNotEmpty) ch.content.trim(),
    ];
    final mergedContent = parts.join('\n\n');
    final saved = await saveChapterContent(
      primary,
      mergedContent,
      countTowardsToday: false,
    );
    for (final ch in rest) {
      await store.deleteChapter(ch.id);
    }
    await recomputeBookWords(primary.bookId);
    return saved;
  }

  /// 批量移动章节到指定分卷末尾。
  Future<void> moveChaptersToVolume(
    String bookId,
    List<Chapter> chapters,
    String targetVolumeId,
  ) async {
    if (chapters.isEmpty) return;
    final all = await store.chapters(bookId);
    var nextIndex = 0;
    for (final ch in all) {
      if (ch.sortIndex >= nextIndex) nextIndex = ch.sortIndex + 1;
    }
    final ordered = <Chapter>[...chapters]
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    for (final ch in ordered) {
      await store.saveChapter(
        ch.copyWith(volumeId: targetVolumeId, sortIndex: nextIndex++),
      );
    }
    await _touchBook(bookId);
  }

  /// 按当前顺序重新编号整本书或指定分卷的章节标题（保留原有副标题，格式「第X章 副标题」）。
  Future<int> renumberChapters(String bookId, {String? volumeId}) async {
    final all = await store.chapters(bookId);
    final volumes = await store.volumes(bookId);
    final volumeOrder = <String, int>{
      for (var i = 0; i < volumes.length; i++) volumes[i].id: i,
    };
    final targets =
        all
            .where((c) => volumeId == null || c.volumeId == volumeId)
            .toList(growable: true)
          ..sort((a, b) {
            final va = volumeOrder[a.volumeId] ?? 1 << 20;
            final vb = volumeOrder[b.volumeId] ?? 1 << 20;
            if (va != vb) return va.compareTo(vb);
            return a.sortIndex.compareTo(b.sortIndex);
          });
    var changed = 0;
    for (var i = 0; i < targets.length; i++) {
      final ch = targets[i];
      final prefix = '第${cnNumber(i + 1)}章';
      final sub = stripChapterNumberPrefix(ch.title);
      final nextTitle = sub.isEmpty ? prefix : '$prefix $sub';
      if (nextTitle != ch.title) {
        await store.saveChapter(ch.copyWith(title: nextTitle));
        changed++;
      }
    }
    if (changed > 0) await _touchBook(bookId);
    return changed;
  }

  Future<void> renameVolume(Volume volume, String title) =>
      store.saveVolume(volume.copyWith(title: title));

  /// 删除一个分卷。
  ///
  /// 当 [moveChaptersToVolumeId] 指向本书的另一个有效分卷时，先将本卷章节按顺序
  /// 移入目标分卷末尾再删除空卷；否则一并删除本卷内的所有章节、快照与批注。
  Future<void> deleteVolume(
    Volume volume, {
    String? moveChaptersToVolumeId,
  }) async {
    final targetId = moveChaptersToVolumeId?.trim();
    if (targetId != null && targetId.isNotEmpty) {
      if (targetId == volume.id) {
        throw ArgumentError('目标分卷不能是要删除的同一卷');
      }
      final volumes = await store.volumes(volume.bookId);
      final exists = volumes.any((v) => v.id == targetId);
      if (!exists) {
        throw ArgumentError('找不到用于承接章节的目标分卷');
      }
      final allChapters = await store.chapters(volume.bookId);
      final moving = allChapters
          .where((c) => c.volumeId == volume.id)
          .toList(growable: false);
      if (moving.isNotEmpty) {
        var nextIndex = 0;
        for (final chapter in allChapters) {
          if (chapter.volumeId != volume.id && chapter.sortIndex >= nextIndex) {
            nextIndex = chapter.sortIndex + 1;
          }
        }
        for (final chapter in moving) {
          await store.saveChapter(
            chapter.copyWith(volumeId: targetId, sortIndex: nextIndex++),
          );
        }
      }
    }
    await store.deleteVolume(volume.id);
    await recomputeBookWords(volume.bookId);
  }

  Future<List<LoreCard>> loreCards(String bookId) => store.loreCards(bookId);

  Future<void> saveLoreCard(LoreCard card) => store.saveLoreCard(card);

  Future<void> deleteLoreCard(String id) => store.deleteLoreCard(id);

  Future<List<Annotation>> annotationsOfChapter(String chapterId) =>
      store.annotationsOfChapter(chapterId);

  Future<List<Annotation>> annotationsOfBook(String bookId) =>
      store.annotationsOfBook(bookId);

  Future<void> saveAnnotation(Annotation annotation) =>
      store.saveAnnotation(annotation);

  Future<void> deleteAnnotation(String id) => store.deleteAnnotation(id);

  Future<List<ChapterSnapshot>> snapshots(String chapterId) =>
      store.snapshots(chapterId);

  /// 拍一张历史快照。内容与最新章节完全一样时跳过，避免时间轴被自动保存灌满。
  Future<ChapterSnapshot?> snapshot(
    Chapter chapter, {
    String label = '',
    bool skipIfSame = true,
  }) async {
    final existing = await store.snapshots(chapter.id);
    if (skipIfSame &&
        existing.isNotEmpty &&
        existing.first.content == chapter.content) {
      return null;
    }
    final shot = ChapterSnapshot(
      id: newId('snap'),
      chapterId: chapter.id,
      content: chapter.content,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      label: label,
      wordCount: chapter.wordCount,
    );
    await store.addSnapshot(shot);
    await store.trimSnapshots(chapter.id);
    return shot;
  }

  Future<void> restoreSnapshot(Chapter chapter, ChapterSnapshot shot) async {
    await snapshot(chapter, label: '回滚前', skipIfSame: false);
    await saveChapterContent(chapter, shot.content, countTowardsToday: false);
  }

  Future<List<Spark>> sparks() => store.sparks();

  Future<Spark> addSpark(
    String text, {
    String tag = '',
    String bookId = '',
  }) async {
    final spark = Spark(
      id: newId('spark'),
      text: text.trim(),
      tag: tag.trim(),
      bookId: bookId,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveSpark(spark);
    return spark;
  }

  Future<void> deleteSpark(String id) => store.deleteSpark(id);

  /// 直接覆盖一枚灵感（改标签、改文字都走它）。
  Future<void> saveSpark(Spark spark) => store.saveSpark(spark);

  /// 把一枚灵感收进某本书（只记归属，正文留空等用户自己扩写）。
  Future<void> saveSparkFor(Spark spark, String bookId) =>
      store.saveSpark(spark.copyWith(bookId: bookId));

  Future<List<PromptCard>> prompts() async {
    final existing = await store.prompts();
    final existingIds = {for (final p in existing) p.id};
    var seeded = false;
    if (existing.where((p) => p.builtin && p.kind != PromptKind.system).isEmpty) {
      for (final card in builtinPromptCards) {
        if (!existingIds.contains(card.id)) {
          await store.savePrompt(card);
          seeded = true;
        }
      }
    }
    if (existing.where((p) => p.kind == PromptKind.system).isEmpty) {
      for (final card in builtinSystemPromptCards) {
        if (!existingIds.contains(card.id)) {
          await store.savePrompt(card);
          seeded = true;
        }
      }
    }
    return seeded ? store.prompts() : existing;
  }

  Future<void> savePrompt(PromptCard card) => store.savePrompt(card);

  Future<void> deletePrompt(String id) => store.deletePrompt(id);

  Future<List<WritingDay>> writingDays({int days = 180}) =>
      store.writingDays(days: days);

  /// 今日净增字数。
  Future<int> todayWords() async {
    final days = await store.writingDays(days: 3);
    final key = dayKey(DateTime.now());
    for (final day in days) {
      if (day.day == key) return day.chars;
    }
    return 0;
  }

  /// 全书字数重算（删卷、导入后校正缓存）。
  Future<void> recomputeBookWords(String bookId) async {
    final chapters = await store.chapters(bookId);
    final total = chapters.fold(0, (sum, c) => sum + c.wordCount);
    final book = await store.book(bookId);
    if (book != null) {
      await store.saveBook(
        book.copyWith(
          wordCount: total,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  Future<void> _touchBook(String bookId) async {
    final book = await store.book(bookId);
    if (book == null) return;
    await store.saveBook(
      book.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  /// 书籍默认梯度封面的精选色板（新建作品与自定义封面配色共用）。
  static const coverPalette = <int>[
    0xFF4E9EF5,
    0xFF7C6BF5,
    0xFFE06C9F,
    0xFFF29F3F,
    0xFF3FB98A,
    0xFF5AB0C9,
    0xFFB07CE8,
    0xFFE0574E,
    0xFF2D7D9A,
    0xFF5C7CFA,
    0xFFD97757,
    0xFF4B8B6F,
  ];
}

String _cnNumber(int value) {
  const digits = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
  if (value <= 0) return '$value';
  if (value < 10) return digits[value];
  if (value < 20) return value == 10 ? '十' : '十${digits[value % 10]}';
  if (value < 100) {
    final tens = value ~/ 10;
    final ones = value % 10;
    return '${digits[tens]}十${ones == 0 ? '' : digits[ones]}';
  }
  return '$value';
}

/// 预置技能卡：古风冷峻打斗、悬疑慢热铺垫、毒舌主编审稿……
const builtinPromptCards = <PromptCard>[
  PromptCard(
    id: 'builtin-skill-fight',
    title: '古风冷峻打斗',
    body:
        '用冷峻克制的笔法写一段打斗：不写招式名，写速度、重量与呼吸；'
        '每三句至少一个短句；避免形容词堆叠；收在对手的一个细微破绽上。',
    kind: PromptKind.skill,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-skill-suspense',
    title: '悬疑慢热铺垫',
    body:
        '用慢热的节奏铺垫一段悬疑：先给三处看似无关的日常细节，'
        '让其中一处与后文呼应；不直接点明危险，只让读者觉得不对劲。',
    kind: PromptKind.skill,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-skill-editor',
    title: '毒舌主编审稿找茬',
    body:
        '以毒舌但专业的主编口吻审这一章：先夸一句真的优点，'
        '再逐条点出逻辑漏洞、人物动机不足与节奏拖沓，最后给三条可执行的修改建议。',
    kind: PromptKind.skill,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-skill-dialogue',
    title: '润色对白',
    body:
        '只改这一段的对话：去掉解释性的语气词，让每个人的说话方式可区分，'
        '不要增加新的情节信息。',
    kind: PromptKind.skill,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-skill-expand',
    title: '扩写环境与心理',
    body:
        '在不改变情节走向的前提下扩写这段：补三处环境细节（其中一处要能暗示人物心理），'
        '补一段限知视角下的内心活动，不要写人物的决定。',
    kind: PromptKind.skill,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-style-classical',
    title: '古风样章',
    body:
        '灯花落了一层灰，他伸手拨了一拨，指腹被烫得缩回去。'
        '窗外雪压得竹枝低下去，像谁把话说了一半。',
    kind: PromptKind.style,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-style-modern',
    title: '都市轻快样章',
    body:
        '她把外卖袋往桌上一放，先是叹气，然后才开始算这个月的账。'
        '手机震了一下，她看了一眼，又把屏幕翻过去扣在桌上。',
    kind: PromptKind.style,
    builtin: true,
  ),
];

/// 预置系统提示词模板（酒馆与长篇写作均可一键套用）。
const builtinSystemPromptCards = <PromptCard>[
  PromptCard(
    id: 'builtin-sys-tavern-narrative',
    title: '酒馆 · 沉浸中文叙事',
    body:
        '你正在进行沉浸式长篇中文角色扮演。请严格贴合 {{char}} 的人设、性格、'
        '说话习惯与当前场景，细腻描写动作、神态、环境细节与对话；'
        '不要替 {{user}} 做决定、说台词或描写内心；不要跳出角色解释规则。',
    kind: PromptKind.system,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-sys-tavern-restrained',
    title: '酒馆 · 冷峻克制白描',
    body:
        '以冷峻克制的中文小说笔法扮演 {{char}} 与 {{user}} 互动。'
        '少用廉价形容词与心理说教，多用动作、停顿、环境细节和潜台词推进张力；'
        '严禁替 {{user}} 行动、发言或总结道理。',
    kind: PromptKind.system,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-sys-tavern-casual',
    title: '酒馆 · 轻快日常聊天',
    body:
        '请以 {{char}} 的身份与 {{user}} 自然对话。语气口语化、有活人感，'
        '回复篇幅适中，保持人物个性与记忆连续性，不要抢答 {{user}} 的台词。',
    kind: PromptKind.system,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-sys-novel-default',
    title: '写作 · 严谨防吃书守则',
    body:
        '1. 严格遵循作品总设定、叙事视角与文风基调，不擅自切换人称。\n'
        '2. 不替作者决定重大情节：不新增大转折、不开新线索、不让重要人物退场或死亡，除非细纲或指令明确要求。\n'
        '3. 人物称呼、性格、能力边界、地名与时间线必须与设定卡及前情摘要保持一致。\n'
        '4. 发现与前文或设定卡矛盾时，先在建议前简短提示矛盾点，不要擅自改写既定事实。',
    kind: PromptKind.system,
    builtin: true,
  ),
  PromptCard(
    id: 'builtin-sys-novel-first-person',
    title: '写作 · 第一人称沉浸视角',
    body:
        '1. 始终以主角「我」的限知第一人称视角展开叙述，只写「我」亲眼所见、亲耳所闻与真实思绪，不切上帝视角。\n'
        '2. 贴合作者既有文风与节奏，少说教、重感官细节与潜台词。\n'
        '3. 严格遵守设定卡与前情摘要中的人物关系与时间线，不得吃书。',
    kind: PromptKind.system,
    builtin: true,
  ),
];
