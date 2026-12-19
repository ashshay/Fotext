import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/tavern_repo.dart';
import '../chrome.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/back_to_top_overlay.dart';
import '../widgets/common.dart';
import '../widgets/capsule_segmented_control.dart';
import '../widgets/glyphs.dart';
import '../widgets/tavern_avatar.dart';
import 'system_prompt_page.dart';
import 'tavern_assets_pages.dart';
import 'tavern_character_page.dart';
import 'tavern_chat_page.dart';

enum _TavernSection {
  characters('角色库'),
  groups('群聊剧场'),
  recent('最近对话');

  const _TavernSection(this.label);
  final String label;
}

/// 酒馆主页（取代原「灵感」标签）：角色库、群聊剧场、最近对话与 ST 资产一键导入。
class TavernHomePage extends StatefulWidget {
  const TavernHomePage({super.key});

  @override
  State<TavernHomePage> createState() => _TavernHomePageState();
}

class _TavernHomePageState extends State<TavernHomePage> {
  final ScrollController _charScroll = ScrollController();
  final ScrollController _groupScroll = ScrollController();
  final ScrollController _recentScroll = ScrollController();
  _TavernSection _section = _TavernSection.characters;
  List<StCharacter> _characters = const [];
  List<StGroup> _groups = const [];
  List<StChat> _recentChats = const [];
  final TextEditingController _search = TextEditingController();
  String _selectedTag = '';
  bool _loading = true;
  int _lastTick = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _charScroll.dispose();
    _groupScroll.dispose();
    _recentScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = context.read<TavernRepo>();
    final chars = await repo.characters();
    final groups = await repo.groups();
    final chats = await repo.chats();
    if (!mounted) return;
    setState(() {
      _characters = chars;
      _groups = groups;
      _recentChats = chats;
      _loading = false;
    });
  }

  List<String> get _allTags {
    final set = <String>{};
    for (final c in _characters) {
      set.addAll(c.tags);
    }
    return set.toList()..sort();
  }

  List<StCharacter> get _filteredChars {
    final q = _search.text.trim().toLowerCase();
    return [
      for (final c in _characters)
        if ((_selectedTag.isEmpty || c.tags.contains(_selectedTag)) &&
            (q.isEmpty ||
                c.name.toLowerCase().contains(q) ||
                c.description.toLowerCase().contains(q) ||
                c.tags.any((t) => t.toLowerCase().contains(q))))
          c,
    ];
  }

  Future<void> _importCharacters() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'json', 'charx'],
      allowMultiple: true,
      withData: true,
    );
    final files = picked?.files ?? const <PlatformFile>[];
    if (files.isEmpty || !mounted) return;
    final repo = context.read<TavernRepo>();
    var okCount = 0;
    String? lastError;
    for (final file in files) {
      try {
        var bytes = file.bytes;
        if (bytes == null && file.path != null) {
          bytes = await File(file.path!).readAsBytes();
        }
        if (bytes == null) continue;
        await repo.importCharacterBytes(bytes, fileName: file.name);
        okCount++;
      } on Object catch (err) {
        lastError = cleanError(err);
      }
    }
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    if (okCount > 0) {
      showFrostedToast(context, '已导入 $okCount 张角色卡');
    } else if (lastError != null) {
      showFrostedToast(context, lastError, level: BannerLevel.error);
    }
  }

  Future<void> _addMenu() async {
    final action = await showFrostedChoices<String>(
      context,
      title: '新建或导入',
      choices: const [
        FrostedChoice(
          value: 'import_char',
          label: '导入角色卡 (PNG / JSON / CHARX)',
          subtitle: '兼容 SillyTavern V1 / V2 / V3 与内嵌世界书、正则',
          leading: GlyphIcon(FrostedGlyphs.download, size: 18),
        ),
        FrostedChoice(
          value: 'new_char',
          label: '新建角色卡',
          leading: GlyphIcon(FrostedGlyphs.add, size: 18),
        ),
        FrostedChoice(
          value: 'new_group',
          label: '新建多角色群聊剧场',
          leading: GlyphIcon(FrostedGlyphs.follow, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'import_char':
        await _importCharacters();
      case 'new_char':
        await pushPage(context, const TavernCharacterEditorPage());
        if (mounted) await _load();
      case 'new_group':
        await pushPage(context, const TavernGroupEditorPage());
        if (mounted) await _load();
    }
  }

  Future<void> _manageAssetsMenu() async {
    final action = await showFrostedChoices<String>(
      context,
      title: '酒馆资产管理',
      choices: const [
        FrostedChoice(
          value: 'sysprompt',
          label: '系统提示词 (System Prompt)',
          subtitle: '编辑主系统提示、后置指令、模板库与角色卡覆写开关',
          leading: GlyphIcon(FotextGlyphs.ai, size: 18),
        ),
        FrostedChoice(
          value: 'personas',
          label: '用户人设 (Personas)',
          subtitle: '管理多套扮演身份与默认绑定',
          leading: GlyphIcon(FrostedGlyphs.person, size: 18),
        ),
        FrostedChoice(
          value: 'presets',
          label: '对话预设与 Prompt Manager',
          subtitle: '导入社区 JSON 预设、采样参数与提示词排序',
          leading: GlyphIcon(FrostedGlyphs.rule, size: 18),
        ),
        FrostedChoice(
          value: 'lorebooks',
          label: '世界书 (World Info)',
          subtitle: '多级关键词、递归扫描、@D 深度注入',
          leading: GlyphIcon(FotextGlyphs.lore, size: 18),
        ),
        FrostedChoice(
          value: 'regex',
          label: '全局正则脚本 (Regex)',
          subtitle: '仅展示 / 仅提示词 / 深度清洗',
          leading: GlyphIcon(FotextGlyphs.regex, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'sysprompt':
        await pushPage(
          context,
          const SystemPromptPage(initialMode: SystemPromptMode.tavern),
        );
      case 'personas':
        await pushPage(context, const TavernPersonasPage());
      case 'presets':
        await pushPage(context, const TavernPresetsPage());
      case 'lorebooks':
        await pushPage(context, const TavernLorebooksPage());
      case 'regex':
        await pushPage(context, const TavernRegexPage());
    }
  }

  Future<void> _characterMenu(StCharacter char) async {
    final action = await showFrostedChoices<String>(
      context,
      title: char.name,
      choices: [
        const FrostedChoice(
          value: 'avatar',
          label: '自定义头像',
          subtitle: '更换本地图片或恢复默认首字头像',
          leading: GlyphIcon(FrostedGlyphs.image, size: 18),
        ),
        const FrostedChoice(
          value: 'edit',
          label: '编辑角色卡',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        FrostedChoice(
          value: 'favorite',
          label: char.favorite ? '取消收藏' : '收藏置顶',
          leading: const GlyphIcon(FrostedGlyphs.star, size: 18),
        ),
        const FrostedChoice(
          value: 'delete',
          label: '删除角色卡',
          destructive: true,
          leading: GlyphIcon(FrostedGlyphs.delete, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    final repo = context.read<TavernRepo>();
    switch (action) {
      case 'avatar':
        final updated = await showCharacterAvatarSheet(
          context,
          character: char,
        );
        if (updated != null && mounted) await _load();
      case 'edit':
        await pushPage(context, TavernCharacterEditorPage(character: char));
        if (mounted) await _load();
      case 'favorite':
        await repo.saveCharacter(char.copyWith(favorite: !char.favorite));
        if (mounted) await _load();
      case 'delete':
        final ok = await showFrostedConfirm(
          context,
          title: '删除角色「${char.name}」？',
          message: '该角色的全部对话存档、专属世界书与正则都会一并删除。',
          destructive: true,
          confirmText: '删除',
        );
        if (ok != true || !mounted) return;
        await repo.deleteCharacter(char.id);
        if (mounted) await _load();
    }
  }

  Future<void> _openGroupChat(StGroup group) async {
    final repo = context.read<TavernRepo>();
    final settings = context.read<FotextSettings>();
    final existing = await repo.chats(groupId: group.id);
    StChat target;
    if (existing.isNotEmpty) {
      target = existing.first;
    } else {
      final allChars = await repo.characters();
      final byId = {for (final c in allChars) c.id: c};
      final members = [
        for (final id in group.memberIds)
          if (byId.containsKey(id)) byId[id]!,
      ];
      final persona = await repo.resolvePersona(
        globalDefaultId: settings.tavernPersonaId,
      );
      target = await repo.createChatForGroup(
        group,
        members,
        personaId: persona.id,
        presetId: settings.tavernPresetId,
      );
    }
    if (!mounted) return;
    await pushPage(context, TavernChatPage(chatId: target.id));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tick = context.select<ChromeController, int>(
      (c) => c.tavernRefreshCount,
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

    return PrismScaffold(
      bar: FrostedAppBar(
        title: const Text('酒馆'),
        titleTextStyle: AppTextStyle.largeTitle.of(context),
        bindChrome: true,
        actions: [
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.wrench, size: 20),
            onPressed: _manageAssetsMenu,
            tooltip: '人设 / 预设 / 世界书 / 正则',
          ),
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.download, size: 21),
            onPressed: _importCharacters,
            tooltip: '导入角色卡',
          ),
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
            onPressed: _addMenu,
            tooltip: '新建',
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
              child: CapsuleSegmentedControl<_TavernSection>(
                value: _section,
                onChanged: (section) => setState(() => _section = section),
                segments: [
                  for (final s in _TavernSection.values)
                    CapsuleSegment(s, s.label),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const FrostedLoading()
                  : switch (_section) {
                      _TavernSection.characters => _buildCharacters(context),
                      _TavernSection.groups => _buildGroups(context),
                      _TavernSection.recent => _buildRecent(context),
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCharacters(BuildContext context) {
    if (_characters.isEmpty) {
      return FrostedEmpty(
        title: '酒馆还没有角色',
        message:
            '直接导入 SillyTavern 社区的 PNG / JSON / CHARX 角色卡，'
            '支持自动解析内嵌世界书与正则，100% 纯本地运行。',
        icon: FotextGlyphs.tavern,
        action: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
              onPressed: _importCharacters,
              child: const Text('导入角色卡'),
            ),
            const SizedBox(width: 10),
            FrostedTapSurface(
              pill: true,
              fill: context.cardFill,
              onPressed: () async {
                await pushPage(context, const TavernCharacterEditorPage());
                if (mounted) await _load();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Text(
                  '手动新建',
                  style: AppTextStyle.subheadline.of(context),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final filtered = _filteredChars;
    final tags = _allTags;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = gridColumnsFor(constraints.maxWidth);
        return ScrollBackToTopOverlay(
          controller: _charScroll,
          topOffset: 8,
          child: CustomScrollView(
            controller: _charScroll,
            slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  context.pageHorizontalPadding,
                  0,
                  context.pageHorizontalPadding,
                  8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _search,
                      decoration: const InputDecoration(
                        hintText: '搜索角色名、标签或设定…',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 30,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            _tagChip(context, '', '全部'),
                            for (final t in tags) _tagChip(context, t, t),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                2,
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.78,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final c = filtered[index];
                  return _CharacterGridTile(
                    character: c,
                    onTap: () => openDetail(
                      context,
                      TavernCharacterPage(characterId: c.id),
                      selection: c.id,
                    ),
                    onLongPress: () => _characterMenu(c),
                  );
                }, childCount: filtered.length),
              ),
            ),
          ],
          ),
        );
      },
    );
  }

  Widget _tagChip(BuildContext context, String tag, String label) {
    final selected = _selectedTag == tag;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FrostedTapSurface(
        pill: true,
        fill: selected
            ? context.accent.withValues(alpha: 0.16)
            : context.cardFill,
        onPressed: () => setState(() => _selectedTag = tag),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(
                  color: selected ? context.accent : context.inkSecondary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroups(BuildContext context) {
    if (_groups.isEmpty) {
      return FrostedEmpty(
        title: '还没有群聊剧场',
        message: '将多个角色拉进同一个房间，支持自然点名、轮流发言、权重随机与手动触发。',
        icon: FrostedGlyphs.follow,
        action: FilledButton(
          onPressed: () async {
            await pushPage(context, const TavernGroupEditorPage());
            if (mounted) await _load();
          },
          child: const Text('新建群聊'),
        ),
      );
    }
    return ScrollBackToTopOverlay(
      controller: _groupScroll,
      topOffset: 8,
      child: ListView.separated(
        controller: _groupScroll,
        padding: EdgeInsets.fromLTRB(
          context.pageHorizontalPadding,
          2,
          context.pageHorizontalPadding,
          pageBottomInset(context),
        ),
        itemCount: _groups.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final g = _groups[index];
        return FrostedCard(
          onPressed: () => _openGroupChat(g),
          onLongPress: () async {
            await pushPage(context, TavernGroupEditorPage(group: g));
            if (mounted) await _load();
          },
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              TavernAvatar(name: g.name, imagePath: g.avatarPath, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            g.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.subheadline.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                        FrostedTag(label: g.strategy.label),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${g.memberIds.length} 名成员 · 长按编辑房间设置',
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: context.inkSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
    );
  }

  Widget _buildRecent(BuildContext context) {
    if (_recentChats.isEmpty) {
      return const FrostedEmpty(
        title: '还没有对话记录',
        message: '从角色库或群聊剧场打开一场对话，这里会自动记录你最近的进度。',
        icon: FrostedGlyphs.comment,
      );
    }
    final charById = {for (final c in _characters) c.id: c};
    final groupById = {for (final g in _groups) g.id: g};
    return ScrollBackToTopOverlay(
      controller: _recentScroll,
      topOffset: 8,
      child: ListView.separated(
        controller: _recentScroll,
        padding: EdgeInsets.fromLTRB(
          context.pageHorizontalPadding,
          2,
          context.pageHorizontalPadding,
          pageBottomInset(context),
        ),
        itemCount: _recentChats.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final chat = _recentChats[index];
        final char = charById[chat.characterId];
        final group = groupById[chat.groupId];
        final name = group?.name ?? char?.name ?? chat.title;
        final avatar = group?.avatarPath ?? char?.avatarPath ?? '';
        return FrostedCard(
          onPressed: () async {
            await pushPage(context, TavernChatPage(chatId: chat.id));
            if (mounted) await _load();
          },
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              TavernAvatar(name: name, imagePath: avatar, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.subheadline.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                        if (chat.isGroup) const FrostedTag(label: '群聊'),
                        if (chat.isBranch)
                          FrostedTag(
                            label: '分支',
                            color: context.scheme.tertiary,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${chat.messageCount} 楼 · ${formatDayTime(chat.updatedAt)}',
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: context.inkTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
    );
  }
}

class _CharacterGridTile extends StatelessWidget {
  const _CharacterGridTile({
    required this.character,
    required this.onTap,
    required this.onLongPress,
  });

  final StCharacter character;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      onPressed: onTap,
      onLongPress: onLongPress,
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                LayoutBuilder(
                  builder: (_, c) => TavernAvatar(
                    name: character.name,
                    imagePath: character.avatarPath,
                    size: c.maxWidth,
                    radius: AppCorner.md,
                  ),
                ),
                if (character.favorite)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: context.pageFill.withValues(alpha: 0.78),
                        shape: BoxShape.circle,
                      ),
                      child: GlyphIcon(
                        FrostedGlyphs.star,
                        size: 13,
                        color: context.accent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            character.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.subheadline.of(context, emphasized: true),
          ),
          const SizedBox(height: 2),
          Text(
            character.personality.isNotEmpty
                ? character.personality
                : character.description.isNotEmpty
                ? character.description
                : '点开查看与对话',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: context.inkSecondary),
          ),
        ],
      ),
    );
  }
}
