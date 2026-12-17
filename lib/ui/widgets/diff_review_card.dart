import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/novel_format.dart';
import '../../core/text_diff.dart';
import '../../data/models.dart';
import '../ai_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'context_pill.dart';
import 'glyphs.dart';
import 'model_switch_pill.dart';

/// AI 写作流式生成与审阅卡：
///
/// * 默认不设行数与高度上限，逐段按正文排版实时流式展示，从页面顶端向下自然铺开；
/// * 明确展示模型报错（不截断）与长度截断 / 安全中断告警，并提供「继续补完」；
/// * 支持在「纯正文」与「字词差异」间一键切换（仅对局部改写生效）。
class DiffReviewCard extends StatefulWidget {
  const DiffReviewCard({
    super.key,
    required this.suggestion,
    required this.onAdopt,
    required this.onInsert,
    required this.onRetry,
    required this.onDiscard,
    required this.onStop,
    this.onContinue,
    this.summaryAutoSaved = false,
    this.onEditSummary,
    this.onNextChapter,
    this.maxLines,
    this.showModelSwitch = false,
  });

  final AiSuggestion suggestion;
  final VoidCallback onAdopt;
  final VoidCallback onInsert;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;
  final VoidCallback onStop;
  final VoidCallback? onContinue;

  /// 当 `suggestion.kind == AiTaskKind.summary` 且已自动写入章节梗概时为 true。
  final bool summaryAutoSaved;
  final VoidCallback? onEditSummary;
  final VoidCallback? onNextChapter;

  /// 为 null 时全量逐段展开（写作主画布）；侧栏历史预览可传固定值收拢。
  final int? maxLines;

  /// 是否在非流式态底部展示当前任务槽位的模型与思考强度快捷切换条。
  final bool showModelSwitch;

  @override
  State<DiffReviewCard> createState() => _DiffReviewCardState();
}

class _DiffReviewCardState extends State<DiffReviewCard> {
  bool _showDiff = false;

