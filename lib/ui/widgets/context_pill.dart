import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/context_packer.dart';
import '../../core/llm/provider_models.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 把 Token 用量与缓存命中率格式化成紧凑文案（例如 `12.4k↑ 620↓ · 缓存 78%`）。
String formatTokenUsage({
  required int promptTokens,
  required int completionTokens,
  required int cachedTokens,
}) {
  String fmt(int n) => n >= 1000 ? '${(n / 1000).toStringAsFixed(1)}k' : '$n';
  final parts = <String>[];
  if (promptTokens > 0) parts.add('${fmt(promptTokens)}↑');
  if (completionTokens > 0) parts.add('${fmt(completionTokens)}↓');
  if (promptTokens > 0 && cachedTokens > 0) {
    final pct = ((cachedTokens / promptTokens).clamp(0.0, 1.0) * 100).round();
    parts.add('缓存 $pct%');
  }
  return parts.join(' ');
}

/// 上下文胶囊：`上下文 6.4k · 命中 4 张设定卡`。
class ContextPill extends StatelessWidget {
  const ContextPill({super.key, required this.pack, this.compact = true});

  final ContextPack pack;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = pack.estimatedTokens >= 1000
        ? '${(pack.estimatedTokens / 1000).toStringAsFixed(1)}k'
        : '${pack.estimatedTokens}';
    return FrostedTapSurface(
      pill: true,
      onPressed: () => showSubmissionLogDialog(
        context,
        systemPrompt: pack.system,
        blocks: pack.blocks,
        userMessage: pack.userMessage,
        budgetTokens: pack.budgetTokens,
        estimatedTokens: pack.estimatedTokens,
        truncated: pack.truncated,
      ),
      fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              FrostedGlyphs.info,
              size: compact ? 11 : 13,
              color: context.inkSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              compact
                  ? '上下文 $tokens'
                  : '上下文 $tokens · 命中 ${pack.hitLore.length} 张设定卡',
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.inkSecondary),
            ),
            if (pack.truncated) ...[
              const SizedBox(width: 4),
              Text(
                '已裁剪',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.scheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 紧凑「提交日志 / 缓存命中率」胶囊：点开展示三级可折叠提交日志。
class SubmissionLogPill extends StatelessWidget {
  const SubmissionLogPill({
    super.key,
    this.systemPrompt = '',
    this.blocks = const [],
    this.userMessage = '',
    this.usage,
    this.model = '',
  });

  final String systemPrompt;
  final List<ContextBlock> blocks;
  final String userMessage;
  final LlmChunk? usage;
  final String model;

  @override
  Widget build(BuildContext context) {
    final u = usage;
    final usageText = u == null
        ? ''
        : formatTokenUsage(
            promptTokens: u.promptTokens,
            completionTokens: u.completionTokens,
            cachedTokens: u.cachedTokens,
          );
    final hasCache = u != null && u.cacheHitRatio != null;
    final label = usageText.isNotEmpty
        ? usageText
        : (blocks.isNotEmpty ? '上下文 ${blocks.length} 块' : '提交日志');
    return FrostedTapSurface(
      pill: true,
      onPressed: () => showSubmissionLogDialog(
        context,
        systemPrompt: systemPrompt,
        blocks: blocks,
        userMessage: userMessage,
        usage: usage,
        model: model,
      ),
      fill: hasCache
          ? context.accent.withValues(alpha: 0.12)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              FrostedGlyphs.info,
              size: 11,
              color: hasCache ? context.accent : context.inkTertiary,
            ),
            const SizedBox(width: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(
                    color: hasCache ? context.accent : context.inkSecondary,
                    fontWeight: hasCache ? FontWeight.w600 : FontWeight.w400,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 三级可折叠「提交日志」弹窗：预设与系统提示词 / 上下文明细 / 本轮提交提示词。
Future<void> showSubmissionLogDialog(
  BuildContext context, {
  String title = '提交日志',
  String systemPrompt = '',
  List<ContextBlock> blocks = const [],
  String userMessage = '',
  LlmChunk? usage,
  String model = '',
  int? estimatedTokens,
  int? budgetTokens,
  bool truncated = false,
}) {
  return showFormSheet<void>(
    context: context,
    builder: (_) => _SubmissionLogSheet(
      title: title,
      systemPrompt: systemPrompt,
      blocks: blocks,
      userMessage: userMessage,
      usage: usage,
      model: model,
      estimatedTokens: estimatedTokens,
      budgetTokens: budgetTokens,
      truncated: truncated,
    ),
  );
}

class _SubmissionLogSheet extends StatefulWidget {
  const _SubmissionLogSheet({
    required this.title,
    required this.systemPrompt,
    required this.blocks,
    required this.userMessage,
    this.usage,
    required this.model,
    this.estimatedTokens,
    this.budgetTokens,
    required this.truncated,
  });

  final String title;
  final String systemPrompt;
  final List<ContextBlock> blocks;
  final String userMessage;
  final LlmChunk? usage;
  final String model;
  final int? estimatedTokens;
  final int? budgetTokens;
  final bool truncated;

  @override
  State<_SubmissionLogSheet> createState() => _SubmissionLogSheetState();
}

class _SubmissionLogSheetState extends State<_SubmissionLogSheet> {
  bool _openSystem = false;
  bool _openContext = true;
  bool _openUser = true;
  final Set<int> _expandedBlocks = <int>{};

  Future<void> _copy(String label, String text) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showFrostedToast(context, '已复制$label');
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxHeight = (MediaQuery.sizeOf(context).height * 0.82).clamp(
      360.0,
      620.0,
    );
    final u = widget.usage;
    final usageLine = u == null
        ? ''
        : formatTokenUsage(
            promptTokens: u.promptTokens,
            completionTokens: u.completionTokens,
            cachedTokens: u.cachedTokens,
          );
    final metaParts = <String>[
      if (widget.model.isNotEmpty) widget.model,
      if (usageLine.isNotEmpty) usageLine,
      if (widget.estimatedTokens != null && widget.budgetTokens != null)
        '估算 ${widget.estimatedTokens} / ${widget.budgetTokens} tok',
      if (widget.truncated) '已按预算裁剪',
    ];

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FrostedGlyphs.info, size: 18, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      if (metaParts.isNotEmpty)
                        Text(
                          metaParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const GlyphIcon(Glyphs.close, size: 19),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: '关闭',
                ),
              ],
            ),
            if (u != null && u.promptTokens > 0) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FrostedTag(label: '输入 ${u.promptTokens} tok'),
                  FrostedTag(
                    label: '输出 ${u.completionTokens} tok',
                    color: context.inkSecondary,
                  ),
                  if (u.cachedTokens > 0)
                    FrostedTag(
                      label:
                          '缓存命中 ${u.cachedTokens}（${((u.cacheHitRatio ?? 0) * 100).round()}%）',
                      color: context.accent,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (widget.systemPrompt.trim().isNotEmpty)
                    _tier(
                      context,
                      title: '1. 预设与系统提示词',
                      subtitle: '${widget.systemPrompt.length} 字',
                      open: _openSystem,
                      onToggle: () =>
                          setState(() => _openSystem = !_openSystem),
                      onCopy: () => _copy('系统提示词', widget.systemPrompt),
                      child: Text(
                        widget.systemPrompt,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: context.inkSecondary,
                              height: 1.45,
                            ),
                      ),
                    ),
                  if (widget.blocks.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _tier(
                      context,
                      title: '2. 上下文明细',
                      subtitle: '${widget.blocks.length} 块',
                      open: _openContext,
                      onToggle: () =>
                          setState(() => _openContext = !_openContext),
                      child: Column(
                        children: [
                          for (var i = 0; i < widget.blocks.length; i++)
                            _blockTile(context, i, widget.blocks[i]),
                        ],
                      ),
                    ),
                  ],
                  if (widget.userMessage.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _tier(
                      context,
                      title: '3. 本轮提交提示词',
                      subtitle: '${widget.userMessage.length} 字',
                      open: _openUser,
                      onToggle: () => setState(() => _openUser = !_openUser),
                      onCopy: () => _copy('本轮提示词', widget.userMessage),
                      child: Text(
                        widget.userMessage,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: context.inkSecondary,
                              height: 1.45,
                            ),
                      ),
                    ),
                  ],
                  if (widget.systemPrompt.trim().isEmpty &&
                      widget.blocks.isEmpty &&
                      widget.userMessage.trim().isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        '本次没有记录到提交日志（例如从旧检查点恢复）。',
                        textAlign: TextAlign.center,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tier(
    BuildContext context, {
    required String title,
    required String subtitle,
    required bool open,
    required VoidCallback onToggle,
    required Widget child,
    VoidCallback? onCopy,
  }) => FrostedCard(
    padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: AppTextStyle.footnote.of(context, emphasized: true),
                ),
              ),
              Text(
                subtitle,
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkTertiary),
              ),
              if (onCopy != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  icon: GlyphIcon(
                    FrostedGlyphs.copy,
                    size: 14,
                    color: context.inkTertiary,
                  ),
                  onPressed: onCopy,
                  tooltip: '复制',
                ),
              ],
              GlyphIcon(
                open ? Glyphs.chevronDown : Glyphs.chevronForward,
                size: 14,
                color: context.inkTertiary,
              ),
            ],
          ),
        ),
        if (open) ...[const SizedBox(height: 8), child],
      ],
    ),
  );

  Widget _blockTile(BuildContext context, int index, ContextBlock block) {
    final open = _expandedBlocks.contains(index);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: FrostedTapSurface(
        radius: AppCorner.sm,
        fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        onPressed: () {
          setState(() {
            if (!open) {
              _expandedBlocks.add(index);
            } else {
              _expandedBlocks.remove(index);
            }
          });
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      block.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ),
                  Text(
                    '${block.tokens} tok',
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkTertiary),
                  ),
                  const SizedBox(width: 4),
                  GlyphIcon(
                    open ? Glyphs.chevronDown : Glyphs.chevronForward,
                    size: 12,
                    color: context.inkTertiary,
                  ),
                ],
              ),
              if (open) ...[
                const SizedBox(height: 5),
                Text(
                  block.content,
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkSecondary, height: 1.45),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
