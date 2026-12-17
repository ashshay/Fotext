import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../nav.dart';
import '../studio_state.dart';
import '../theme.dart';
import '../widgets/book_export_sheet.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import 'book_studio_page.dart';

/// 书架：作品封面网格 / 列表、今日码字打卡、新建与导入入口。
class BookshelfPage extends StatefulWidget {
  const BookshelfPage({super.key});

  @override
  State<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends State<BookshelfPage> {
  List<Book> _books = const [];
  int _today = 0;
  int _goal = 2000;
  bool _loading = true;
  bool _grid = true;
  int _lastTick = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.read<BookRepo>();
    final settings = context.read<FotextSettings>();
    final books = await repo.books();
    var today = 0;
    try {
      today = await repo.todayWords();
    } on Object {
      today = 0;
    }
    if (!mounted) return;
    setState(() {
      _books = books;
      _today = today;
      _goal = books.isEmpty ? settings.defaultDailyGoal : books.first.dailyGoal;
      _loading = false;
    });
  }

  Future<void> _createBook() async {
    final title = await showFrostedInputDialog(
      context,
      title: '新建作品',
      hint: '书名（例如：长夜将明）',
      confirmText: '创建',
      draftKey: 'bookshelf:new_book',
    );
    if (title == null || title.trim().isEmpty || !mounted) return;
    final settings = context.read<FotextSettings>();
    final repo = context.read<BookRepo>();
    final book = await repo.createBook(
      title: title,
      dailyGoal: settings.defaultDailyGoal,
    );
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await _openBook(book);
  }

  Future<void> _openBook(Book book) async {
    final studio = context.read<StudioState>();
    await openStudio(
      context,
      studio: studio,
      bookId: book.id,
      builder: () => BookStudioPage(bookId: book.id),
    );
    if (mounted) await _load();
  }

