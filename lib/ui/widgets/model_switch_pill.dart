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
import 'thinking_level_selector.dart';

/// 模型胶囊：一眼看出当前槽位实际使用的模型，点开弹层即可切换模型并同步调节思考强度。
class ModelSwitchPill extends StatelessWidget {
  const ModelSwitchPill({
    super.key,
    this.compact = true,
    this.slot = ModelRouteSlot.text,
    this.forTavern = false,
    this.showSlotLabel = false,
    this.enabled = true,
  });

  /// 窄栏时压紧最大宽度，宽栏或弹层内适当放宽。
  final bool compact;

  /// 要读写的任务路由槽位。
  final ModelRouteSlot slot;

  /// 兼容旧调用：为 true 时等价于 [ModelRouteSlot.tavern]。
  final bool forTavern;

  /// 是否在模型名前附加简短槽位名（例如 `摘要 · gpt-4o-mini`）。
  final bool showSlotLabel;

  final bool enabled;

  ModelRouteSlot get _effectiveSlot => forTavern ? ModelRouteSlot.tavern : slot;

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
    // 订阅 vault，确保配置完 Key 或拉取模型后胶囊状态即时刷新。
    context.watch<ProviderVault>();
    final activeSlot = _effectiveSlot;
    final route = settings.modelRoute.effectiveFor(activeSlot);
    final short = shortModelName(route);
    final hasRoute = RouteTarget.parse(route) != null;
    final label = showSlotLabel ? '${activeSlot.shortLabel} · $short' : short;

