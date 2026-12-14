import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/llm/provider_models.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'common.dart';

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

/// 模型思考强度选择器：自动 / 关闭 / 低 / 中 / 高。
///
/// 写入 [FotextSettings.thinkingLevel]，下一次请求立即生效；三家协议的具体
/// 参数换算在各自的适配器里完成。
class ThinkingLevelSelector extends StatelessWidget {
  const ThinkingLevelSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final level in ThinkingLevel.values)
          _chip(
            context,
            level: level,
            selected: settings.thinkingLevel == level,
            onTap: () => settings.setThinkingLevel(level),
          ),
      ],
    );
  }

  Widget _chip(
    BuildContext context, {
    required ThinkingLevel level,
    required bool selected,
    required VoidCallback onTap,
  }) => FrostedTapSurface(
    pill: true,
    fill: selected
        ? context.accent.withValues(alpha: 0.16)
        : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
    onPressed: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Text(
        level.label,
        style: AppTextStyle.caption1
            .of(context)
            .copyWith(
              color: selected ? context.accent : context.inkSecondary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
      ),
    ),
  );
}
