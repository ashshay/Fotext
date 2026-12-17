import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/llm/provider_models.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 当前档位的说明文案，设置页与系统提示词页共用。
String thinkingLevelDescription(ThinkingLevel level) => switch (level) {
  ThinkingLevel.auto =>
    '自动：不额外指定档位，沿用任务默认与酒馆预设。推演、审稿按原逻辑开启思考，正文不主动开启；预设自带 reasoning_effort 时照常发送。',
  ThinkingLevel.off =>
    '关闭：尽量不思考。Claude 省略 thinking，Gemini 发送关闭 / 最低档，OpenAI 兼容渠道按供应商换算关闭参数；不支持关闭的模型会按最低档运行。',
  ThinkingLevel.low => '低：思考更短、出文更快，适合润色和短续写。',
  ThinkingLevel.medium => '中：均衡档，适合大多数写作与对话。',
  ThinkingLevel.high => '高：更深入的推理，适合剧情推演、整章审稿与复杂改稿，耗时和思考 token 会更高。',
};

/// 极简档位提示，供紧凑弹窗选择列表展示。
String thinkingLevelShortHint(ThinkingLevel level) => switch (level) {
  ThinkingLevel.auto => '沿用任务默认与酒馆预设',
  ThinkingLevel.off => '尽量关闭思考，不支持关闭的模型退至最低档',
  ThinkingLevel.low => '思考更短、响应更快',
  ThinkingLevel.medium => '速度与推理深度均衡',
  ThinkingLevel.high => '更深入推理，适合推演、审稿与复杂改稿',
};

/// 模型思考强度选择器：自动 / 关闭 / 低 / 中 / 高。
///
/// 写入 [FotextSettings.thinkingLevel]，下一次请求立即生效；三家协议的具体
/// 参数换算在各自的适配器里完成。
class ThinkingLevelSelector extends StatelessWidget {
  const ThinkingLevelSelector({
    super.key,
    this.compact = false,
    this.enabled = true,
  });

  /// 紧凑模式：用于弹窗与工具栏内联切换。
  final bool compact;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    return Wrap(
      spacing: compact ? 5 : 6,
      runSpacing: compact ? 5 : 6,
      children: [
        for (final level in ThinkingLevel.values)
          _chip(
            context,
            level: level,
            selected: settings.thinkingLevel == level,
            onTap: enabled ? () => settings.setThinkingLevel(level) : null,
          ),
      ],
    );
  }

  Widget _chip(
    BuildContext context, {
    required ThinkingLevel level,
    required bool selected,
    required VoidCallback? onTap,
  }) => FrostedTapSurface(
    pill: true,
    fill: selected
        ? context.accent.withValues(alpha: 0.16)
        : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
    onPressed: onTap,
    child: Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 4 : 6,
      ),
      child: Text(
        level.label,
        style: (compact ? AppTextStyle.caption2 : AppTextStyle.caption1)
            .of(context)
            .copyWith(
              color: selected ? context.accent : context.inkSecondary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
      ),
    ),
  );
}

/// 紧凑思考强度胶囊：与模型胶囊并排放在底栏/输入窗，轻点一键切换五档强度。
class ThinkingLevelPill extends StatelessWidget {
  const ThinkingLevelPill({
    super.key,
    this.compact = true,
    this.enabled = true,
  });

  final bool compact;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    final level = settings.thinkingLevel;
    final active = level.enabled;
    final label = compact
        ? (level == ThinkingLevel.auto ? '思考' : '思考·${level.label}')
        : '思考：${level.label}';
    final fg = active ? context.accent : context.inkSecondary;

    return FrostedTapSurface(
      pill: true,
      fill: active
          ? context.accent.withValues(alpha: 0.14)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      onPressed: enabled ? () => showThinkingLevelPicker(context) : null,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: 5,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(FotextGlyphs.thinking, size: 12, color: fg),
            const SizedBox(width: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(
                    color: fg,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
            ),
            const SizedBox(width: 2),
            GlyphIcon(Glyphs.chevronDown, size: 10, color: fg),
          ],
        ),
      ),
    );
  }
}

/// 弹出思考强度选择列表，选中后立即写入 [FotextSettings.thinkingLevel]。
Future<ThinkingLevel?> showThinkingLevelPicker(BuildContext context) async {
  final settings = context.read<FotextSettings>();
  final current = settings.thinkingLevel;
  final picked = await showFrostedChoices<ThinkingLevel>(
    context,
    title: '切换思考强度',
    choices: [
      for (final level in ThinkingLevel.values)
        FrostedChoice(
          value: level,
          label: level.label,
          subtitle: thinkingLevelShortHint(level),
          selected: level == current,
        ),
    ],
  );
  if (picked == null) return null;
  settings.setThinkingLevel(picked);
  if (context.mounted) {
    showFrostedToast(context, '思考强度已切到「${picked.label}」');
  }
  return picked;
}