    return FrostedTapSurface(
      pill: true,
      fill: hasRoute
          ? context.accent.withValues(alpha: 0.14)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      onPressed: enabled ? () => showModelRouteSheet(context, activeSlot) : null,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 9 : 10,
          vertical: 5,
        ),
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
              constraints: BoxConstraints(maxWidth: compact ? 92 : 180),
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
            const SizedBox(width: 2),
            GlyphIcon(
              Glyphs.chevronDown,
              size: 10,
              color: hasRoute ? context.accent : context.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 统一的「模型 + 思考强度」快捷切换条，用于所有 AI 调用弹层与面板。
class AiQuickConfigBar extends StatelessWidget {
  const AiQuickConfigBar({
    super.key,
    this.slot = ModelRouteSlot.text,
    this.inlineThinking = true,
    this.showSlotLabel,
    this.enabled = true,
  });

  final ModelRouteSlot slot;

  /// 为 true 时直接内联展开五档思考强度芯片（一键切换）；为 false 时以单枚胶囊收拢。
  final bool inlineThinking;

  /// 默认在非正文槽位上显示简短槽位前缀，避免用户误以为改的是正文模型。
  final bool? showSlotLabel;

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final prefixSlot = showSlotLabel ?? (slot != ModelRouteSlot.text);
    if (!inlineThinking) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ModelSwitchPill(
            slot: slot,
            compact: false,
            showSlotLabel: prefixSlot,
            enabled: enabled,
          ),
          ThinkingLevelPill(compact: false, enabled: enabled),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: ShapeDecoration(
        color: context.scheme.surfaceContainerHighest.withValues(alpha: 0.36),
        shape: AppShape.all(context.corner(AppCorner.md)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '模型',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkTertiary),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: ModelSwitchPill(
                  slot: slot,
                  compact: false,
                  showSlotLabel: prefixSlot,
                  enabled: enabled,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                '思考',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkTertiary),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ThinkingLevelSelector(compact: true, enabled: enabled),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 打开「切换模型与思考强度」底部弹层，供 [ModelSwitchPill] 与各 AI 入口复用。
Future<void> showModelRouteSheet(
  BuildContext context,
  ModelRouteSlot slot,
) {
  return showFormSheet<void>(
    context: context,
    builder: (_) => _ModelRouteSwitchSheet(slot: slot),
  );
}

class _ModelRouteSwitchSheet extends StatefulWidget {
  const _ModelRouteSwitchSheet({required this.slot});

  final ModelRouteSlot slot;

  @override
  State<_ModelRouteSwitchSheet> createState() => _ModelRouteSwitchSheetState();
}

class _ModelRouteSwitchSheetState extends State<_ModelRouteSwitchSheet> {
  final TextEditingController _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    final vault = context.watch<ProviderVault>();
    final slot = widget.slot;
    final options = vault.routeOptions;
    final current = settings.modelRoute.effectiveFor(slot);
    final raw = settings.modelRoute.rawFor(slot);
    final isFallback = settings.modelRoute.isFallbackFor(slot);
    final fallbackSource = settings.modelRoute.fallbackSourceFor(slot);
    final canClearOverride =
        slot != ModelRouteSlot.text &&
        raw.isNotEmpty &&
        settings.modelRoute.hasFallbackWithout(slot);
    final query = _search.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? options
        : options
              .where(
                (o) =>
                    o.model.toLowerCase().contains(query) ||
                    o.provider.toLowerCase().contains(query),
              )
              .toList(growable: false);
    final bottom = MediaQuery.paddingOf(context).bottom;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 560),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FotextGlyphs.ai, size: 18, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '切换${slot.label}',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      if (isFallback)
                        Text(
                          '当前跟随${fallbackSource?.label ?? '上游槽位'}（${ModelSwitchPill.shortModelName(current)}），选定后单独指定',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        )
                      else
                        Text(
                          slot.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        ),
                    ],
                  ),
                ),
                if (canClearOverride)
                  TextButton(
                    onPressed: () {
                      settings.setModelRoute(
                        settings.modelRoute.withSlot(slot, ''),
                      );
                      Navigator.of(context).pop();
                      showFrostedToast(context, '${slot.label}已恢复跟随默认');
                    },
                    child: const Text('恢复跟随'),
                  ),
                IconButton(
                  icon: const GlyphIcon(Glyphs.close, size: 19),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: '关闭',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: ShapeDecoration(
                color: context.scheme.surfaceContainerHighest.withValues(
                  alpha: 0.36,
                ),
                shape: AppShape.all(context.corner(AppCorner.md)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      GlyphIcon(
                        FotextGlyphs.thinking,
                        size: 13,
                        color: context.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '思考强度',
                        style: AppTextStyle.caption1.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        settings.thinkingLevel.label,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(
                              color: context.accent,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const ThinkingLevelSelector(compact: true),
                ],
              ),
            ),
            if (options.length > 6) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索模型或服务商…',
                  prefixIcon: GlyphIcon(
                    Glyphs.search,
                    size: 15,
                    color: context.inkTertiary,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (options.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  '还没有可用的模型：请前往「我的 → AI 服务商与模型」给一家服务商填写 API Key。',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.inkSecondary),
                ),
              )
            else if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  '没有匹配的模型',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.inkTertiary),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final option = visible[index];
                    final selected = option.route == current;
                    return FrostedTapSurface(
                      radius: AppCorner.md,
                      fill: selected
                          ? context.accent.withValues(alpha: 0.12)
                          : const Color(0x00000000),
                      onPressed: () {
                        settings.setModelRoute(
                          settings.modelRoute.withSlot(slot, option.route),
                        );
                        Navigator.of(context).pop();
                        showFrostedToast(
                          context,
                          '${slot.label}已切到 ${ModelSwitchPill.shortModelName(option.route)}',
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _short(option.model),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline
                                        .of(context, emphasized: selected)
                                        .copyWith(
                                          color: selected
                                              ? context.accent
                                              : context.ink,
                                        ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    option.provider,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.caption2
                                        .of(context)
                                        .copyWith(color: context.inkTertiary),
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              GlyphIcon(
                                Glyphs.check,
                                size: 17,
                                color: context.accent,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _short(String model) {
    final slash = model.lastIndexOf('/');
    return slash >= 0 ? model.substring(slash + 1) : model;
  }
}

/// 弹出轻量「生成方式与稳定性」设置面板（非流式接收 / 自动抗截断 / 写前梗概 / 尾部衔接）。
Future<void> showGenerationModeSheet(BuildContext context) {
  return showFormSheet<void>(
    context: context,
    builder: (sheetCtx) {
      final settings = sheetCtx.watch<FotextSettings>();
      final bottom = MediaQuery.paddingOf(sheetCtx).bottom;
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlyphIcon(
                    FotextGlyphs.ai,
                    size: 18,
                    color: sheetCtx.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '生成方式与稳定性',
                      style: AppTextStyle.headline.of(
                        sheetCtx,
                        emphasized: true,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const GlyphIcon(Glyphs.close, size: 19),
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    tooltip: '关闭',
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '非流式接收',
                          style: AppTextStyle.subheadline.of(sheetCtx),
                        ),
                        Text(
                          '等待完整回复后显示，适合不稳定代理或不支持 SSE 的中转',
                          style: AppTextStyle.caption2
                              .of(sheetCtx)
                              .copyWith(color: sheetCtx.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: settings.aiNonStreaming,
                    onChanged: settings.setAiNonStreaming,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '自动抗截断续写',
                          style: AppTextStyle.subheadline.of(sheetCtx),
                        ),
                        Text(
                          '输出达长度上限或断流时自动无缝续写（最多 2 轮）',
                          style: AppTextStyle.caption2
                              .of(sheetCtx)
                              .copyWith(color: sheetCtx.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: settings.aiAutoContinue,
                    onChanged: settings.setAiAutoContinue,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '提示：流式生成期间每约 0.5 秒自动保存本地检查点；连续 3 分钟无有效输出（纯心跳包除外）会自动中止并保留已生成内容。',
                style: AppTextStyle.caption2
                    .of(sheetCtx)
                    .copyWith(color: sheetCtx.inkTertiary, height: 1.4),
              ),
            ],
          ),
        ),
      );
    },
  );
}
