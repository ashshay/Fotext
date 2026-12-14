import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/context_packer.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 上下文胶囊：`上下文 6.4k · 命中 4 张设定卡`。
///
/// 点开是一份完全透明的账单——这次到底把哪些设定卡、哪几章前情摘要、多少字的
/// 聚焦窗口喂给了模型，逐块列出来，作者可以据此判断 AI 是「失忆」还是「被灌了太多」。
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
      onPressed: () => _show(context),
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

  Future<void> _show(BuildContext context) {
    return showFloatingDialog<void>(
      context: context,
      child: AlertDialog(
        title: '这次喂给了 AI 什么',
        showRim: false,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '预算 ${pack.budgetTokens} tok · 实际 ${pack.estimatedTokens} tok'
                  '${pack.truncated ? '（超预算，已按摘要 → 锚点 → 非常驻卡 的顺序裁剪）' : ''}',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.inkSecondary),
                ),
                const SizedBox(height: 10),
                for (final block in pack.blocks) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          block.label,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${block.tokens} tok',
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    block.content.length > 160
                        ? '${block.content.substring(0, 160)}…'
                        : block.content,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.inkSecondary, height: 1.45),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
