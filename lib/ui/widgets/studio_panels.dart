import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/context_packer.dart';
import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../ai_controller.dart';
import '../studio_state.dart';
import '../theme.dart';
import 'chapter_meta_sheets.dart';
import 'common.dart';
import 'diff_review_card.dart';
import 'glyphs.dart';

/// 平板右栏的四块面板。
///
/// 每块都只依赖「当前这本书、这一章」，主栏换章时跟着换内容；
/// 手机上没有右侧空间，同一套面板会被塞进底部弹层（见 [StudioPanelSheet]）。
class StudioPanelView extends StatelessWidget {
  const StudioPanelView({
    super.key,
    required this.panel,
    required this.book,
    required this.chapters,
    required this.chapter,
    required this.lore,
    required this.annotations,
    required this.snapshots,
    required this.ai,
    required this.onChanged,
    required this.onOpenChapter,
  });

  final StudioPanel panel;
  final Book book;
  final List<Chapter> chapters;
  final Chapter chapter;
  final List<LoreCard> lore;
  final List<Annotation> annotations;
  final List<ChapterSnapshot> snapshots;
  final AiController ai;

  /// 面板里改了数据，让外层重新读一遍。
  final VoidCallback onChanged;
  final ValueChanged<Chapter> onOpenChapter;

  @override
  Widget build(BuildContext context) {
    return switch (panel) {
      StudioPanel.ai => _AiPanel(ai: ai, chapter: chapter),
      StudioPanel.outline => _OutlinePanel(
        book: book,
        chapters: chapters,
        chapter: chapter,
        ai: ai,
        onChanged: onChanged,
      ),
      StudioPanel.lore => _LorePanel(
        book: book,
        chapter: chapter,
        lore: lore,
        onChanged: onChanged,
      ),
      StudioPanel.notes => _NotesPanel(
        book: book,
        chapters: chapters,
        chapter: chapter,
        annotations: annotations,
        snapshots: snapshots,
        onOpenChapter: onOpenChapter,
        onChanged: onChanged,
      ),
    };
  }
}

