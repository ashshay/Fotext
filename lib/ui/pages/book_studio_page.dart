import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/chapter_meta_sheets.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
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
  BookWorkspace? _workspace;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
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

  Future<void> _addChapter(Volume volume) async {
    final repo = context.read<BookRepo>();
    final title = await showFrostedInputDialog(
      context,
      title: '新增章节',
      hint: '章节名（留空自动编号）',
      confirmText: '添加',
    );
    if (title == null || !mounted) return;
    final chapter = await repo.createChapter(
      bookId: widget.bookId,
      volumeId: volume.id,
      title: title,
    );
    if (!mounted) return;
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
    );
    if (title == null || !mounted) return;
    await repo.createVolume(widget.bookId, title: title);
    if (mounted) await _load();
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
        );
        if (name == null || name.trim().isEmpty) return;
        await repo.saveChapterMeta(chapter.copyWith(title: name.trim()));
      case 'status':
        await repo.saveChapterMeta(
          chapter.copyWith(status: chapter.status == 1 ? 0 : 1),
        );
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
    }
    if (mounted) await _load();
  }

  Future<void> _bookMenu(Book book) async {
    final repo = context.read<BookRepo>();
    final action = await showFrostedChoices<String>(
      context,
      title: '作品设定',
      choices: const [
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
    if (action == 'info') {
      final synopsis = await showFrostedInputDialog(
        context,
        title: '简介',
        initial: book.synopsis,
        multiline: true,
      );
      if (synopsis == null || !mounted) return;
      final style = await showFrostedInputDialog(
        context,
        title: '文风基调（每次都会发给 AI）',
        initial: book.styleNote,
        multiline: true,
      );
      if (style == null || !mounted) return;
      await repo.saveBook(book.copyWith(synopsis: synopsis, styleNote: style));
    } else {
      final goal = await showFrostedInputDialog(
        context,
        title: '每日目标字数',
        initial: '${book.dailyGoal}',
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
    return FrostedPage(
      title: book?.title ?? '作品',
      actions: [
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
      body: _loading
          ? const FrostedLoading()
          : workspace == null
          ? const FrostedEmpty(
              title: '这本书不见了',
              message: '它可能已经被删除。',
              icon: FotextGlyphs.shelf,
            )
          : ListView(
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
                  child: _OverviewCard(workspace: workspace),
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
                for (final volume in workspace.volumes) ...[
                  FrostedSectionTitle(
                    volume.title,
                    trailing: IconButton(
                      icon: const GlyphIcon(FrostedGlyphs.add, size: 18),
                      onPressed: () => _addChapter(volume),
                      tooltip: '在这一卷新增章节',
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
                          for (final chapter in workspace.chaptersOf(volume.id))
                            _ChapterRow(
                              chapter: chapter,
                              onTap: () => _openChapter(chapter),
                              onLongPress: () => _chapterMenu(chapter),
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
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.workspace});

  final BookWorkspace workspace;

  @override
  Widget build(BuildContext context) {
    final book = workspace.book;
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  book.synopsis.isEmpty ? '还没有简介' : book.synopsis,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.inkSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              FrostedTag(label: '${formatCount(book.wordCount)} 字'),
              const SizedBox(width: 6),
              FrostedTag(label: '${workspace.volumes.length} 卷'),
              const SizedBox(width: 6),
              FrostedTag(label: '${workspace.chapters.length} 章'),
              const SizedBox(width: 6),
              FrostedTag(
                label: '目标 ${formatCount(book.dailyGoal)}/天',
                color: context.inkSecondary,
              ),
            ],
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
  });

  final Chapter chapter;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final summary = chapter.summary.trim();
    final metaLine = chapter.wordCount == 0
        ? '空章 · ${formatDayTime(chapter.updatedAt)}'
        : '${formatCount(chapter.wordCount)} 字 · ${formatDayTime(chapter.updatedAt)}';
    return FrostedListRow(
      leading: GlyphIcon(
        chapter.status == 1 ? FrostedGlyphs.signIn : FotextGlyphs.write,
        size: 18,
        color: chapter.status == 1 ? context.accent : context.inkSecondary,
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
      trailing: IconButton(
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
