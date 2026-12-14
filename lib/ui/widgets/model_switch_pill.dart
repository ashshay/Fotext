import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/llm/provider_models.dart';
import '../../data/provider_vault.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 顶栏的模型胶囊：一眼看出现在用的是哪个模型，点一下就能换。
///
/// 写作现场最怕「写到一半发现模型选错了还得退出去改设置」，所以它常驻在
/// 章节页顶栏，长按弹出全量清单（按服务商分组），点了立刻生效——不影响正文、
/// 不打断光标，下一次生成就用新模型。
class ModelSwitchPill extends StatelessWidget {
  const ModelSwitchPill({
    super.key,
    this.compact = true,
    this.forTavern = false,
  });

  /// 顶栏窄的时候只显示模型短名，宽的时候带服务商。
  final bool compact;

  /// 为 true 时读写酒馆对话路由（`modelRoute.tavern`，空时回退 `text`）。
  final bool forTavern;

  /// 把 `providerId::model` 里的模型名压短：`moonshotai/Kimi-K3` → `Kimi-K3`。
  static String shortModelName(String route) {
    final target = RouteTarget.parse(route);
    if (target == null) return '未选模型';
    final slash = target.model.lastIndexOf('/');
    final name = slash >= 0 ? target.model.substring(slash + 1) : target.model;
    return name.isEmpty ? target.model : name;
  }

  static String providerName(ProviderVault vault, String route) {
    final target = RouteTarget.parse(route);
    if (target == null) return '';
    return vault.byId(target.providerId)?.name ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    final vault = context.watch<ProviderVault>();
    final route = forTavern
        ? settings.modelRoute.effectiveTavern
        : settings.modelRoute.text;
    final label = shortModelName(route);
    final hasRoute = RouteTarget.parse(route) != null;

    return FrostedTapSurface(
      pill: true,
      fill: hasRoute
          ? context.accent.withValues(alpha: 0.14)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      onPressed: () => _pick(context, settings, vault),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              hasRoute ? FotextGlyphs.ai : FrostedGlyphs.key,
              size: 12,
              color: hasRoute ? context.accent : context.inkTertiary,
            ),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 92 : 160),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(
                      color: hasRoute ? context.accent : context.inkSecondary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            if (hasRoute) ...[
              const SizedBox(width: 2),
              GlyphIcon(Glyphs.chevronDown, size: 10, color: context.accent),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pick(
    BuildContext context,
    FotextSettings settings,
    ProviderVault vault,
  ) async {
    final options = vault.routeOptions;
    if (options.isEmpty) {
      showFrostedToast(context, '还没有可用的模型：先给一家服务商填 Key');
      return;
    }
    // 只有一家模型时不用弹窗，直接告诉他现状。
    if (options.length == 1) {
      showFrostedToast(
        context,
        '现在只有 ${options.first.model} 可用；多选几个模型要回「我的 → AI 服务商」',
      );
      return;
    }
    final current = forTavern
        ? settings.modelRoute.effectiveTavern
        : settings.modelRoute.text;
    final picked = await showFrostedChoices<String>(
      context,
      title: forTavern ? '切换酒馆模型' : '切换正文模型',
      choices: [
        for (final option in options)
          FrostedChoice(
            value: option.route,
            label: _short(option.model),
            subtitle: option.provider,
            selected: option.route == current,
          ),
      ],
    );
    if (picked == null) return;
    settings.setModelRoute(
      forTavern
          ? settings.modelRoute.copyWith(tavern: picked)
          : settings.modelRoute.copyWith(text: picked),
    );
    if (context.mounted) {
      showFrostedToast(context, '已切到 ${shortModelName(picked)}，下一次生成生效');
    }
  }

  String _short(String model) {
    final slash = model.lastIndexOf('/');
    return slash >= 0 ? model.substring(slash + 1) : model;
  }
}
