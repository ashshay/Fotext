import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/llm/llm_client.dart';
import '../../core/llm/provider_catalog.dart';
import '../../core/llm/provider_models.dart';
import '../../data/provider_vault.dart';
import '../../data/settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import '../widgets/model_picker.dart';
import '../widgets/model_switch_pill.dart';
import '../widgets/thinking_level_selector.dart';

/// AI 服务商中心：24 家开箱即用的直连渠道、三路任务分工、连通性测速。
class SettingsProvidersPage extends StatefulWidget {
  const SettingsProvidersPage({super.key});

  @override
  State<SettingsProvidersPage> createState() => _SettingsProvidersPageState();
}

class _SettingsProvidersPageState extends State<SettingsProvidersPage> {
  bool _busy = false;

  Future<void> _edit(ProviderConfig provider) async {
    await showFloatingDialog<void>(
      context: context,
      child: _ProviderEditor(
        provider: provider,
        hint: ProviderCatalog.byId(provider.presetId)?.hint ?? '',
        onSaved: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Future<void> _ping(ProviderConfig provider) async {
    final settings = context.read<FotextSettings>();
    final route = settings.modelRoute.text.isNotEmpty
        ? settings.modelRoute.text
        : ProviderVaultRoute.forProvider(provider);
    if (route == null) {
      showFrostedToast(context, '这家还没有可用的模型名');
      return;
    }
    setState(() => _busy = true);
    try {
      final llm = context.read<LlmClient>();
      final result = await llm.pingRoute(route);
      if (!mounted) return;
      showFrostedToast(
        context,
        '首字 ${result.ttftMs}ms · ${result.tokensPerSecond.toStringAsFixed(1)} tok/s',
      );
    } on Object catch (error) {
      if (mounted) {
        showFrostedToast(context, cleanError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<ProviderVault>();
    final settings = context.watch<FotextSettings>();
    final route = settings.modelRoute;
    final configured = vault.providers.where((p) => p.isConfigured).length;

    return FrostedPage(
      title: 'AI 服务商与模型',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.pageHorizontalPadding,
              4,
              context.pageHorizontalPadding,
              0,
            ),
            child: FrostedCard(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Row(
                children: [
                  GlyphIcon(FotextGlyphs.ai, size: 20, color: context.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      configured == 0
                          ? '还没有配置任何服务商。选一家填 Key 即可使用，密钥只存在这台设备上。'
                          : '已配置 $configured 家；正文、推演与总结可以分别用不同模型。',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: context.inkSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const FrostedSectionTitle('按任务分选模型（留空自动跟随）'),
          FrostedSettingsGroup(
            children: [
              for (final slot in ModelRouteSlot.values)
                FrostedListRow(
                  title: Text(slot.label),
                  subtitle: Text(
                    _slotSubtitle(vault, route, slot),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => showModelRouteSheet(context, slot),
                ),
            ],
          ),
          const FrostedSectionTitle('模型思考强度'),
          FrostedCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '统一决定每次请求投入多少思考。档位会自动换算成各家原生参数：'
                  'OpenAI 兼容渠道走 reasoning_effort / enable_thinking / thinking，'
                  'Claude 走 thinking budget，Gemini 走 thinkingConfig。',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkTertiary, height: 1.45),
                ),
                const SizedBox(height: 10),
                const ThinkingLevelSelector(),
                const SizedBox(height: 8),
                Text(
                  thinkingLevelDescription(settings.thinkingLevel),
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkSecondary, height: 1.45),
                ),
              ],
            ),
          ),
          const FrostedSectionTitle('生成方式与稳定性'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                title: const Text('非流式接收'),
                subtitle: const Text('等待完整回复后一次显示，适合不稳定代理或不支持 SSE 的中转'),
                trailing: Switch(
                  value: settings.aiNonStreaming,
                  onChanged: settings.setAiNonStreaming,
                ),
              ),
              FrostedListRow(
                title: const Text('自动抗截断续写'),
                subtitle: const Text('输出达长度上限或异常断流时自动无缝续接（最多 2 轮）'),
                trailing: Switch(
                  value: settings.aiAutoContinue,
                  onChanged: settings.setAiAutoContinue,
                ),
              ),
              FrostedListRow(
                title: const Text('生成正文前静默生成梗概'),
                subtitle: const Text('先用章节梗概模型总结并写入，失败时弹窗三选一（重试 / 用已有 / 取消）'),
                trailing: Switch(
                  value: settings.autoSummaryBeforeWrite,
                  onChanged: settings.setAutoSummaryBeforeWrite,
                ),
              ),
              FrostedListRow(
                title: const Text('尾部衔接上一章'),
                subtitle: Text(
                  settings.useTailAnchor
                      ? '仅作当轮前情参考带上上一章末尾 ${settings.tailAnchorParagraphs} 段，不写入稳定前缀'
                      : '已关闭；写作时不自动附带上一章末尾段落',
                ),
                trailing: Switch(
                  value: settings.useTailAnchor,
                  onChanged: settings.setUseTailAnchor,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '尾部衔接段数',
                            style: AppTextStyle.footnote.of(context),
                          ),
                        ),
                        Text(
                          '${settings.tailAnchorParagraphs} 段',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: context.inkSecondary),
                        ),
                      ],
                    ),
                    Slider(
                      value: settings.tailAnchorParagraphs.toDouble(),
                      min: 1,
                      max: 20,
                      divisions: 19,
                      onChanged: (v) =>
                          settings.setTailAnchorParagraphs(v.round()),
                    ),
                  ],
                ),
              ),
            ],
          ),
          for (final group in ProviderGroup.values) ...[
            if (vault.ofGroup(group).isNotEmpty) ...[
              FrostedSectionTitle(group.label),
              FrostedSettingsGroup(
                children: [
                  for (final provider in vault.ofGroup(group))
                    _ProviderRow(
                      provider: provider,
                      busy: _busy,
                      onTap: () => _edit(provider),
                      onPing: () => _ping(provider),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  String _slotSubtitle(
    ProviderVault vault,
    ModelRoute route,
    ModelRouteSlot slot,
  ) {
    final raw = route.rawFor(slot);
    if (raw.isNotEmpty) {
      return _routeLabel(vault, raw) ?? raw;
    }
    final source = route.fallbackSourceFor(slot);
    final effective = route.effectiveFor(slot);
    if (source != null && effective.isNotEmpty) {
      final label = _routeLabel(vault, effective) ?? effective;
      return '跟随${source.label}（$label）';
    }
    return slot.description;
  }

  String? _routeLabel(ProviderVault vault, String route) {
    final target = RouteTarget.parse(route);
    if (target == null) return null;
    final provider = vault.byId(target.providerId);
    return provider == null
        ? target.model
        : '${provider.name} · ${target.model}';
  }
}

/// 给一家服务商挑一条默认路由：优先正文路由，其次第一个模型。
abstract final class ProviderVaultRoute {
  static String? forProvider(ProviderConfig provider) {
    if (provider.models.isEmpty) return null;
    return '${provider.id}::${provider.models.first}';
  }
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    required this.provider,
    required this.busy,
    required this.onTap,
    required this.onPing,
  });

  final ProviderConfig provider;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onPing;

  @override
  Widget build(BuildContext context) {
    final configured = provider.isConfigured;
    return FrostedListRow(
      leading: GlyphIcon(
        configured ? FrostedGlyphs.signIn : FrostedGlyphs.key,
        size: 18,
        color: configured ? context.accent : context.inkTertiary,
      ),
      title: Text(provider.name),
      subtitle: Text(
        '${provider.protocol.label} · ${provider.displayHost}'
        '${configured ? '' : ' · 未填 Key'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption1
            .of(context)
            .copyWith(color: context.inkSecondary),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (configured)
            IconButton(
              icon: busy
                  ? const ActivityIndicator(size: 16)
                  : const GlyphIcon(FrostedGlyphs.flame, size: 16),
              onPressed: busy ? null : onPing,
              tooltip: '测速',
            ),
          const GlyphIcon(Glyphs.chevronForward, size: 16),
        ],
      ),
      onPressed: onTap,
    );
  }
}

/// 一家服务商的编辑表单：Key、Base URL、模型清单与启用开关。
class _ProviderEditor extends StatefulWidget {
  const _ProviderEditor({
    required this.provider,
    required this.onSaved,
    this.hint = '',
  });

  final ProviderConfig provider;
  final VoidCallback onSaved;

  /// 预设自带的说明：这家要怎么填、模型名长什么样。
  final String hint;

  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<_ProviderEditor> {
  late final TextEditingController _key = TextEditingController(
    text: widget.provider.apiKey,
  );
  late final TextEditingController _base = TextEditingController(
    text: widget.provider.baseUrl,
  );
  late final TextEditingController _models = TextEditingController(
    text: widget.provider.models.join(', '),
  );
  late bool _enabled = widget.provider.enabled;
  bool _saving = false;
  bool _fetching = false;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    // 仅自动暂存非敏感的 Base URL 与模型清单，不将 API Key 写入草稿存储。
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'provider:${widget.provider.id}',
      fields: {'base': _base, 'models': _models},
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  /// 按输入框里现在的 key 与 baseUrl 去 `/models` 拉一次模型清单。
  ///
  /// 拉到就直接落库：模型清单是最容易过时的东西，用户点这一下就是为了
  /// 「换成最新的」，不该再逼他点一次保存。Command Code 与 OpenCode Zen 的
  /// `/models` 都是公开可读的，没填 key 也能先看清单。
  Future<void> _fetchModels() async {
    setState(() => _fetching = true);
    try {
      final llm = context.read<LlmClient>();
      final vault = context.read<ProviderVault>();
      final probe = widget.provider.copyWith(
        apiKey: _key.text.trim(),
        baseUrl: _base.text.trim().isEmpty
            ? widget.provider.baseUrl
            : _base.text.trim(),
      );
      final models = await llm.adapterFor(probe.protocol).listModels(probe);
      if (!mounted) return;
      if (models.isEmpty) {
        showFrostedToast(
          context,
          '这家没有返回模型清单，手填型号吧',
          level: BannerLevel.warning,
        );
        return;
      }
      // 拉回来的是「候选」，真正用哪几个交给作者勾：一百多个型号全塞进
      // 使用列表，三路分工那边会滚不完。
      final picked = await ModelPickerSheet.show(
        context,
        title: widget.provider.name,
        all: models,
        selected: widget.provider.models,
      );
      if (picked == null || !mounted) return;
      _models.text = picked.join(', ');
      await vault.save(
        probe.copyWith(
          models: picked,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _draft.commitBaseline();
      if (!mounted) return;
      setState(() {});
      widget.onSaved();
      showFrostedToast(
        context,
        picked.isEmpty
            ? '使用列表已清空（下次还能再拉）'
            : '拉到 ${models.length} 个，已选 ${picked.length} 个存好',
      );
    } on Object catch (error) {
      if (mounted) {
        showFrostedToast(context, cleanError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  @override
  void dispose() {
    _draft.dispose();
    _key.dispose();
    _base.dispose();
    _models.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final vault = context.read<ProviderVault>();
    final models = _models.text
        .split(RegExp(r'[,，\s]+'))
        .map((m) => m.trim())
        .where((m) => m.isNotEmpty)
        .toList(growable: false);
    await vault.save(
      widget.provider.copyWith(
        apiKey: _key.text.trim(),
        baseUrl: _base.text.trim().isEmpty
            ? widget.provider.baseUrl
            : _base.text.trim(),
        models: models.isEmpty ? widget.provider.models : models,
        enabled: _enabled,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _draft.clearAndDetach();
    if (!mounted) return;
    widget.onSaved();
    Navigator.of(context).pop();
    showFrostedToast(context, '已保存 ${widget.provider.name}');
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.provider.name,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () {
            _draft.clearAndDetach();
            Navigator.of(context).pop();
          },
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中' : '保存'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.provider.protocol.label} · ${widget.provider.group.label}',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary),
          ),
          if (widget.hint.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              widget.hint,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: context.inkTertiary, height: 1.4),
            ),
          ],
          const SizedBox(height: 12),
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
            controller: _key,
            obscureText: true,
            decoration: InputDecoration(
              hintText: widget.provider.group == ProviderGroup.local
                  ? '本地推理不需要 Key，留空即可'
                  : 'API Key',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _base,
            decoration: const InputDecoration(hintText: 'Base URL'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _models,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: '模型名，逗号分隔（例如 deepseek-chat, deepseek-reasoner）',
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              FrostedTapSurface(
                pill: true,
                onPressed: _fetching ? null : _fetchModels,
                fill: context.cardFill,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_fetching)
                        const ActivityIndicator(size: 12)
                      else
                        GlyphIcon(
                          FrostedGlyphs.refresh,
                          size: 12,
                          color: context.inkSecondary,
                        ),
                      const SizedBox(width: 4),
                      Text(
                        _fetching ? '拉取中' : '从 /models 拉取',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  '在模型路由里启用这家',
                  style: AppTextStyle.footnote.of(context),
                ),
              ),
              Switch(
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
