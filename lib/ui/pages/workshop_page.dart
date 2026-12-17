import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/capsule_segmented_control.dart';
import '../widgets/glyphs.dart';
import 'system_prompt_page.dart';
import 'tavern_assets_pages.dart';

/// 工坊：跨书通用的 AI 技能卡 / 文风样章库。
///
/// 这里的每一条都能在编辑器的 AI 指令舱里被挑出来直接拼进请求；
/// 内置卡不可删除，但可以改正文（改完仍算内置）。
class WorkshopPage extends StatefulWidget {
  const WorkshopPage({super.key});

  @override
  State<WorkshopPage> createState() => _WorkshopPageState();
}

class _WorkshopPageState extends State<WorkshopPage> {
  List<PromptCard> _cards = const [];
  PromptKind _kind = PromptKind.skill;
  bool _loading = true;
  int _lastTick = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.read<BookRepo>();
    final cards = await repo.prompts();
    if (!mounted) return;
    setState(() {
      _cards = cards;
      _loading = false;
    });
  }

  List<PromptCard> get _visible =>
      _cards.where((c) => c.kind == _kind).toList(growable: false);

  Future<void> _edit([PromptCard? card]) async {
    if (card == null) {
      final title = await showFrostedInputDialog(
        context,
        title: '新建${_kind.label}',
        hint: '名字，例如：雨夜氛围描写',
        draftKey: 'workshop:new_title:${_kind.name}',
      );
      if (title == null || title.trim().isEmpty || !mounted) return;
      final body = await showFrostedInputDialog(
        context,
        title: '内容',
        hint: _kind == PromptKind.skill ? '给 AI 的指令……' : '一段样章，让 AI 学这个调子……',
        multiline: true,
        draftKey: 'workshop:new_body:${_kind.name}',
      );
      if (body == null || body.trim().isEmpty || !mounted) return;
      final repo = context.read<BookRepo>();
      await repo.savePrompt(
        PromptCard(
          id: newId('prompt'),
          title: title.trim(),
          body: body.trim(),
          kind: _kind,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (mounted) await _load();
      return;
    }
    final body = await showFrostedInputDialog(
      context,
      title: card.title,
      initial: card.body,
      multiline: true,
      draftKey: 'workshop:card:${card.id}',
    );
    if (body == null || body.trim().isEmpty || !mounted) return;
    final repo = context.read<BookRepo>();
    await repo.savePrompt(
      card.copyWith(
        body: body.trim(),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _delete(PromptCard card) async {
    if (card.builtin) {
      showFrostedToast(context, '内置卡片可以改内容，但不能删');
      return;
    }
    final ok = await showFrostedConfirm(
      context,
      title: '删除「${card.title}」？',
      destructive: true,
      confirmText: '删除',
    );
    if (ok != true || !mounted) return;
    final repo = context.read<BookRepo>();
    await repo.deletePrompt(card.id);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tick = context.select<ChromeController, int>(
      (c) => c.workshopRefreshCount,
    );
    if (tick != _lastTick) {
      _lastTick = tick;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final autoHide = context.select<FotextSettings, bool>(
      (s) => s.autoHideBars,
    );
    final visible = _visible;

    return PrismScaffold(
      bar: FrostedAppBar(
        title: const Text('工坊'),
        titleTextStyle: AppTextStyle.largeTitle.of(context),
        bindChrome: true,
        actions: [
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
            onPressed: () => _edit(),
            tooltip: '新建${_kind.label}',
          ),
        ],
      ),
      body: ChromeScrollListener(
        enabled: autoHide,
        onHiddenChanged: context.read<ChromeController>().setHidden,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                8,
              ),
              child: Column(
                children: [
                  _TavernToolsStrip(),
                  const SizedBox(height: 8),
                  _KindSwitch(
                    kind: _kind,
                    skillCount: _cards
                        .where((c) => c.kind == PromptKind.skill)
                        .length,
                    styleCount: _cards
                        .where((c) => c.kind == PromptKind.style)
                        .length,
                    onChanged: (kind) => setState(() => _kind = kind),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const FrostedLoading()
                  : visible.isEmpty
                  ? FrostedEmpty(
                      title: '还没有${_kind.label}',
                      message: _kind == PromptKind.skill
                          ? '把常用的审稿、润色、扩写指令存成技能卡，编辑器里一键调用。'
                          : '贴一段你喜欢的样章，让 AI 照着这个调子写。',
                      icon: FotextGlyphs.quill,
                      action: FilledButton(
                        onPressed: () => _edit(),
                        child: Text('新建${_kind.label}'),
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        context.pageHorizontalPadding,
                        4,
                        context.pageHorizontalPadding,
                        pageBottomInset(context),
                      ),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final card = visible[index];
                        return _PromptCardTile(
                          card: card,
                          onTap: () => _edit(card),
                          onDelete: () => _delete(card),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KindSwitch extends StatelessWidget {
  const _KindSwitch({
    required this.kind,
    required this.skillCount,
    required this.styleCount,
    required this.onChanged,
  });

  final PromptKind kind;
  final int skillCount;
  final int styleCount;
  final ValueChanged<PromptKind> onChanged;

  @override
  Widget build(BuildContext context) {
    return CapsuleSegmentedControl<PromptKind>(
      value: kind,
      onChanged: onChanged,
      segments: [
        CapsuleSegment(PromptKind.skill, '技能卡', count: skillCount),
        CapsuleSegment(PromptKind.style, '文风样章', count: styleCount),
      ],
    );
  }
}

class _PromptCardTile extends StatelessWidget {
  const _PromptCardTile({
    required this.card,
    required this.onTap,
    required this.onDelete,
  });

  final PromptCard card;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final style = ParagraphStyleScope.of(context);
    return FrostedCard(
      onPressed: onTap,
      onLongPress: onDelete,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  card.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
              ),
              if (card.builtin)
                FrostedTag(label: '内置', color: context.inkSecondary)
              else
                FrostedTag(label: '自定义'),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            card.body,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: style.bodyStyle(context, color: context.inkSecondary),
          ),
        ],
      ),
    );
  }
}

/// 工坊顶部快捷入口条：系统提示词 / 预设 / 世界书 / 正则 / 人设一处统管。
class _TavernToolsStrip extends StatelessWidget {
  const _TavernToolsStrip();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _pill(
            context,
            label: '系统提示词',
            glyph: FotextGlyphs.ai,
            highlight: true,
            onTap: () => pushPage(context, const SystemPromptPage()),
          ),
          const SizedBox(width: 6),
          _pill(
            context,
            label: '预设',
            glyph: FrostedGlyphs.rule,
            onTap: () => pushPage(context, const TavernPresetsPage()),
          ),
          const SizedBox(width: 6),
          _pill(
            context,
            label: '世界书',
            glyph: FotextGlyphs.lore,
            onTap: () => pushPage(context, const TavernLorebooksPage()),
          ),
          const SizedBox(width: 6),
          _pill(
            context,
            label: '正则',
            glyph: FotextGlyphs.regex,
            onTap: () => pushPage(context, const TavernRegexPage()),
          ),
          const SizedBox(width: 6),
          _pill(
            context,
            label: '人设',
            glyph: FrostedGlyphs.person,
            onTap: () => pushPage(context, const TavernPersonasPage()),
          ),
        ],
      ),
    );
  }

  Widget _pill(
    BuildContext context, {
    required String label,
    required Glyph glyph,
    required VoidCallback onTap,
    bool highlight = false,
  }) => FrostedTapSurface(
    pill: true,
    onPressed: onTap,
    fill: highlight ? context.accent.withValues(alpha: 0.13) : context.cardFill,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(glyph, size: 14, color: context.accent),
          const SizedBox(width: 5),
          Text(
            label,
            style: AppTextStyle.caption1
                .of(context, emphasized: true)
                .copyWith(color: highlight ? context.accent : context.ink),
          ),
        ],
      ),
    ),
  );
}