/// 面板顶部的四格切换条。
class StudioPanelTabs extends StatelessWidget {
  const StudioPanelTabs({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final StudioPanel selected;
  final ValueChanged<StudioPanel> onSelected;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (final panel in StudioPanel.values)
            Expanded(
              child: FrostedTapSurface(
                radius: AppCorner.sm,
                onPressed: () => onSelected(panel),
                fill: panel == selected
                    ? context.accent.withValues(alpha: 0.14)
                    : const Color(0x00000000),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Text(
                    panel.label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: panel == selected
                              ? context.accent
                              : context.inkSecondary,
                          fontWeight: panel == selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------------- AI 共创

class _AiPanel extends StatefulWidget {
  const _AiPanel({required this.ai, required this.chapter});

  final AiController ai;
  final Chapter chapter;

  @override
  State<_AiPanel> createState() => _AiPanelState();
}

class _AiPanelState extends State<_AiPanel> {
  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.ai,
      builder: (context, _) {
        final current = widget.ai.current;
        final history = widget.ai.history;
        return Column(
          children: [
            Expanded(
              child: history.isEmpty && current == null
                  ? const FrostedEmpty(
                      title: 'AI 副驾驶',
                      message: '左栏划词后点「AI」，或者在这里问：卡文、走向、审稿都行。',
                      icon: FotextGlyphs.ai,
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      children: [
                        for (final item in history.reversed.take(6))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: DiffReviewCard(
                              suggestion: item,
                              maxLines: 6,
                              onAdopt: () {},
                              onInsert: () {},
                              onRetry: () {},
                              onDiscard: () {},
                              onStop: () {},
                            ),
                          ),
                        if (current != null)
                          DiffReviewCard(
                            suggestion: current,
                            maxLines: 8,
                            onAdopt: () {},
                            onInsert: () {},
                            onRetry: () {},
                            onDiscard: widget.ai.discard,
                            onStop: widget.ai.cancel,
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        hintText: '问点什么，例如：这一章节奏哪里拖？',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const GlyphIcon(FrostedGlyphs.send, size: 20),
                    onPressed: () =>
                        showFrostedToast(context, '自由问答在配好模型后启用；先划词用「AI」润色更快'),
                    tooltip: '发送',
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// --------------------------------------------------------------- 细纲与记忆

class _OutlinePanel extends StatefulWidget {
  const _OutlinePanel({
    required this.book,
    required this.chapters,
    required this.chapter,
    required this.ai,
    required this.onChanged,
  });

  final Book book;
  final List<Chapter> chapters;
  final Chapter chapter;
  final AiController ai;
  final VoidCallback onChanged;

  @override
  State<_OutlinePanel> createState() => _OutlinePanelState();
}

class _OutlinePanelState extends State<_OutlinePanel> {
  String get _prevSummary {
    final idx = widget.chapters.indexWhere((c) => c.id == widget.chapter.id);
    if (idx <= 0) return '';
    return widget.chapters[idx - 1].summary;
  }

  Future<void> _openSynopsis({bool autoSummarize = false}) async {
    await showChapterSynopsisSheet(
      context,
      book: widget.book,
      chapter: widget.chapter,
      previousChapterSummary: _prevSummary,
      autoSummarize: autoSummarize,
      onSaved: (_) => widget.onChanged(),
    );
    if (mounted) widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final chapter = widget.chapter;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      children: [
        FrostedSectionTitle('本章细纲'),
        FrostedCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Text(
            chapter.outline.isEmpty
                ? '还没有细纲。写三行：这一章谁要什么、遇到什么、最后停在哪。'
                : chapter.outline,
            style: AppTextStyle.subheadline
                .of(context)
                .copyWith(
                  color: chapter.outline.isEmpty
                      ? context.inkTertiary
                      : context.ink,
                ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () async {
                  final repo = context.read<BookRepo>();
                  final value = await showFrostedInputDialog(
                    context,
                    title: '本章细纲',
                    initial: chapter.outline,
                    hint: 'AI 续写时会参考这三行',
                    multiline: true,
                  );
                  if (value == null || !mounted) return;
                  await repo.saveChapterMeta(
                    chapter.copyWith(outline: value.trim()),
                  );
                  widget.onChanged();
                },
                child: const Text('编辑细纲'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        FrostedSectionTitle('本章梗概（用于下一章续写）'),
        FrostedCard(
          onPressed: () => _openSynopsis(),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Text(
            chapter.summary.isEmpty
                ? '还没有梗概。AI 总结并写入后会进入「滚动剧情记忆链」，写下一章时自动带上。'
                : chapter.summary,
            style: AppTextStyle.subheadline
                .of(context)
                .copyWith(
                  color: chapter.summary.isEmpty
                      ? context.inkTertiary
                      : context.ink,
                ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FrostedTapSurface(
                pill: true,
                onPressed: () => _openSynopsis(),
                fill: context.cardFill,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Text(
                    '编辑梗概',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.subheadline.of(context),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FrostedTapSurface(
                pill: true,
                onPressed: () => _openSynopsis(autoSummarize: true),
                fill: context.accent.withValues(alpha: 0.14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Text(
                    'AI 总结写入',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(
                          color: context.accent,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------- 设定集

class _LorePanel extends StatelessWidget {
  const _LorePanel({
    required this.book,
    required this.chapter,
    required this.lore,
    required this.onChanged,
  });

  final Book book;
  final Chapter chapter;
  final List<LoreCard> lore;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final hits = matchLore(chapter.content, lore);
    final hitIds = {for (final card in hits) card.id};

    return Column(
      children: [
        FrostedSectionTitle(
          '设定卡 ${lore.length} 张 · 本章命中 ${hits.length}',
          trailing: FrostedTapSurface(
            pill: true,
            onPressed: () => _edit(context, null),
            fill: context.accent.withValues(alpha: 0.14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                '新增',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: context.accent,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
        ),
        Expanded(
          child: lore.isEmpty
              ? const FrostedEmpty(
                  title: '还没有设定卡',
                  message: '人物、势力、地点各建一张；正文提到名字时会自动挂载。',
                  icon: FotextGlyphs.lore,
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  itemCount: lore.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final card = lore[index];
                    return _LoreTile(
                      card: card,
                      hit: hitIds.contains(card.id),
                      onTap: () => _edit(context, card),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, LoreCard? card) async {
    final repo = context.read<BookRepo>();
    await showFloatingDialog<void>(
      context: context,
      child: _LoreEditor(book: book, card: card, repo: repo),
    );
    onChanged();
  }
}

class _LoreTile extends StatelessWidget {
  const _LoreTile({required this.card, required this.hit, required this.onTap});

  final LoreCard card;
  final bool hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      onPressed: onTap,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      fill: hit ? context.accent.withValues(alpha: 0.1) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FrostedTag(label: card.kind.label, color: context.inkSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  card.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
              ),
              if (card.alwaysOn)
                const FrostedTag(label: '常驻', icon: FrostedGlyphs.pin),
              if (hit) ...[
                const SizedBox(width: 4),
                FrostedTag(label: '已挂载', icon: FrostedGlyphs.signIn),
              ],
            ],
          ),
          if (card.summary.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              card.summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: context.inkSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

class _LoreEditor extends StatefulWidget {
  const _LoreEditor({
    required this.book,
    required this.card,
    required this.repo,
  });

  final Book book;
  final LoreCard? card;
  final BookRepo repo;

  @override
  State<_LoreEditor> createState() => _LoreEditorState();
}

class _LoreEditorState extends State<_LoreEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.card?.name ?? '',
  );
  late final TextEditingController _keywords = TextEditingController(
    text: widget.card?.keywords ?? '',
  );
  late final TextEditingController _summary = TextEditingController(
    text: widget.card?.summary ?? '',
  );
  late final TextEditingController _detail = TextEditingController(
    text: widget.card?.detail ?? '',
  );
  late LoreKind _kind = widget.card?.kind ?? LoreKind.character;
  late bool _alwaysOn = widget.card?.alwaysOn ?? false;

  @override
  void dispose() {
    _name.dispose();
    _keywords.dispose();
    _summary.dispose();
    _detail.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showFrostedToast(context, '先给这张卡起个名字');
      return;
    }
    final card = LoreCard(
      id: widget.card?.id ?? newId('lore'),
      bookId: widget.book.id,
      kind: _kind,
      name: name,
      keywords: _keywords.text.trim(),
      summary: _summary.text.trim(),
      detail: _detail.text.trim(),
      alwaysOn: _alwaysOn,
      enabled: widget.card?.enabled ?? true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await widget.repo.saveLoreCard(card);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.card == null ? '新增设定卡' : widget.card!.name,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () async {
            final card = widget.card;
            final navigator = Navigator.of(context);
            if (card != null) {
              await widget.repo.deleteLoreCard(card.id);
            }
            navigator.pop();
          },
          child: const Text('删除'),
        ),
        TextButton(onPressed: _save, child: const Text('保存')),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(hintText: '名字，例如：沈砚'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _keywords,
              decoration: const InputDecoration(hintText: '触发关键词，逗号分隔（留空用名字）'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _summary,
              decoration: const InputDecoration(hintText: '一句话人设 / 用途'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _detail,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(hintText: '细节：外貌、口癖、忌讳……'),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _kind.label,
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                FrostedTapSurface(
                  pill: true,
                  onPressed: () async {
                    final picked = await showFrostedChoices<LoreKind>(
                      context,
                      title: '卡片类型',
                      choices: [
                        for (final kind in LoreKind.values)
                          FrostedChoice(
                            value: kind,
                            label: kind.label,
                            selected: kind == _kind,
                          ),
                      ],
                    );
                    if (picked != null) setState(() => _kind = picked);
                  },
                  fill: context.cardFill,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      '切换类型',
                      style: AppTextStyle.caption1.of(context),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '常驻卡（每轮都带，不靠关键词）',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                Switch(
                  value: _alwaysOn,
                  onChanged: (v) => setState(() => _alwaysOn = v),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- 快照与批注

class _NotesPanel extends StatelessWidget {
  const _NotesPanel({
    required this.book,
    required this.chapters,
    required this.chapter,
    required this.annotations,
    required this.snapshots,
    required this.onOpenChapter,
    required this.onChanged,
  });

  final Book book;
  final List<Chapter> chapters;
  final Chapter chapter;
  final List<Annotation> annotations;
  final List<ChapterSnapshot> snapshots;
  final ValueChanged<Chapter> onOpenChapter;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final pending = annotations.where((a) => !a.resolved).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      children: [
        FrostedSectionTitle('待改与伏笔 ${pending.length}'),
        if (pending.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Text(
              '阅读时长按任意段落就能挂一条；这里会汇总成清单。',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: context.inkTertiary),
            ),
          )
        else
          for (final note in pending)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FrostedCard(
                padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                child: Row(
                  children: [
                    GlyphIcon(
                      note.kind == AnnotationKind.foreshadow
                          ? FotextGlyphs.foreshadow
                          : FrostedGlyphs.edit,
                      size: 16,
                      color: note.kind == AnnotationKind.foreshadow
                          ? context.scheme.tertiary
                          : context.scheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            note.body,
                            style: AppTextStyle.footnote.of(context),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '第 ${note.paragraphIndex + 1} 段 · ${note.kind.label}',
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: context.inkTertiary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const GlyphIcon(FrostedGlyphs.signIn, size: 18),
                      onPressed: () async {
                        final repo = context.read<BookRepo>();
                        await repo.saveAnnotation(
                          note.copyWith(resolved: true),
                        );
                        onChanged();
                      },
                      tooltip: '标记已处理',
                    ),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 14),
        FrostedSectionTitle('历史版本 ${snapshots.length}'),
        if (snapshots.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Text(
              '自动快照每几分钟存一次；也可以在章节菜单里手动存档。',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: context.inkTertiary),
            ),
          )
        else
          for (final shot in snapshots.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FrostedCard(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                child: Row(
                  children: [
                    GlyphIcon(
                      FotextGlyphs.history,
                      size: 16,
                      color: context.inkSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shot.label.isEmpty ? '自动快照' : shot.label,
                            style: AppTextStyle.footnote.of(context),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${formatDayTime(shot.createdAt)} · ${formatCount(shot.wordCount)} 字',
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: context.inkTertiary),
                          ),
                        ],
                      ),
                    ),
                    FrostedTapSurface(
                      pill: true,
                      fill: context.cardFill,
                      onPressed: () async {
                        final ok = await showFrostedConfirm(
                          context,
                          title: '回滚到这个版本？',
                          message: '当前正文会先存一份快照，再覆盖成这个版本。',
                          confirmText: '回滚',
                        );
                        if (ok != true || !context.mounted) return;
                        final repo = context.read<BookRepo>();
                        await repo.restoreSnapshot(chapter, shot);
                        onChanged();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Text(
                          '回滚',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.accent,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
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

/// 手机上的四面板入口：把同一套面板放进一个可从底部叫出的弹层。
///
/// 平板用它做右栏（常驻），手机用它做临时弹层（按需）；面板本身只认数据。
Future<void> showStudioPanelSheet(
  BuildContext context, {
  required Widget Function(StudioPanel panel) builder,
  required StudioState studio,
}) {
  return showSnapSheet<void>(
    context,
    builder: (sheetContext, _) => _StudioPanelSheetBody(
      builder: builder,
      studio: studio,
      bottomInset: MediaQuery.paddingOf(sheetContext).bottom,
    ),
  );
}

class _StudioPanelSheetBody extends StatelessWidget {
  const _StudioPanelSheetBody({
    required this.builder,
    required this.studio,
    required this.bottomInset,
  });

  final Widget Function(StudioPanel panel) builder;
  final StudioState studio;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: studio,
      builder: (context, _) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.58,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: StudioPanelTabs(
                selected: studio.panel,
                onSelected: studio.setPanel,
              ),
            ),
            Expanded(child: builder(studio.panel)),
            SizedBox(height: bottomInset + 8),
          ],
        ),
      ),
    );
  }
}