  @override
  void didUpdateWidget(covariant DiffReviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.suggestion.streaming && !widget.suggestion.streaming) {
      _showDiff = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final suggestion = widget.suggestion;
    final style = ParagraphStyleScope.of(context);
    final error = suggestion.error.trim();
    final warning = suggestion.abnormalWarning.trim();
    final streaming = suggestion.streaming;
    final words = countWords(suggestion.text);
    final paragraphs = splitParagraphs(suggestion.text);
    final canDiff =
        !streaming &&
        suggestion.target.trim().isNotEmpty &&
        !suggestion.kind.replacesChapter &&
        !suggestion.isEmpty;

    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      fill: context.scheme.primaryContainer.withValues(alpha: 0.2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(FotextGlyphs.ai, size: 15, color: context.accent),
              const SizedBox(width: 6),
              Text(
                suggestion.kind.label,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: context.accent,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(width: 8),
              if (streaming) ...[
                const ActivityIndicator(size: 11),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    suggestion.autoContinueRound > 0
                        ? '自动续接 (${suggestion.autoContinueRound}/${suggestion.maxAutoContinueRounds}) · $words 字'
                        : (words > 0
                              ? '生成中 · $words 字 · ${paragraphs.length} 段'
                              : '等待首字…'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                ),
              ] else if (suggestion.timedOut)
                FrostedTag(
                  label: '已超时 · $words 字',
                  color: context.scheme.error,
                )
              else if (suggestion.cancelled)
                FrostedTag(label: '已停止 · $words 字', color: context.inkSecondary)
              else if (error.isEmpty && !suggestion.isEmpty) ...[
                Flexible(
                  child: Text(
                    '$words 字 · ${paragraphs.length} 段',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkTertiary),
                  ),
                ),
                if (suggestion.kind == AiTaskKind.summary &&
                    widget.summaryAutoSaved) ...[
                  const SizedBox(width: 6),
                  FrostedTag(label: '✓ 已写入梗概', color: context.accent),
                ],
              ],
              if (suggestion.restoredFromCheckpoint && !streaming) ...[
                const SizedBox(width: 6),
                FrostedTag(label: '草稿恢复', color: context.accent),
              ],
              const Spacer(),
              if (!streaming &&
                  (suggestion.usage.hasUsage ||
                      suggestion.blocks.isNotEmpty ||
                      suggestion.systemSent.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: SubmissionLogPill(
                    systemPrompt: suggestion.systemSent,
                    blocks: suggestion.blocks,
                    userMessage: suggestion.userSent,
                    usage: suggestion.usage,
                    model: suggestion.model,
                  ),
                ),
              if (canDiff && widget.maxLines == null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: FrostedTapSurface(
                    pill: true,
                    fill: _showDiff
                        ? context.accent.withValues(alpha: 0.16)
                        : context.scheme.surfaceContainerHighest.withValues(
                            alpha: 0.55,
                          ),
                    onPressed: () => setState(() => _showDiff = !_showDiff),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        _showDiff ? '看纯正文' : '看差异',
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(
                              color: _showDiff
                                  ? context.accent
                                  : context.inkSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ),
                ),
              if (streaming)
                IconButton(
                  icon: const GlyphIcon(Glyphs.close, size: 16),
                  onPressed: widget.onStop,
                  tooltip: '停止生成',
                ),
            ],
          ),
          if (suggestion.hasReasoning) ...[
            const SizedBox(height: 8),
            ThinkingBlock(
              reasoning: suggestion.reasoning,
              streaming: streaming,
            ),
          ],
          if (error.isNotEmpty) ...[
            const SizedBox(height: 8),
            _AlertBox(
              title: '模型报错',
              message: error,
              isError: true,
            ),
          ],
          if (warning.isNotEmpty) ...[
            const SizedBox(height: 8),
            _AlertBox(
              title: suggestion.isTruncated ? '输出被截断' : '生成异常提醒',
              message: warning,
              isError: suggestion.usage.isContentBlocked,
            ),
          ],
          const SizedBox(height: 10),
          if (suggestion.isEmpty && !streaming && error.isEmpty)
            Text(
              '模型未返回任何正文（可能触发空回复或参数不兼容），请点「换一版」或检查模型配置。',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.inkSecondary, height: 1.5),
            )
          else if (suggestion.isEmpty && streaming)
            Text(
              '正在连接模型并构思首段…',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.inkTertiary),
            )
          else if (!suggestion.isEmpty)
            _showDiff && canDiff
                ? _DiffBody(
                    spans: suggestion.diff,
                    base: style.bodyStyle(context),
                    maxLines: widget.maxLines,
                  )
                : _ParagraphStreamBody(
                    text: suggestion.text,
                    streaming: streaming,
                    maxLines: widget.maxLines,
                  ),
          if (!streaming) ...[
            if (widget.showModelSwitch) ...[
              const SizedBox(height: 10),
              AiQuickConfigBar(
                slot: suggestion.kind.routeSlot,
                inlineThinking: false,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (suggestion.kind == AiTaskKind.summary) ...[
                  if (widget.summaryAutoSaved && widget.onNextChapter != null)
                    _Action(
                      label: '→ 写下一章',
                      primary: true,
                      onTap: widget.onNextChapter,
                    )
                  else
                    _Action(
                      label: widget.summaryAutoSaved
                          ? '✓ 重新写入梗概'
                          : '✓ 写入本章梗概',
                      primary: true,
                      onTap: suggestion.isEmpty ? null : widget.onAdopt,
                    ),
                  if (widget.onEditSummary != null)
                    _Action(label: '编辑梗概', onTap: widget.onEditSummary),
                ] else if (suggestion.target.isNotEmpty ||
                    suggestion.kind.replacesChapter)
                  _Action(
                    label: '✓ 采纳替换',
                    primary: true,
                    onTap: suggestion.isEmpty ? null : widget.onAdopt,
                  )
                else
                  _Action(
                    label: '✓ 写入正文',
                    primary: true,
                    onTap: suggestion.isEmpty ? null : widget.onInsert,
                  ),
                if (suggestion.kind != AiTaskKind.summary &&
                    (suggestion.target.isNotEmpty ||
                        suggestion.kind.replacesChapter))
                  _Action(
                    label: '↵ 插入后方',
                    onTap: suggestion.isEmpty ? null : widget.onInsert,
                  ),
                if (widget.onContinue != null &&
                    !suggestion.isEmpty &&
                    (warning.isNotEmpty ||
                        suggestion.cancelled ||
                        suggestion.timedOut ||
                        suggestion.restoredFromCheckpoint ||
                        error.isNotEmpty))
                  _Action(label: '▸ 继续补完', onTap: widget.onContinue),
                _Action(
                  label: suggestion.kind == AiTaskKind.summary
                      ? '↻ 重新总结'
                      : '↻ 换一版',
                  onTap: widget.onRetry,
                ),
                _Action(
                  label: suggestion.kind == AiTaskKind.summary &&
                          widget.summaryAutoSaved
                      ? '✕ 收起'
                      : '✕ 放弃',
                  onTap: widget.onDiscard,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 逐段流式正文渲染：严格按自然段拆分，无行数上限裁切，边生成边逐段呈现。
class _ParagraphStreamBody extends StatelessWidget {
  const _ParagraphStreamBody({
    required this.text,
    required this.streaming,
    this.maxLines,
  });

  final String text;
  final bool streaming;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final style = ParagraphStyleScope.of(context);
    final bodyStyle = style.bodyStyle(context);

    if (maxLines != null) {
      return Text(
        text.trim(),
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: bodyStyle,
      );
    }

    final paragraphs = splitParagraphs(text);
    if (paragraphs.isEmpty) {
      return Text(text, style: bodyStyle);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < paragraphs.length; i++)
          Padding(
            padding: EdgeInsets.only(
              bottom: i == paragraphs.length - 1
                  ? 0
                  : style.paragraphSpacing + 2,
            ),
            child: Text(
              '${style.firstLineIndent ? '　　' : ''}${paragraphs[i]}'
              '${streaming && i == paragraphs.length - 1 ? ' ▍' : ''}',
              style: bodyStyle,
            ),
          ),
      ],
    );
  }
}

class _AlertBox extends StatelessWidget {
  const _AlertBox({
    required this.title,
    required this.message,
    required this.isError,
  });

  final String title;
  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? context.scheme.error : context.scheme.tertiary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
      decoration: ShapeDecoration(
        color: color.withValues(alpha: 0.12),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
          side: BorderSide(color: color.withValues(alpha: 0.35), width: 0.8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(FrostedGlyphs.info, size: 13, color: color),
              const SizedBox(width: 5),
              Text(
                title,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: color, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            message,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: color, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _DiffBody extends StatelessWidget {
  const _DiffBody({
    required this.spans,
    required this.base,
    this.maxLines,
  });

  final List<DiffSpan> spans;
  final TextStyle base;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final added = context.isDark
        ? context.scheme.primary.withValues(alpha: 0.28)
        : context.scheme.primary.withValues(alpha: 0.16);
    final removed = context.scheme.error.withValues(alpha: 0.14);
    final rich = RichText(
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      text: TextSpan(
        style: base.copyWith(color: context.ink),
        children: [
          for (final span in spans)
            if (span.kind == DiffKind.delete)
              TextSpan(
                text: span.text,
                style: TextStyle(
                  color: context.scheme.error,
                  decoration: TextDecoration.lineThrough,
                  backgroundColor: removed,
                ),
              )
            else if (span.kind == DiffKind.insert)
              TextSpan(
                text: span.text,
                style: TextStyle(
                  color: context.isDark
                      ? const Color(0xFFB6F0CE)
                      : const Color(0xFF0F5132),
                  backgroundColor: added,
                ),
              )
            else
              TextSpan(text: span.text),
        ],
      ),
    );
    return rich;
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.label, this.onTap, this.primary = false});

  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = primary
        ? context.scheme.onPrimary
        : (enabled ? context.inkSecondary : context.inkTertiary);
    return FrostedTapSurface(
      pill: true,
      onPressed: enabled ? onTap : null,
      fill: primary
          ? context.accent.withValues(alpha: enabled ? 1 : 0.4)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.7),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Text(
          label,
          style: AppTextStyle.caption1
              .of(context)
              .copyWith(color: fg, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// 推理模型的思维链折叠块：默认收起，点开看它怎么想的。
class ThinkingBlock extends StatefulWidget {
  const ThinkingBlock({
    super.key,
    required this.reasoning,
    this.streaming = false,
  });

  final String reasoning;
  final bool streaming;

  @override
  State<ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<ThinkingBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return FrostedTapSurface(
      radius: AppCorner.sm,
      onPressed: () => setState(() => _open = !_open),
      fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                GlyphIcon(
                  FrostedGlyphs.clock,
                  size: 13,
                  color: context.inkSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  widget.streaming ? '正在思考…' : '思维链',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(
                        color: context.inkSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const Spacer(),
                GlyphIcon(
                  _open ? Glyphs.chevronDown : Glyphs.chevronForward,
                  size: 13,
                  color: context.inkTertiary,
                ),
              ],
            ),
            if (_open) ...[
              const SizedBox(height: 6),
              Text(
                widget.reasoning,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: context.inkSecondary, height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
