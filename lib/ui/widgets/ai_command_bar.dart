import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../ai_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'model_switch_pill.dart';
import 'thinking_level_selector.dart';

/// 纯 AI 写作模式的底部液态玻璃功能栏：
/// 左侧一键切模型，右侧列出全部 AI 写作功能，点击任意功能弹出要求与字数限定窗。
class AiCommandBar extends StatelessWidget {
  const AiCommandBar({
    super.key,
    required this.hasSelection,
    required this.busy,
    required this.onRun,
    required this.onStop,
  });

  final bool hasSelection;
  final bool busy;
  final void Function(AiTaskKind kind) onRun;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return FrostedBlurBar(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              const SizedBox(width: 10),
              if (busy)
                FrostedTapSurface(
                  pill: true,
                  onPressed: onStop,
                  fill: context.scheme.error.withValues(alpha: 0.16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const ActivityIndicator(size: 12),
                        const SizedBox(width: 5),
                        Text(
                          '停止',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.scheme.error,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                const ModelSwitchPill(),
                const SizedBox(width: 5),
                const ThinkingLevelPill(),
              ],
              const SizedBox(width: 6),
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(right: 10),
                  children: [
                    _chip(
                      context,
                      AiTaskKind.fullChapter,
                      FotextGlyphs.ai,
                      highlight: true,
                    ),
                    _chip(
                      context,
                      AiTaskKind.continueWriting,
                      FotextGlyphs.write,
                      highlight: !hasSelection,
                    ),
                    _chip(
                      context,
                      AiTaskKind.custom,
                      FotextGlyphs.spark,
                      highlight: hasSelection,
                    ),
                    _chip(
                      context,
                      AiTaskKind.polish,
                      FotextGlyphs.quill,
                      highlight: hasSelection,
                    ),
                    _chip(context, AiTaskKind.summary, FotextGlyphs.lore),
                    _chip(
                      context,
                      AiTaskKind.generateTitle,
                      FotextGlyphs.spark,
                    ),
                    _chip(context, AiTaskKind.expand, FrostedGlyphs.edit),
                    _chip(context, AiTaskKind.condense, FrostedGlyphs.sort),
                    _chip(context, AiTaskKind.dialogue, FrostedGlyphs.comment),
                    _chip(context, AiTaskKind.brainstorm, FotextGlyphs.spark),
                    _chip(context, AiTaskKind.review, FrostedGlyphs.rule),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    AiTaskKind kind,
    Glyph glyph, {
    bool highlight = false,
  }) {
    final fg = highlight ? context.accent : context.inkSecondary;
    return Padding(
      padding: const EdgeInsets.only(right: 6, top: 9, bottom: 9),
      child: FrostedTapSurface(
        pill: true,
        onPressed: busy ? null : () => onRun(kind),
        fill: highlight
            ? context.accent.withValues(alpha: 0.14)
            : context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlyphIcon(glyph, size: 13, color: fg),
              const SizedBox(width: 4),
              Text(
                kind.label,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: fg,
                      fontWeight: highlight ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