  Future<void> _bookMenu(Book book) async {
    final repo = context.read<BookRepo>();
    final action = await showFrostedChoices<String>(
      context,
      title: book.title,
      choices: [
        FrostedChoice(
          value: 'pin',
          label: book.pinned ? '取消置顶' : '置顶',
          leading: const GlyphIcon(FrostedGlyphs.pin, size: 18),
        ),
        const FrostedChoice(
          value: 'export',
          label: '导出书籍',
          subtitle: 'TXT / Markdown / 分章 ZIP / 复制全文',
          leading: GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
        const FrostedChoice(
          value: 'rename',
          label: '重命名',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        const FrostedChoice(
          value: 'delete',
          label: '删除这本书',
          destructive: true,
          leading: GlyphIcon(FrostedGlyphs.delete, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'pin':
        await repo.saveBook(book.copyWith(pinned: !book.pinned));
      case 'export':
        final workspace = await repo.workspace(book.id);
        if (!mounted || workspace == null) return;
        await showBookExportSheet(context, workspace: workspace);
        return;
      case 'rename':
        final name = await showFrostedInputDialog(
          context,
          title: '重命名',
          initial: book.title,
          draftKey: 'book_rename:${book.id}',
        );
        if (name == null || name.trim().isEmpty) return;
        await repo.saveBook(book.copyWith(title: name.trim()));
      case 'delete':
        final ok = await showFrostedConfirm(
          context,
          title: '删除《${book.title}》？',
          message: '分卷、章节、设定卡与批注会一起删除，这一步不可撤销。',
          confirmText: '删除',
          destructive: true,
        );
        if (ok != true) return;
        final ws = await repo.workspace(book.id);
        await repo.deleteBook(book.id);
        if (mounted) {
          final drafts = draftStoreOf(context);
          if (drafts != null) {
            unawaited(drafts.removeContaining(book.id));
            for (final v in ws?.volumes ?? const <Volume>[]) {
              unawaited(drafts.removeContaining(v.id));
            }
            for (final c in ws?.chapters ?? const <Chapter>[]) {
              unawaited(drafts.removeContaining(c.id));
            }
          }
        }
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tick = context.select<ChromeController, int>(
      (c) => c.shelfRefreshCount,
    );
    if (tick != _lastTick) {
      _lastTick = tick;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final autoHide = context.select<FotextSettings, bool>(
      (s) => s.autoHideBars,
    );

    return PrismScaffold(
      bar: FrostedAppBar(
        title: const Text('书架'),
        titleTextStyle: AppTextStyle.largeTitle.of(context),
        bindChrome: true,
        actions: [
          IconButton(
            icon: GlyphIcon(
              _grid ? FrostedGlyphs.layoutList : FrostedGlyphs.layoutGrid,
              size: 22,
            ),
            onPressed: () => setState(() => _grid = !_grid),
            tooltip: _grid ? '切换为列表' : '切换为网格',
          ),
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
            onPressed: _createBook,
            tooltip: '新建作品',
          ),
        ],
      ),
      body: ChromeScrollListener(
        enabled: autoHide,
        onHiddenChanged: context.read<ChromeController>().setHidden,
        child: _loading
            ? const FrostedLoading(label: '正在打开书架')
            : _books.isEmpty
            ? FrostedEmpty(
                title: '书架还是空的',
                message: '新建一部作品，或者从「我的 → 导入」把已经写好的 TXT / Markdown 搬进来。',
                icon: FotextGlyphs.shelf,
                action: FilledButton(
                  onPressed: _createBook,
                  child: const Text('新建作品'),
                ),
              )
            : CustomScrollView(
                slivers: [
                  // 顶栏是浮在正文上的一层，正文从屏幕顶部开始画：
                  // 这里留出它的高度，否则今日卡会被顶栏整个盖住。
                  SliverToBoxAdapter(
                    child: SizedBox(height: pageTopInset(context)),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        context.pageHorizontalPadding,
                        0,
                        context.pageHorizontalPadding,
                        4,
                      ),
                      child: _TodayBar(
                        today: _today,
                        goal: _goal,
                        onTap: _books.isEmpty
                            ? null
                            : () => _openBook(_books.first),
                        latest: _books.isEmpty ? null : _books.first,
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: FrostedSectionTitle('全部作品')),
                  if (_grid)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        context.pageHorizontalPadding,
                        4,
                        context.pageHorizontalPadding,
                        pageBottomInset(context),
                      ),
                      sliver: SliverLayoutBuilder(
                        builder: (context, constraints) {
                          final columns = gridColumnsFor(
                            constraints.crossAxisExtent,
                            minTile: 146,
                            max: 6,
                          );
                          return SliverGrid.builder(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  mainAxisSpacing: 16,
                                  crossAxisSpacing: 14,
                                  childAspectRatio: 0.62,
                                ),
                            itemCount: _books.length,
                            itemBuilder: (context, index) {
                              final book = _books[index];
                              return _BookTile(
                                book: book,
                                onTap: () => _openBook(book),
                                onLongPress: () => _bookMenu(book),
                              );
                            },
                          );
                        },
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        context.pageHorizontalPadding,
                        4,
                        context.pageHorizontalPadding,
                        pageBottomInset(context),
                      ),
                      sliver: SliverList.separated(
                        itemCount: _books.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final book = _books[index];
                          return _BookRow(
                            book: book,
                            onTap: () => _openBook(book),
                            onLongPress: () => _bookMenu(book),
                          );
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// 今日码字打卡条：今天的净增 / 目标 + 最近在写的书。
class _TodayBar extends StatelessWidget {
  const _TodayBar({
    required this.today,
    required this.goal,
    required this.onTap,
    required this.latest,
  });

  final int today;
  final int goal;
  final VoidCallback? onTap;
  final Book? latest;

  @override
  Widget build(BuildContext context) {
    final ratio = goal <= 0 ? 0.0 : (today / goal).clamp(0.0, 1.0);
    final done = today >= goal;
    return FrostedCard(
      onPressed: onTap,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(
                FrostedGlyphs.flame,
                size: 18,
                color: done ? context.accent : context.inkSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        today == 0 ? '今天还没动笔' : '今日 +${formatCount(today)} 字',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '目标 ${formatCount(goal)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              if (done) ...[
                const SizedBox(width: 8),
                FrostedTag(
                  label: '已完成',
                  icon: FrostedGlyphs.signIn,
                  color: context.accent,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 6,
              child: Stack(
                children: [
                  ColoredBox(
                    color: context.scheme.surfaceContainerHighest,
                    child: const SizedBox.expand(),
                  ),
                  FractionallySizedBox(
                    widthFactor: ratio,
                    child: ColoredBox(color: context.accent),
                  ),
                ],
              ),
            ),
          ),
          if (latest != null) ...[
            const SizedBox(height: 10),
            Text(
              '继续写《${latest!.title}》',
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.accent, fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }
}

/// 网格里的一本书：渐变封面 + 书名 + 字数。
class _BookTile extends StatelessWidget {
  const _BookTile({
    required this.book,
    required this.onTap,
    required this.onLongPress,
  });

  final Book book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return FrostedTapSurface(
      onPressed: onTap,
      onLongPress: onLongPress,
      radius: AppCorner.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _BookCover(book: book)),
          const SizedBox(height: 8),
          Text(
            book.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.subheadline.of(context, emphasized: true),
          ),
          const SizedBox(height: 2),
          Text(
            '${formatCount(book.wordCount)} 字',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary),
          ),
        ],
      ),
    );
  }
}

class _BookRow extends StatelessWidget {
  const _BookRow({
    required this.book,
    required this.onTap,
    required this.onLongPress,
  });

  final Book book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      onPressed: onTap,
      onLongPress: onLongPress,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          SizedBox(width: 52, height: 72, child: _BookCover(book: book)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.subheadline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                    ),
                    if (book.pinned) ...[
                      const SizedBox(width: 6),
                      GlyphIcon(
                        FrostedGlyphs.pin,
                        size: 13,
                        color: context.accent,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  book.synopsis.isEmpty
                      ? '还没有简介'
                      : book.synopsis.replaceAll('\n', ' '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.inkSecondary),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    FrostedTag(label: '${formatCount(book.wordCount)} 字'),
                    if (book.genre.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      FrostedTag(
                        label: book.genre,
                        color: context.inkSecondary,
                      ),
                    ],
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        formatDayTime(book.updatedAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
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

/// 渐变封面：主色 + 一枚柔光，没有封面图时也不显得空。
class _BookCover extends StatelessWidget {
  const _BookCover({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final base = Color(book.accentArgb);
    final dark = context.isDark;
    final top = Color.lerp(base, const Color(0xFFFFFFFF), dark ? 0.08 : 0.24)!;
    final bottom = Color.lerp(
      base,
      const Color(0xFF000000),
      dark ? 0.42 : 0.24,
    )!;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [top, bottom],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                right: -18,
                top: -18,
                child: Container(
                  width: 78,
                  height: 78,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFFFFFFF).withValues(alpha: 0.12),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: const Color(0xFFFFFFFF), height: 1.25),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
