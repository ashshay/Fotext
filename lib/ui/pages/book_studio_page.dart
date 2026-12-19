import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../chrome.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/back_to_top_overlay.dart';
import '../widgets/book_cover.dart';
import '../widgets/book_export_sheet.dart';
import '../widgets/chapter_meta_sheets.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import 'book_search_page.dart';
import 'chapter_editor_page.dart';
import 'characters_page.dart';
import 'world_setting_page.dart';

/// 作品工作台：一部书的分卷 / 章节管理、设定集与细纲的总入口。
///
/// 双栏形态下它落在右栏；点某一章会推一个全屏的写作现场——
/// 稿纸需要整块屏幕，塞进右栏只会让两栏都变窄。
class BookStudioPage extends StatefulWidget {
  const BookStudioPage({super.key, required this.bookId});

  final String bookId;

  @override
  State<BookStudioPage> createState() => _BookStudioPageState();
}

class _BookStudioPageState extends State<BookStudioPage> {
  final ScrollController _scroll = ScrollController();
  BookWorkspace? _workspace;
  bool _loading = true;
  bool _batchMode = false;
  final Set<String> _selectedChapterIds = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = context.read<BookRepo>();
    final workspace = await repo.workspace(widget.bookId);
    if (!mounted) return;
    setState(() {
      _workspace = workspace;
      _loading = false;
    });
  }

  void _notifyShelfChanged() {
    try {
      Provider.of<ChromeController>(
        context,
        listen: false,
      ).requestShelfRefresh();
    } on ProviderNotFoundException {
      // 独立页面单测未挂载主壳 ChromeController 时静默忽略。
    }
  }

  Future<void> _exportBook({String? volumeId}) async {
    final workspace = _workspace;
    if (workspace == null) return;
    await showBookExportSheet(
      context,
      workspace: workspace,
      initialVolumeId: volumeId,
    );
  }

  Future<void> _addChapter(Volume volume) async {
    final repo = context.read<BookRepo>();
    final title = await showFrostedInputDialog(
      context,
      title: '新增章节',
      hint: '章节名（留空自动编号）',
      confirmText: '添加',
      draftKey: 'book_new_chapter:${volume.id}',
    );
    if (title == null || !mounted) return;
    final chapter = await repo.createChapter(
      bookId: widget.bookId,
      volumeId: volume.id,
      title: title,
    );
    if (!mounted) return;
    _notifyShelfChanged();
    await _load();
    if (!mounted) return;
    await _openChapter(chapter);
  }

  Future<void> _addVolume() async {
    final repo = context.read<BookRepo>();
    final title = await showFrostedInputDialog(
      context,
      title: '新增分卷',
      hint: '卷名（留空自动编号）',
      confirmText: '添加',
      draftKey: 'book_new_volume:${widget.bookId}',
    );
    if (title == null || !mounted) return;
    await repo.createVolume(widget.bookId, title: title);
    if (mounted) await _load();
  }

  Future<void> _volumeMenu(Volume volume, List<Chapter> chapters) async {
    final repo = context.read<BookRepo>();
    final words = chapters.fold(0, (sum, c) => sum + c.wordCount);
    final action = await showFrostedChoices<String>(
      context,
      title: volume.title,
      choices: [
        const FrostedChoice(
          value: 'add_chapter',
          label: '在这一卷新增章节',
          leading: GlyphIcon(FrostedGlyphs.add, size: 18),
        ),
        const FrostedChoice(
          value: 'rename',
          label: '重命名分卷',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        FrostedChoice(
          value: 'export',
          label: '导出这一卷',
          subtitle: chapters.isEmpty
              ? '当前为空卷'
              : '${chapters.length} 章 · ${formatCount(words)} 字',
          leading: const GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
        FrostedChoice(
          value: 'delete',
          label: '删除这一卷',
          subtitle: chapters.isEmpty ? '空卷，可直接删除' : '可选择移走章节或一并删除',
          destructive: true,
          leading: const GlyphIcon(FrostedGlyphs.delete, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'add_chapter':
        await _addChapter(volume);
      case 'rename':
        final name = await showFrostedInputDialog(
          context,
          title: '重命名分卷',
          initial: volume.title,
          draftKey: 'volume_rename:${volume.id}',
        );
        if (name == null || name.trim().isEmpty) return;
        await repo.renameVolume(volume, name.trim());
        if (mounted) await _load();
      case 'export':
        await _exportBook(volumeId: volume.id);
      case 'delete':
        await _deleteVolume(volume, chapters);
    }
  }

  Future<void> _deleteVolume(Volume volume, List<Chapter> chapters) async {
    final workspace = _workspace;
    if (workspace == null) return;
    final repo = context.read<BookRepo>();
    final drafts = draftStoreOf(context);
    final others = workspace.volumes
        .where((v) => v.id != volume.id)
        .toList(growable: false);
    final words = chapters.fold(0, (sum, c) => sum + c.wordCount);

    String? moveTargetId;
    String? moveTargetTitle;

    if (chapters.isEmpty) {
      final ok = await showFrostedConfirm(
        context,
        title: '删除分卷「${volume.title}」？',
        message: '这一卷目前是空的，删除后不可恢复。',
        confirmText: '删除',
        destructive: true,
      );
      if (ok != true || !mounted) return;
    } else if (others.isEmpty) {
      final ok = await showFrostedConfirm(
        context,
        title: '删除分卷「${volume.title}」？',
        message:
            '这是本书唯一的分卷，将一并删除本卷内的 ${chapters.length} 章（共 ${formatCount(words)} 字）及对应快照与批注，此操作不可撤销。',
        confirmText: '删除',
        destructive: true,
      );
      if (ok != true || !mounted) return;
    } else {
      final mode = await showFrostedChoices<String>(
        context,
        title: '删除分卷「${volume.title}」',
        choices: [
          FrostedChoice(
            value: 'move',
            label: others.length == 1
                ? '仅删分卷，章节移至「${others.first.title}」'
                : '仅删分卷，将章节移至其他分卷',
            subtitle: '保留本卷的 ${chapters.length} 章（共 ${formatCount(words)} 字）',
            leading: const GlyphIcon(FotextGlyphs.shelf, size: 18),
          ),
          FrostedChoice(
            value: 'delete_all',
            label: '一并删除分卷及 ${chapters.length} 章',
            subtitle: '共 ${formatCount(words)} 字及对应快照与批注，不可撤销',
            destructive: true,
            leading: const GlyphIcon(FrostedGlyphs.delete, size: 18),
          ),
        ],
      );
      if (mode == null || !mounted) return;
      if (mode == 'move') {
        if (others.length == 1) {
          moveTargetId = others.first.id;
          moveTargetTitle = others.first.title;
        } else {
          final target = await showFrostedChoices<Volume>(
            context,
            title: '把 ${chapters.length} 章移到哪一卷？',
            choices: [
              for (final other in others)
                FrostedChoice(
                  value: other,
                  label: other.title,
                  subtitle: '${workspace.chaptersOf(other.id).length} 章',
                ),
            ],
          );
          if (target == null || !mounted) return;
          moveTargetId = target.id;
          moveTargetTitle = target.title;
        }
      } else {
        final ok = await showFrostedConfirm(
          context,
          title: '确认删除「${volume.title}」及全部章节？',
          message:
              '将永久删除本卷内的 ${chapters.length} 章（共 ${formatCount(words)} 字）及快照与批注，此操作不可撤销。',
          confirmText: '全部删除',
          destructive: true,
        );
        if (ok != true || !mounted) return;
      }
    }

    await repo.deleteVolume(volume, moveChaptersToVolumeId: moveTargetId);
    if (drafts != null) {
      unawaited(drafts.remove('volume_rename:${volume.id}'));
      unawaited(drafts.remove('book_new_chapter:${volume.id}'));
      if (moveTargetId == null) {
        for (final chapter in chapters) {
          unawaited(drafts.removeContaining(chapter.id));
        }
      }
    }
    if (!mounted) return;
    _notifyShelfChanged();
    await _load();
    if (!mounted) return;
    final message = moveTargetTitle != null
        ? '已删除分卷「${volume.title}」，${chapters.length} 章已移至「$moveTargetTitle」'
        : chapters.isEmpty
        ? '已删除分卷「${volume.title}」'
        : '已删除分卷「${volume.title}」及其中 ${chapters.length} 章';
    showFrostedToast(context, message);
  }

  Future<void> _openSearch() async {
    final workspace = _workspace;
    if (workspace == null) return;
    final hit = await Navigator.of(context).push<BookSearchHit>(
      CardPageRoute<BookSearchHit>(
        builder: (_) => BookSearchPage(workspace: workspace),
      ),
    );
    if (hit == null || !mounted) return;
    await pushPage(
      context,
      ChapterEditorPage(
        bookId: widget.bookId,
        chapterId: hit.chapter.id,
        initialCursorOffset: hit.offset,
        initialFindQuery: hit.query,
      ),
    );
    if (mounted) await _load();
  }

  void _enterBatchMode([String? initialChapterId]) {
    setState(() {
      _batchMode = true;
      _selectedChapterIds.clear();
      if (initialChapterId != null) _selectedChapterIds.add(initialChapterId);
    });
  }

  void _exitBatchMode() {
    if (!_batchMode) return;
    setState(() {
      _batchMode = false;
      _selectedChapterIds.clear();
    });
  }

  void _toggleSelectChapter(String id) {
    setState(() {
      if (!_selectedChapterIds.remove(id)) _selectedChapterIds.add(id);
    });
  }

  void _toggleSelectAll() {
    final all = _workspace?.chapters ?? const <Chapter>[];
    setState(() {
      if (_selectedChapterIds.length == all.length) {
        _selectedChapterIds.clear();
      } else {
        _selectedChapterIds
          ..clear()
          ..addAll(all.map((c) => c.id));
      }
    });
  }

  List<Chapter> get _selectedChapters {
    final all = _workspace?.chapters ?? const <Chapter>[];
    return all
        .where((c) => _selectedChapterIds.contains(c.id))
        .toList(growable: false);
  }

  Future<void> _shiftChapter(
    Volume volume,
    List<Chapter> volumeChapters,
    int index,
    int delta,
  ) async {
    final next = index + delta;
    if (next < 0 || next >= volumeChapters.length) return;
    final repo = context.read<BookRepo>();
    final a = volumeChapters[index];
    final b = volumeChapters[next];
    final aIdx = a.sortIndex;
    final bIdx = b.sortIndex;
    await repo.moveChapter(
      a,
      volumeId: volume.id,
      sortIndex: bIdx == aIdx ? aIdx + delta : bIdx,
    );
    await repo.moveChapter(b, volumeId: volume.id, sortIndex: aIdx);
    if (mounted) await _load();
  }

  Future<void> _moveChaptersPrompt(List<Chapter> chapters) async {
    final workspace = _workspace;
    if (workspace == null || chapters.isEmpty) return;
    if (workspace.volumes.length < 2) {
      showFrostedToast(context, '本书目前只有一个分卷，先新建分卷后再移动');
      return;
    }
    final target = await showFrostedChoices<Volume>(
      context,
      title: chapters.length == 1
          ? '移动「${chapters.first.title}」到哪一卷？'
          : '把已选 ${chapters.length} 章移到哪一卷？',
      choices: [
        for (final v in workspace.volumes)
          FrostedChoice(
            value: v,
            label: v.title,
            subtitle: '${workspace.chaptersOf(v.id).length} 章',
          ),
      ],
    );
    if (target == null || !mounted) return;
    await context.read<BookRepo>().moveChaptersToVolume(
      widget.bookId,
      chapters,
      target.id,
    );
    if (!mounted) return;
    _exitBatchMode();
    await _load();
    if (mounted) {
      showFrostedToast(context, '已移动 ${chapters.length} 章到「${target.title}」');
    }
  }

  Future<void> _batchMerge() async {
    final selected = _selectedChapters;
    if (selected.length < 2) {
      showFrostedToast(context, '至少选择 2 章才能合并');
      return;
    }
    final first = selected.first;
    final ok = await showFrostedConfirm(
      context,
      title: '合并已选 ${selected.length} 章？',
      message: '其余章节正文将按顺序追加到「${first.title}」末尾（合并前会自动留存快照）并删除其余章节。',
      confirmText: '合并',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final drafts = draftStoreOf(context);
    final merged = await context.read<BookRepo>().mergeChapters(selected);
    if (drafts != null) {
      for (final ch in selected.skip(1)) {
        unawaited(drafts.removeContaining(ch.id));
      }
    }
    if (!mounted) return;
    _exitBatchMode();
    _notifyShelfChanged();
    await _load();
    if (mounted && merged != null) {
      showFrostedToast(context, '已合并到「${merged.title}」');
    }
  }

  Future<void> _batchDelete() async {
    final selected = _selectedChapters;
    if (selected.isEmpty) return;
    final words = selected.fold(0, (s, c) => s + c.wordCount);
    final ok = await showFrostedConfirm(
      context,
      title: '删除已选 ${selected.length} 章？',
      message: '将永久删除共 ${formatCount(words)} 字的正文、快照与批注，此操作不可撤销。',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final repo = context.read<BookRepo>();
    final drafts = draftStoreOf(context);
    for (final ch in selected) {
      await repo.deleteChapter(ch);
      if (drafts != null) unawaited(drafts.removeContaining(ch.id));
    }
    if (!mounted) return;
    _exitBatchMode();
    _notifyShelfChanged();
    await _load();
    if (mounted) showFrostedToast(context, '已删除 ${selected.length} 章');
  }

  Future<void> _renumberAll() async {
    final ok = await showFrostedConfirm(
      context,
      title: '一键重排全书章节序号？',
      message: '按当前分卷与章节顺序重排为「第一章 / 第二章…」，原有副标题会保留。',
      confirmText: '重排',
    );
    if (ok != true || !mounted) return;
    final changed = await context.read<BookRepo>().renumberChapters(
      widget.bookId,
    );
    if (!mounted) return;
    await _load();
    if (mounted) {
      showFrostedToast(
        context,
        changed == 0 ? '所有章节序号均已对齐' : '已更新 $changed 章编号',
      );
    }
  }

  Future<void> _openChapter(Chapter chapter) async {
    await pushPage(
      context,
      ChapterEditorPage(bookId: widget.bookId, chapterId: chapter.id),
    );
    if (mounted) await _load();
  }

  String _previousSummaryOf(Chapter chapter) {
    final chapters = _workspace?.chapters ?? const <Chapter>[];
    final idx = chapters.indexWhere((c) => c.id == chapter.id);
    if (idx <= 0) return '';
    return chapters[idx - 1].summary;
  }

  Future<void> _chapterMenu(Chapter chapter) async {
    final repo = context.read<BookRepo>();
    final book = _workspace?.book;
    final action = await showFrostedChoices<String>(
      context,
      title: chapter.title,
      choices: [
        if (book != null)
          const FrostedChoice(
            value: 'ai_title',
            label: 'AI 生成章节标题',
            subtitle: '结合本章正文或梗概生成候选标题',
            leading: GlyphIcon(FotextGlyphs.spark, size: 18),
          ),
        if (book != null)
          FrostedChoice(
            value: 'synopsis',
            label: '章节梗概（编辑 / AI 总结）',
            subtitle: chapter.summary.trim().isEmpty
                ? '尚未填写梗概 · AI 总结后写入，供下一章续写'
                : chapter.summary.trim(),
            leading: const GlyphIcon(FotextGlyphs.lore, size: 18),
          ),
        const FrostedChoice(
          value: 'rename',
          label: '重命名',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        FrostedChoice(
          value: 'status',
          label: chapter.status == 1 ? '标记为草稿' : '标记为定稿',
          leading: const GlyphIcon(FrostedGlyphs.signIn, size: 18),
        ),
        if ((_workspace?.volumes.length ?? 0) > 1)
          const FrostedChoice(
            value: 'move',
            label: '移动到其他分卷',
            leading: GlyphIcon(FotextGlyphs.shelf, size: 18),
          ),
        const FrostedChoice(
          value: 'batch',
          label: '批量管理章节',
          subtitle: '多选移卷 / 合并 / 调序 / 重排序号 / 删除',
          leading: GlyphIcon(FrostedGlyphs.sort, size: 18),
        ),
        const FrostedChoice(
          value: 'delete',
          label: '删除这一章',
          destructive: true,
          leading: GlyphIcon(FrostedGlyphs.delete, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'ai_title':
        if (book == null) return;
        final chosen = await showAiTitleSheet(
          context,
          book: book,
          chapter: chapter,
          previousChapterSummary: _previousSummaryOf(chapter),
        );
        if (chosen == null || chosen.trim().isEmpty || !mounted) return;
        await repo.saveChapterMeta(chapter.copyWith(title: chosen.trim()));
        if (mounted) showFrostedToast(context, '已采用标题：${chosen.trim()}');
      case 'synopsis':
        if (book == null) return;
        await showChapterSynopsisSheet(
          context,
          book: book,
          chapter: chapter,
          previousChapterSummary: _previousSummaryOf(chapter),
        );
      case 'rename':
        final name = await showFrostedInputDialog(
          context,
          title: '重命名章节',
          initial: chapter.title,
          draftKey: 'chapter_rename:${chapter.id}',
        );
        if (name == null || name.trim().isEmpty) return;
        await repo.saveChapterMeta(chapter.copyWith(title: name.trim()));
      case 'status':
        await repo.saveChapterMeta(
          chapter.copyWith(status: chapter.status == 1 ? 0 : 1),
        );
      case 'move':
        await _moveChaptersPrompt([chapter]);
        return;
      case 'batch':
        _enterBatchMode(chapter.id);
        return;
      case 'delete':
        final ok = await showFrostedConfirm(
          context,
          title: '删除「${chapter.title}」？',
          message: '这一章的正文、快照与批注都会一起删除。',
          confirmText: '删除',
          destructive: true,
        );
        if (ok != true) return;
        await repo.deleteChapter(chapter);
        if (mounted) {
          unawaited(draftStoreOf(context)?.removeContaining(chapter.id));
          _notifyShelfChanged();
        }
    }
    if (mounted) await _load();
  }

  Future<void> _editCover(Book book) async {
    final updated = await showBookCoverSheet(context, book: book);
    if (updated != null && mounted) {
      await _load();
    }
  }

  Future<void> _bookMenu(Book book) async {
    final repo = context.read<BookRepo>();
    final action = await showFrostedChoices<String>(
      context,
      title: '作品设定',
      choices: const [
        FrostedChoice(
          value: 'cover',
          label: '自定义封面',
          subtitle: '从本地选图、更换配色或恢复默认封面',
          leading: GlyphIcon(FrostedGlyphs.image, size: 18),
        ),
        FrostedChoice(
          value: 'export',
          label: '导出书籍',
          subtitle: 'TXT / Markdown / 分章 ZIP / 复制全文',
          leading: GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
        FrostedChoice(
          value: 'batch',
          label: '批量管理章节',
          subtitle: '多选移卷 / 合并 / 调序 / 重排序号 / 删除',
          leading: GlyphIcon(FrostedGlyphs.sort, size: 18),
        ),
        FrostedChoice(
          value: 'renumber',
          label: '一键重排章节序号',
          subtitle: '按当前顺序重编为「第X章 副标题」',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        FrostedChoice(
          value: 'info',
          label: '简介与文风',
          leading: GlyphIcon(FrostedGlyphs.rule, size: 18),
        ),
        FrostedChoice(
          value: 'goal',
          label: '每日目标',
          leading: GlyphIcon(FrostedGlyphs.clock, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    if (action == 'cover') {
      await _editCover(book);
      return;
    } else if (action == 'export') {
      await _exportBook();
      return;
    } else if (action == 'batch') {
      _enterBatchMode();
      return;
    } else if (action == 'renumber') {
      await _renumberAll();
      return;
    } else if (action == 'info') {
      final synopsis = await showFrostedInputDialog(
        context,
        title: '简介',
        initial: book.synopsis,
        multiline: true,
        draftKey: 'book_synopsis:${book.id}',
      );
      if (synopsis == null || !mounted) return;
      final style = await showFrostedInputDialog(
        context,
        title: '文风基调（每次都会发给 AI）',
        initial: book.styleNote,
        multiline: true,
        draftKey: 'book_style:${book.id}',
      );
      if (style == null || !mounted) return;
      await repo.saveBook(book.copyWith(synopsis: synopsis, styleNote: style));
    } else {
      final goal = await showFrostedInputDialog(
        context,
        title: '每日目标字数',
        initial: '${book.dailyGoal}',
        draftKey: 'book_goal:${book.id}',
      );
      final parsed = int.tryParse(goal?.trim() ?? '');
      if (parsed == null) return;
      await repo.saveBook(book.copyWith(dailyGoal: parsed.clamp(100, 50000)));
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final workspace = _workspace;
    final book = workspace?.book;
    final allCount = workspace?.chapters.length ?? 0;
    final allSelected = allCount > 0 && _selectedChapterIds.length == allCount;
    return PopScope(
      canPop: !_batchMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _batchMode) _exitBatchMode();
      },
      child: FrostedPage(
        title: _batchMode
            ? '已选 ${_selectedChapterIds.length} 章'
            : (book?.title ?? '作品'),
        leading: _batchMode
            ? IconButton(
                icon: const GlyphIcon(Glyphs.close, size: 22),
                onPressed: _exitBatchMode,
                tooltip: '退出批量管理',
              )
            : null,
        actions: _batchMode
            ? [
                TextButton(
                  onPressed: allCount == 0 ? null : _toggleSelectAll,
                  child: Text(allSelected ? '取消全选' : '全选'),
                ),
                TextButton(
                  onPressed: _exitBatchMode,
                  child: const Text('完成'),
                ),
              ]
            : [
                if (workspace != null)
                  IconButton(
                    icon: const GlyphIcon(FrostedGlyphs.search, size: 20),
                    onPressed: _openSearch,
                    tooltip: '全书搜索',
                  ),
                if (workspace != null)
                  IconButton(
                    icon: const GlyphIcon(FrostedGlyphs.share, size: 20),
                    onPressed: _exportBook,
                    tooltip: '导出书籍',
                  ),
                IconButton(
                  icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
                  onPressed: _addVolume,
                  tooltip: '新增分卷',
                ),
                if (book != null)
                  IconButton(
                    icon: const GlyphIcon(FrostedGlyphs.info, size: 22),
                    onPressed: () => _bookMenu(book),
                    tooltip: '作品设定',
                  ),
              ],
        foot: _batchMode
            ? _BatchActionBar(
                count: _selectedChapterIds.length,
                onMove: () => unawaited(_moveChaptersPrompt(_selectedChapters)),
                onMerge: () => unawaited(_batchMerge()),
                onRenumber: () => unawaited(_renumberAll()),
                onDelete: () => unawaited(_batchDelete()),
              )
            : null,
      body: _loading
          ? const FrostedLoading()
          : workspace == null
          ? const FrostedEmpty(
              title: '这本书不见了',
              message: '它可能已经被删除。',
              icon: FotextGlyphs.shelf,
            )
          : ScrollBackToTopOverlay(
              controller: _scroll,
              child: ListView(
                controller: _scroll,
                padding: EdgeInsets.only(
                  top: pageTopInset(context),
                  bottom: pageBottomInset(context),
                ),
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      context.pageHorizontalPadding,
                      4,
                      context.pageHorizontalPadding,
                      0,
                    ),
                    child: _OverviewCard(
                      workspace: workspace,
                      onEditCover: () => unawaited(_editCover(workspace.book)),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.pageHorizontalPadding,
                    10,
                    context.pageHorizontalPadding,
                    0,
                  ),
                  child: _SettingEntries(bookId: widget.bookId),
                ),
                if (workspace.volumes.isEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      context.pageHorizontalPadding,
                      20,
                      context.pageHorizontalPadding,
                      0,
                    ),
                    child: FrostedCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 22,
                      ),
                      child: Column(
                        children: [
                          Text(
                            '还没有分卷',
                            style: AppTextStyle.subheadline.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '新建一个分卷即可开始添加章节。',
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: context.inkSecondary),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _addVolume,
                            child: const Text('新建分卷'),
                          ),
                        ],
                      ),
                    ),
                  ),
                for (final volume in workspace.volumes) ...[
                  FrostedSectionTitle(
                    volume.title,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const GlyphIcon(FrostedGlyphs.add, size: 18),
                          onPressed: () => _addChapter(volume),
                          tooltip: '在这一卷新增章节',
                        ),
                        IconButton(
                          icon: GlyphIcon(
                            FrostedGlyphs.more,
                            size: 18,
                            color: context.inkTertiary,
                          ),
                          onPressed: () => _volumeMenu(
                            volume,
                            workspace.chaptersOf(volume.id),
                          ),
                          tooltip: '分卷操作',
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.pageHorizontalPadding,
                    ),
                    child: FrostedCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          if (volume.note.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                              child: Text(
                                volume.note,
                                style: AppTextStyle.caption1
                                    .of(context)
                                    .copyWith(color: context.inkSecondary),
                              ),
                            ),
                          for (var ci = 0;
                              ci < workspace.chaptersOf(volume.id).length;
                              ci++)
                            Builder(
                              builder: (context) {
                                final list = workspace.chaptersOf(volume.id);
                                final chapter = list[ci];
                                return _ChapterRow(
                                  chapter: chapter,
                                  selecting: _batchMode,
                                  selected: _selectedChapterIds.contains(
                                    chapter.id,
                                  ),
                                  canMoveUp: _batchMode && ci > 0,
                                  canMoveDown: _batchMode && ci < list.length - 1,
                                  onMoveUp: () => unawaited(
                                    _shiftChapter(volume, list, ci, -1),
                                  ),
                                  onMoveDown: () => unawaited(
                                    _shiftChapter(volume, list, ci, 1),
                                  ),
                                  onTap: () => _batchMode
                                      ? _toggleSelectChapter(chapter.id)
                                      : _openChapter(chapter),
                                  onLongPress: () => _batchMode
                                      ? _toggleSelectChapter(chapter.id)
                                      : _chapterMenu(chapter),
                                );
                              },
                            ),
                          if (workspace.chaptersOf(volume.id).isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                '这一卷还是空的',
                                style: AppTextStyle.footnote
                                    .of(context)
                                    .copyWith(color: context.inkTertiary),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ),
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.workspace, required this.onEditCover});

  final BookWorkspace workspace;
  final VoidCallback onEditCover;

  @override
  Widget build(BuildContext context) {
    final book = workspace.book;
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Tooltip(
            message: '自定义封面',
            child: GestureDetector(
              key: const ValueKey('book-studio-cover-trigger'),
              onTap: onEditCover,
              child: SizedBox(
                width: 56,
                height: 78,
                child: BookCover(
                  book: book,
                  radius: AppCorner.sm,
                  showEditBadge: true,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  book.synopsis.isEmpty ? '还没有简介' : book.synopsis,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.inkSecondary),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FrostedTag(label: '${formatCount(book.wordCount)} 字'),
                    FrostedTag(label: '${workspace.volumes.length} 卷'),
                    FrostedTag(label: '${workspace.chapters.length} 章'),
                    FrostedTag(
                      label: '目标 ${formatCount(book.dailyGoal)}/天',
                      color: context.inkSecondary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 世界观与人物两张设定书的入口：跟书绑死，不进全局设置。
class _SettingEntries extends StatelessWidget {
  const _SettingEntries({required this.bookId});

  final String bookId;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: FrostedCard(
            onPressed: () =>
                pushPage(context, WorldSettingPage(bookId: bookId)),
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            child: Row(
              children: [
                GlyphIcon(FotextGlyphs.lore, size: 18, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '世界观',
                        style: AppTextStyle.footnote.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '时代 / 地理 / 规则 / 势力 / 禁忌',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FrostedCard(
            onPressed: () => pushPage(context, CharactersPage(bookId: bookId)),
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            child: Row(
              children: [
                GlyphIcon(
                  FrostedGlyphs.person,
                  size: 18,
                  color: context.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '人物',
                        style: AppTextStyle.footnote.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '人物卡 · 名字出现时自动挂载',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    required this.chapter,
    required this.onTap,
    required this.onLongPress,
    this.selecting = false,
    this.selected = false,
    this.canMoveUp = false,
    this.canMoveDown = false,
    this.onMoveUp,
    this.onMoveDown,
  });

  final Chapter chapter;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selecting;
  final bool selected;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  Widget build(BuildContext context) {
    final summary = chapter.summary.trim();
    final metaLine = chapter.wordCount == 0
        ? '空章 · ${formatDayTime(chapter.updatedAt)}'
        : '${formatCount(chapter.wordCount)} 字 · ${formatDayTime(chapter.updatedAt)}';
    return FrostedListRow(
      leading: selecting
          ? Container(
              width: 20,
              height: 20,
              decoration: ShapeDecoration(
                color: selected ? context.accent : const Color(0x00000000),
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(
                    context.corner(AppCorner.xs),
                  ),
                  side: BorderSide(
                    color: selected ? context.accent : context.scheme.outline,
                    width: 1.4,
                  ),
                ),
              ),
              child: selected
                  ? GlyphIcon(
                      Glyphs.check,
                      size: 13,
                      color: context.scheme.onPrimary,
                    )
                  : null,
            )
          : GlyphIcon(
              chapter.status == 1 ? FrostedGlyphs.signIn : FotextGlyphs.write,
              size: 18,
              color: chapter.status == 1
                  ? context.accent
                  : context.inkSecondary,
            ),
      title: Text(
        chapter.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.body.of(context),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            metaLine,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary),
          ),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              '梗概：$summary',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.inkTertiary, height: 1.4),
            ),
          ],
        ],
      ),
      trailing: selecting
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: GlyphIcon(
                    FotextGlyphs.chevronUp,
                    size: 16,
                    color: canMoveUp
                        ? context.inkSecondary
                        : context.inkTertiary.withValues(alpha: 0.35),
                  ),
                  onPressed: canMoveUp ? onMoveUp : null,
                  tooltip: '上移',
                ),
                IconButton(
                  icon: GlyphIcon(
                    Glyphs.chevronDown,
                    size: 16,
                    color: canMoveDown
                        ? context.inkSecondary
                        : context.inkTertiary.withValues(alpha: 0.35),
                  ),
                  onPressed: canMoveDown ? onMoveDown : null,
                  tooltip: '下移',
                ),
              ],
            )
          : IconButton(
              icon: GlyphIcon(
                FrostedGlyphs.more,
                size: 17,
                color: context.inkTertiary,
              ),
              onPressed: onLongPress,
              tooltip: '章节操作（AI 标题 / 梗概）',
            ),
      onPressed: onTap,
      onLongPress: onLongPress,
    );
  }
}

class _BatchActionBar extends StatelessWidget {
  const _BatchActionBar({
    required this.count,
    required this.onMove,
    required this.onMerge,
    required this.onRenumber,
    required this.onDelete,
  });

  final int count;
  final VoidCallback onMove;
  final VoidCallback onMerge;
  final VoidCallback onRenumber;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return FrostedBlurBar(
      child: Padding(
        padding: EdgeInsets.fromLTRB(10, 8, 10, 8 + bottom),
        child: Row(
          children: [
            _btn(context, '移卷', enabled: count > 0, onTap: onMove),
            const SizedBox(width: 6),
            _btn(context, '合并', enabled: count >= 2, onTap: onMerge),
            const SizedBox(width: 6),
            _btn(context, '重排序号', enabled: true, onTap: onRenumber),
            const SizedBox(width: 6),
            _btn(
              context,
              '删除',
              enabled: count > 0,
              destructive: true,
              onTap: onDelete,
            ),
          ],
        ),
      ),
    );
  }

  Widget _btn(
    BuildContext context,
    String label, {
    required bool enabled,
    required VoidCallback onTap,
    bool destructive = false,
  }) {
    final color = !enabled
        ? context.inkTertiary
        : (destructive ? context.scheme.error : context.ink);
    return Expanded(
      child: FrostedTapSurface(
        pill: true,
        fill: destructive && enabled
            ? context.scheme.error.withValues(alpha: 0.14)
            : context.cardFill,
        onPressed: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
