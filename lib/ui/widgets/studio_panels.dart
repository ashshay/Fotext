import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/context_packer.dart';
import '../../core/llm/provider_models.dart';
import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../ai_controller.dart';
import '../book_chat_controller.dart';
import '../studio_state.dart';
import '../theme.dart';
import 'chapter_meta_sheets.dart';
import 'common.dart';
import 'context_pill.dart';
import 'diff_review_card.dart';
import 'draft_binding.dart';
import 'glyphs.dart';
import 'model_switch_pill.dart';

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
    this.bookChat,
    this.onBuildChatPack,
    this.onApplyBody,
    this.onApplySummary,
    this.onNextChapter,
  });

  final StudioPanel panel;
  final Book book;
  final List<Chapter> chapters;
  final Chapter chapter;
  final List<LoreCard> lore;
  final List<Annotation> annotations;
  final List<ChapterSnapshot> snapshots;
  final AiController ai;
  final BookChatController? bookChat;
  final ContextPack? Function()? onBuildChatPack;
  final Future<void> Function(String text)? onApplyBody;
  final Future<void> Function(String text)? onApplySummary;
  final VoidCallback? onNextChapter;

  /// 面板里改了数据，让外层重新读一遍。
  final VoidCallback onChanged;
  final ValueChanged<Chapter> onOpenChapter;

  @override
  Widget build(BuildContext context) {
    return switch (panel) {
      StudioPanel.ai => _AiPanel(
        ai: ai,
        bookChat: bookChat,
        chapter: chapter,
        chapters: chapters,
        onBuildChatPack: onBuildChatPack,
        onApplyBody: onApplyBody,
        onApplySummary: onApplySummary,
        onNextChapter: onNextChapter,
      ),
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

class _ChatGroup {
  const _ChatGroup({
    required this.chapterId,
    required this.title,
    required this.messages,
  });

  final String chapterId;
  final String title;
  final List<BookChatMessage> messages;
}

class _AiPanel extends StatefulWidget {
  const _AiPanel({
    required this.ai,
    required this.chapter,
    required this.chapters,
    this.bookChat,
    this.onBuildChatPack,
    this.onApplyBody,
    this.onApplySummary,
    this.onNextChapter,
  });

  final AiController ai;
  final BookChatController? bookChat;
  final Chapter chapter;
  final List<Chapter> chapters;
  final ContextPack? Function()? onBuildChatPack;
  final Future<void> Function(String text)? onApplyBody;
  final Future<void> Function(String text)? onApplySummary;
  final VoidCallback? onNextChapter;

  @override
  State<_AiPanel> createState() => _AiPanelState();
}

class _AiPanelState extends State<_AiPanel> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _groupKeys = <String, GlobalKey>{};
  late final TextDraftBinding _draft;
  int _lastMsgCount = 0;
  bool _initialScrolled = false;

  @override
  void initState() {
    super.initState();
    _draft = TextDraftBinding(
      store: draftStoreOf(context),
      key: 'studio_ai:${widget.chapter.id}',
      controller: _input,
      baseline: '',
    );
    widget.bookChat?.addListener(_onChatTick);
  }

  @override
  void didUpdateWidget(covariant _AiPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookChat != widget.bookChat) {
      oldWidget.bookChat?.removeListener(_onChatTick);
      widget.bookChat?.addListener(_onChatTick);
    }
    if (oldWidget.chapter.id != widget.chapter.id) {
      _draft.rebind('studio_ai:${widget.chapter.id}', baseline: '');
      _initialScrolled = false;
      _scheduleScrollToCurrentGroup();
    }
  }

  @override
  void dispose() {
    widget.bookChat?.removeListener(_onChatTick);
    _draft.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _nearBottom {
    if (!_scroll.hasClients) return true;
    return _scroll.position.extentAfter < 120;
  }

  void _onChatTick() {
    final chat = widget.bookChat;
    if (!mounted || chat == null) return;
    final count = chat.messages.length;
    if (!_initialScrolled && !chat.loading && count > 0) {
      _initialScrolled = true;
      _scheduleScrollToCurrentGroup();
    } else if (count > _lastMsgCount || (chat.busy && _nearBottom)) {
      // 生成时仅当用户正停在底部才平滑贴底，不打断上翻阅读。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
    _lastMsgCount = count;
  }

  void _scheduleScrollToCurrentGroup() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = _groupKeys[widget.chapter.id];
      if (key?.currentContext != null) {
        unawaited(
          Scrollable.ensureVisible(
            key!.currentContext!,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: 0.08,
          ),
        );
      }
    });
  }

  Future<void> _send() async {
    final chat = widget.bookChat;
    final text = _input.text.trim();
    if (chat == null || text.isEmpty || chat.busy) return;
    final pack = widget.onBuildChatPack?.call();
    if (pack == null) return;
    _input.clear();
    _draft.resetBaseline('');
    await chat.send(text, chapter: widget.chapter, pack: pack);
  }

  Future<void> _editAndResend(BookChatMessage msg) async {
    final chat = widget.bookChat;
    if (chat == null || chat.busy) return;
    final edited = await showFrostedInputDialog(
      context,
      title: '编辑并重发',
      initial: msg.activeText,
      multiline: true,
      confirmText: '重发',
    );
    if (edited == null || edited.trim().isEmpty || !mounted) return;
    final pack = widget.onBuildChatPack?.call();
    if (pack == null) return;
    await chat.editAndResend(msg, edited, chapter: widget.chapter, pack: pack);
  }

  Future<void> _regenerate(BookChatMessage msg) async {
    final chat = widget.bookChat;
    if (chat == null || chat.busy) return;
    final pack = widget.onBuildChatPack?.call();
    if (pack == null) return;
    await chat.regenerate(msg, chapter: widget.chapter, pack: pack);
  }

  Future<void> _clearAll() async {
    final chat = widget.bookChat;
    if (chat == null || chat.messages.isEmpty) return;
    final ok = await showFrostedConfirm(
      context,
      title: '清空本书共创对话？',
      message: '仅删除侧边 AI 对话记录，不影响已保存的章节正文与梗概。',
      confirmText: '清空',
      destructive: true,
    );
    if (ok == true) await chat.clearAll();
  }

  List<_ChatGroup> _groupMessages(List<BookChatMessage> messages) {
    final titleMap = <String, String>{
      for (final c in widget.chapters) c.id: c.title,
    };
    final groups = <_ChatGroup>[];
    for (final msg in messages) {
      final resolvedTitle =
          titleMap[msg.chapterId] ??
          (msg.chapterTitle.isEmpty ? '未绑定章节' : msg.chapterTitle);
      if (groups.isNotEmpty && groups.last.chapterId == msg.chapterId) {
        groups.last.messages.add(msg);
      } else {
        groups.add(
          _ChatGroup(
            chapterId: msg.chapterId,
            title: resolvedTitle,
            messages: <BookChatMessage>[msg],
          ),
        );
      }
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.bookChat;
    if (chat == null) {
      return const FrostedEmpty(
        title: 'AI 共创对话',
        message: '左栏划词或点底栏「AI」即可写作。',
        icon: FotextGlyphs.ai,
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([chat, widget.ai]),
      builder: (context, _) {
        final groups = _groupMessages(chat.messages);
        final ckpt = chat.pendingCheckpoint;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 6, 4),
              child: Row(
                children: [
                  Expanded(
                    child: AiQuickConfigBar(
                      slot: ModelRouteSlot.chat,
                      inlineThinking: false,
                      enabled: !chat.busy,
                    ),
                  ),
                  IconButton(
                    icon: GlyphIcon(
                      FrostedGlyphs.wrench,
                      size: 16,
                      color: context.inkSecondary,
                    ),
                    onPressed: () => showGenerationModeSheet(context),
                    tooltip: '生成方式与稳定性',
                  ),
                  if (chat.messages.isNotEmpty)
                    IconButton(
                      icon: GlyphIcon(
                        FrostedGlyphs.delete,
                        size: 16,
                        color: context.inkTertiary,
                      ),
                      onPressed: chat.busy ? null : _clearAll,
                      tooltip: '清空对话',
                    ),
                ],
              ),
            ),
            if (ckpt != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
                  decoration: ShapeDecoration(
                    color: context.accent.withValues(alpha: 0.1),
                    shape: AppShape.all(context.corner(AppCorner.md)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '上次有未完成的回复草稿（${countWords(ckpt.text)} 字）',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.accent),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            unawaited(chat.restoreCheckpoint(widget.chapter)),
                        child: const Text('恢复'),
                      ),
                      TextButton(
                        onPressed: () => unawaited(chat.discardCheckpoint()),
                        child: const Text('丢弃'),
                      ),
                    ],
                  ),
                ),
              ),
            if (chat.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: FrostedCard(
                  fill: context.scheme.error.withValues(alpha: 0.12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Text(
                    chat.error,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.scheme.error),
                  ),
                ),
              ),
            Expanded(
              child: chat.loading
                  ? const FrostedLoading()
                  : groups.isEmpty
                  ? const FrostedEmpty(
                      title: '跟书走的 AI 共创对话',
                      message:
                          '聊剧情、查吃书、推演走向或直接起草正文；对话按章节自动折叠，回复可一键写入本章正文或梗概。',
                      icon: FotextGlyphs.ai,
                    )
                  : ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                      children: [
                        for (var gi = 0; gi < groups.length; gi++)
                          _buildGroup(context, chat, groups[gi], gi),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          minLines: 1,
                          maxLines: 4,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '围绕「${widget.chapter.title}」问点什么…',
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (chat.busy)
                        FrostedTapSurface(
                          pill: true,
                          fill: context.scheme.error.withValues(alpha: 0.16),
                          onPressed: chat.stop,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Text(
                              '停止',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(
                                    color: context.scheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                        )
                      else
                        IconButton(
                          icon: GlyphIcon(
                            FrostedGlyphs.send,
                            size: 20,
                            color: context.accent,
                          ),
                          onPressed: _send,
                          tooltip: '发送',
                        ),
                    ],
                  ),
                  if (widget.onNextChapter != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.busy
                                ? '生成中…（仅当前生效版本计入上下文）'
                                : '当前章：${widget.chapter.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: context.inkTertiary),
                          ),
                        ),
                        FrostedTapSurface(
                          pill: true,
                          fill: context.scheme.surfaceContainerHighest
                              .withValues(alpha: 0.55),
                          onPressed: chat.busy ? null : widget.onNextChapter,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            child: Text(
                              '下一章 →',
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(color: context.accent),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildGroup(
    BuildContext context,
    BookChatController chat,
    _ChatGroup group,
    int groupIndex,
  ) {
    final isCurrent = group.chapterId == widget.chapter.id;
    final collapsed = chat.isGroupCollapsed(group.chapterId);
    final totalWords = group.messages.fold(
      0,
      (s, m) => s + countWords(m.activeText),
    );
    final preview = group.messages.last.activeText.replaceAll('\n', ' ').trim();
    final key = isCurrent
        ? _groupKeys.putIfAbsent(group.chapterId, GlobalKey.new)
        : ValueKey('chat-group-$groupIndex');

    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 10),
      child: FrostedCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => chat.toggleGroup(group.chapterId),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (isCurrent) ...[
                          const FrostedTag(label: '当前章'),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            group.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                        Text(
                          '${group.messages.length} 条 · $totalWords 字',
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        ),
                        const SizedBox(width: 4),
                        GlyphIcon(
                          collapsed ? Glyphs.chevronForward : Glyphs.chevronDown,
                          size: 13,
                          color: context.inkTertiary,
                        ),
                      ],
                    ),
                    if (collapsed && preview.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (!collapsed) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final msg in group.messages)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _BookChatBubble(
                          message: msg,
                          streaming:
                              chat.busy && chat.streamingMessageId == msg.id,
                          busy: chat.busy,
                          blocks: chat.lastBlocks,
                          onEditResend: () => unawaited(_editAndResend(msg)),
                          onRegenerate: () => unawaited(_regenerate(msg)),
                          onSwipe: (i) => unawaited(chat.swipe(msg, i)),
                          onDelete: () => unawaited(chat.deleteMessage(msg)),
                          onApplyBody: widget.onApplyBody == null
                              ? null
                              : () => unawaited(
                                  widget.onApplyBody!(msg.activeText),
                                ),
                          onApplySummary: widget.onApplySummary == null
                              ? null
                              : () => unawaited(
                                  widget.onApplySummary!(msg.activeText),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => chat.toggleGroup(group.chapterId),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  alignment: Alignment.center,
                  color: context.scheme.surfaceContainerHighest.withValues(
                    alpha: 0.35,
                  ),
                  child: Text(
                    '∧ 收起',
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkTertiary),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BookChatBubble extends StatelessWidget {
  const _BookChatBubble({
    required this.message,
    required this.streaming,
    required this.busy,
    required this.blocks,
    required this.onEditResend,
    required this.onRegenerate,
    required this.onSwipe,
    required this.onDelete,
    this.onApplyBody,
    this.onApplySummary,
  });

  final BookChatMessage message;
  final bool streaming;
  final bool busy;
  final List<ContextBlock> blocks;
  final VoidCallback onEditResend;
  final VoidCallback onRegenerate;
  final ValueChanged<int> onSwipe;
  final VoidCallback onDelete;
  final VoidCallback? onApplyBody;
  final VoidCallback? onApplySummary;

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    final text = message.activeText;
    final hasUsage =
        message.promptTokens > 0 ||
        message.completionTokens > 0 ||
        message.systemSent.isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: ShapeDecoration(
        color: isUser
            ? context.accent.withValues(alpha: 0.1)
            : context.scheme.surfaceContainerHighest.withValues(alpha: 0.42),
        shape: AppShape.all(context.corner(AppCorner.md)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                isUser ? '我' : 'AI',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(
                      color: isUser ? context.accent : context.inkSecondary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              if (message.interrupted && !streaming) ...[
                const SizedBox(width: 6),
                FrostedTag(label: '生成中断', color: context.scheme.error),
              ],
              if (streaming) ...[
                const SizedBox(width: 6),
                const ActivityIndicator(size: 10),
              ],
              const Spacer(),
              if (!isUser && !streaming && hasUsage)
                SubmissionLogPill(
                  systemPrompt: message.systemSent,
                  userMessage: message.userSent,
                  blocks: blocks,
                  model: message.model,
                  usage: LlmChunk(
                    promptTokens: message.promptTokens,
                    completionTokens: message.completionTokens,
                    cachedTokens: message.cachedTokens,
                    done: true,
                  ),
                ),
            ],
          ),
          if (!isUser && message.activeReasoning.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            ThinkingBlock(
              reasoning: message.activeReasoning,
              streaming: streaming,
            ),
          ],
          const SizedBox(height: 4),
          Text(
            text.isEmpty && streaming ? '正在思考…' : text,
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: context.ink, height: 1.5),
          ),
          if (!streaming) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!isUser && message.swipeCount > 1) ...[
                  _tinyAction(
                    context,
                    '‹',
                    busy || message.safeSwipeIndex <= 0
                        ? null
                        : () => onSwipe(message.safeSwipeIndex - 1),
                  ),
                  Text(
                    '${message.safeSwipeIndex + 1}/${message.swipeCount}',
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkTertiary),
                  ),
                  _tinyAction(
                    context,
                    '›',
                    busy || message.safeSwipeIndex >= message.swipeCount - 1
                        ? null
                        : () => onSwipe(message.safeSwipeIndex + 1),
                  ),
                ],
                if (!isUser && onApplyBody != null && text.trim().isNotEmpty)
                  _tinyAction(
                    context,
                    '写入正文',
                    busy ? null : onApplyBody,
                    accent: true,
                  ),
                if (!isUser &&
                    onApplySummary != null &&
                    text.trim().isNotEmpty)
                  _tinyAction(context, '写入梗概', busy ? null : onApplySummary),
                if (!isUser) _tinyAction(context, '重写', busy ? null : onRegenerate),
                if (isUser) _tinyAction(context, '编辑重发', busy ? null : onEditResend),
                if (text.trim().isNotEmpty)
                  _tinyAction(context, '复制', () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (context.mounted) showFrostedToast(context, '已复制');
                  }),
                _tinyAction(context, '删除', busy ? null : onDelete),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tinyAction(
    BuildContext context,
    String label,
    VoidCallback? onTap, {
    bool accent = false,
  }) => FrostedTapSurface(
    pill: true,
    onPressed: onTap,
    fill: accent
        ? context.accent.withValues(alpha: 0.14)
        : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(
              color: onTap == null
                  ? context.inkTertiary
                  : (accent ? context.accent : context.inkSecondary),
              fontWeight: accent ? FontWeight.w600 : FontWeight.w400,
            ),
      ),
    ),
  );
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
                    draftKey: 'chapter_outline:${chapter.id}',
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
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'lore:${widget.book.id}:${widget.card?.id ?? 'new'}',
      fields: {
        'name': _name,
        'keywords': _keywords,
        'summary': _summary,
        'detail': _detail,
      },
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _draft.dispose();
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
    _draft.clearAndDetach();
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
            _draft.clearAndDetach();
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
            if (_draft.restored) ...[
              DraftRestoredBanner(
                onRestore: () {
                  _draft.restoreBaseline();
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(height: 8),
            ],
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
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final available = MediaQuery.sizeOf(context).height;
    final sheetHeight = math.min(
      available * 0.78,
      math.max(180.0, available - keyboard),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: ListenableBuilder(
        listenable: studio,
        builder: (context, _) => SizedBox(
          height: sheetHeight,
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
              SizedBox(height: keyboard > 0 ? 4 : bottomInset + 8),
            ],
          ),
        ),
      ),
    );
  }
}
