import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/st/st_codecs.dart';
import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/tavern_repo.dart';
import '../chrome.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_picker_helper.dart';
import '../widgets/tavern_avatar.dart';
import 'tavern_assets_pages.dart';
import 'tavern_chat_page.dart';

/// 角色详情页：展示角色信息、历史存档与分支、一键开聊、PNG/JSON 导出、
/// `.jsonl` 导入，以及「收录为小说人物卡」双向桥接。
///
/// 双栏平板下自动落入 `TwoPaneScaffold` 右栏；点「进入聊天」推全屏聊天室。
class TavernCharacterPage extends StatefulWidget {
  const TavernCharacterPage({super.key, required this.characterId});

  final String characterId;

  @override
  State<TavernCharacterPage> createState() => _TavernCharacterPageState();
}

class _TavernCharacterPageState extends State<TavernCharacterPage> {
  StCharacter? _char;
  List<StChat> _chats = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant TavernCharacterPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) _load();
  }

  Future<void> _load() async {
    final repo = context.read<TavernRepo>();
    final char = await repo.character(widget.characterId);
    final chats = char == null
        ? const <StChat>[]
        : await repo.chats(characterId: char.id);
    if (!mounted) return;
    setState(() {
      _char = char;
      _chats = chats;
      _loading = false;
    });
  }

  Future<void> _startNewChat() async {
    final char = _char;
    if (char == null) return;
    final repo = context.read<TavernRepo>();
    final settings = context.read<FotextSettings>();
    final persona = await repo.resolvePersona(
      characterId: char.id,
      globalDefaultId: settings.tavernPersonaId,
    );
    final chat = await repo.createChatForCharacter(
      char,
      personaId: persona.id,
      presetId: settings.tavernPresetId,
    );
    if (!mounted) return;
    await pushPage(context, TavernChatPage(chatId: chat.id));
    if (mounted) await _load();
  }

  Future<void> _openChat(StChat chat) async {
    await pushPage(context, TavernChatPage(chatId: chat.id));
    if (mounted) await _load();
  }

  Future<void> _importJsonl() async {
    final char = _char;
    if (char == null) return;
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jsonl', 'txt'],
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null || !mounted) return;
    var bytes = file.bytes;
    if (bytes == null && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null || !mounted) return;
    try {
      final raw = utf8.decode(bytes, allowMalformed: true);
      final title = file.name.replaceAll(RegExp(r'\.jsonl$', caseSensitive: false), '');
      final chat = await context.read<TavernRepo>().importChatJsonl(
        character: char,
        rawJsonl: raw,
        title: title,
      );
      if (!mounted) return;
      await _load();
      if (mounted) {
        showFrostedToast(context, '已导入对话「${chat.title}」（${chat.messageCount} 楼）');
      }
    } on Object catch (err) {
      if (mounted) {
        showFrostedToast(context, cleanError(err), level: BannerLevel.error);
      }
    }
  }

  Future<void> _exportCard({required bool png}) async {
    final char = _char;
    if (char == null) return;
    final repo = context.read<TavernRepo>();
    final Uint8List bytes;
    final String name;
    if (png) {
      bytes = await repo.exportCharacterPng(char);
      name = '${char.name}.png';
    } else {
      bytes = Uint8List.fromList(utf8.encode(await repo.exportCharacterJson(char)));
      name = '${char.name}.json';
    }
    final path = await FilePicker.platform.saveFile(
      dialogTitle: png ? '导出 PNG 角色卡（V2/V3 双块）' : '导出 V3 JSON 角色卡',
      fileName: name,
      bytes: bytes,
    );
    if (!mounted) return;
    showFrostedToast(context, path == null ? '已取消' : '已导出：$path');
  }

  /// 双向桥接：把酒馆角色卡收录进某本小说的人物设定集。
  Future<void> _sendToNovel() async {
    final char = _char;
    if (char == null) return;
    final bookRepo = context.read<BookRepo>();
    final books = await bookRepo.books();
    if (!mounted) return;
    if (books.isEmpty) {
      showFrostedToast(context, '书架还是空的，请先建一本书');
      return;
    }
    final bookId = await showFrostedChoices<String>(
      context,
      title: '收录「${char.name}」为哪部小说的人物卡？',
      choices: [
        for (final b in books) FrostedChoice(value: b.id, label: b.title),
      ],
    );
    if (bookId == null || !mounted) return;
    final card = context.read<TavernRepo>().buildLoreCardFromCharacter(
      char,
      bookId,
    );
    await bookRepo.saveLoreCard(card);
    if (mounted) showFrostedToast(context, '已收录「${char.name}」到该书人物设定');
  }

  Future<void> _openLinkedLorebook() async {
    final char = _char;
    if (char == null) return;
    final repo = context.read<TavernRepo>();
    StLorebook? book;
    if (char.linkedLorebookId.isNotEmpty) {
      book = await repo.lorebook(char.linkedLorebookId);
    }
    if (book == null) {
      book = StLorebook(
        id: newId('wi'),
        name: '${char.name} 的专属世界书',
        scope: StLorebookScope.character,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await repo.saveLorebook(book);
      final updated = char.copyWith(linkedLorebookId: book.id);
      await repo.saveCharacter(updated);
      _char = updated;
    }
    if (!mounted) return;
    await pushPage(context, TavernLorebookEditorPage(lorebook: book));
    if (mounted) await _load();
  }

  Future<void> _chatMenu(StChat chat) async {
    final action = await showFrostedChoices<String>(
      context,
      title: chat.title,
      choices: const [
        FrostedChoice(value: 'rename', label: '重命名存档'),
        FrostedChoice(value: 'export', label: '导出 .jsonl'),
        FrostedChoice(value: 'delete', label: '删除存档', destructive: true),
      ],
    );
    if (action == null || !mounted) return;
    final repo = context.read<TavernRepo>();
    switch (action) {
      case 'rename':
        final name = await showFrostedInputDialog(
          context,
          title: '重命名对话存档',
          initial: chat.title,
          draftKey: 'st_chat_rename:${chat.id}',
        );
        if (name != null && name.isNotEmpty) {
          await repo.saveChat(chat.copyWith(title: name));
        }
      case 'export':
        final msgs = await repo.messages(chat.id);
        final persona = await repo.resolvePersona(personaId: chat.personaId);
        final raw = StCodecs.encodeChatJsonl(
          chat: chat,
          messages: msgs,
          userName: persona.name,
          characterName: _char?.name ?? '',
        );
        final path = await FilePicker.platform.saveFile(
          dialogTitle: '导出 .jsonl',
          fileName: '${chat.title}.jsonl',
          bytes: Uint8List.fromList(utf8.encode(raw)),
        );
        if (mounted) {
          showFrostedToast(context, path == null ? '已取消' : '已导出：$path');
        }
      case 'delete':
        final ok = await showFrostedConfirm(
          context,
          title: '删除对话「${chat.title}」？',
          destructive: true,
          confirmText: '删除',
        );
        if (ok == true) await repo.deleteChat(chat.id);
    }
    if (mounted) await _load();
  }

  Future<void> _customizeAvatar() async {
    final char = _char;
    if (char == null) return;
    final updated = await showCharacterAvatarSheet(context, character: char);
    if (updated != null && mounted) await _load();
  }

  Future<void> _moreMenu() async {
    final char = _char;
    if (char == null) return;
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
          label: '编辑角色卡 (V2/V3 完整字段)',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        const FrostedChoice(
          value: 'lorebook',
          label: '角色专属世界书',
          leading: GlyphIcon(FotextGlyphs.lore, size: 18),
        ),
        const FrostedChoice(
          value: 'regex',
          label: '角色专属正则脚本',
          leading: GlyphIcon(FotextGlyphs.regex, size: 18),
        ),
        const FrostedChoice(
          value: 'import_jsonl',
          label: '导入 .jsonl 对话记录',
          leading: GlyphIcon(FrostedGlyphs.download, size: 18),
        ),
        const FrostedChoice(
          value: 'export_png',
          label: '导出 PNG 角色卡 (ccv3 + chara)',
          leading: GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
        const FrostedChoice(
          value: 'export_json',
          label: '导出 JSON 角色卡',
          leading: GlyphIcon(FrostedGlyphs.copy, size: 18),
        ),
        const FrostedChoice(
          value: 'to_novel',
          label: '收录为小说人物设定卡',
          leading: GlyphIcon(FotextGlyphs.quill, size: 18),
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
    switch (action) {
      case 'avatar':
        await _customizeAvatar();
      case 'edit':
        await pushPage(context, TavernCharacterEditorPage(character: char));
        if (mounted) await _load();
      case 'lorebook':
        await _openLinkedLorebook();
      case 'regex':
        await pushPage(context, TavernRegexPage(characterId: char.id));
      case 'import_jsonl':
        await _importJsonl();
      case 'export_png':
        await _exportCard(png: true);
      case 'export_json':
        await _exportCard(png: false);
      case 'to_novel':
        await _sendToNovel();
      case 'delete':
        final ok = await showFrostedConfirm(
          context,
          title: '删除角色「${char.name}」？',
          message: '该角色的全部对话存档、专属世界书与正则都会一并删除。',
          destructive: true,
          confirmText: '删除',
        );
        if (ok != true || !mounted) return;
        await context.read<TavernRepo>().deleteCharacter(char.id);
        if (!mounted) return;
        context.read<ChromeController>().requestTavernRefresh();
        final pane = DetailPaneScope.maybeOf(context);
        if (pane != null && context.canShowTwoPane) {
          pane.clear();
        } else {
          Navigator.of(context).pop();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final char = _char;
    return FrostedPage(
      title: char?.name ?? '角色卡',
      actions: [
        if (char != null) ...[
          IconButton(
            icon: GlyphIcon(
              FrostedGlyphs.star,
              size: 20,
              color: char.favorite ? context.accent : context.inkSecondary,
            ),
            onPressed: () async {
              final repo = context.read<TavernRepo>();
              final chrome = context.read<ChromeController>();
              await repo.saveCharacter(char.copyWith(favorite: !char.favorite));
              if (!mounted) return;
              chrome.requestTavernRefresh();
              await _load();
            },
            tooltip: char.favorite ? '取消收藏' : '收藏置顶',
          ),
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.more, size: 20),
            onPressed: _moreMenu,
            tooltip: '更多操作',
          ),
        ],
      ],
      body: _loading
          ? const FrostedLoading()
          : char == null
          ? const FrostedEmpty(
              title: '这张角色卡不见了',
              message: '它可能已被删除。',
              icon: FotextGlyphs.tavern,
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              children: [
                FrostedCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Tooltip(
                            message: '自定义头像',
                            child: GestureDetector(
                              key: const ValueKey('tavern-char-avatar-trigger'),
                              onTap: _customizeAvatar,
                              child: TavernAvatar(
                                name: char.name,
                                imagePath: char.avatarPath,
                                size: 68,
                                radius: AppCorner.lg,
                                showEditBadge: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  char.name,
                                  style: AppTextStyle.title3.of(
                                    context,
                                    emphasized: true,
                                  ),
                                ),
                                if (char.creator.isNotEmpty ||
                                    char.characterVersion.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    joinMeta([
                                      if (char.creator.isNotEmpty)
                                        '作者 ${char.creator}',
                                      if (char.characterVersion.isNotEmpty)
                                        'v${char.characterVersion}',
                                    ]),
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(color: context.inkTertiary),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 5,
                                  runSpacing: 4,
                                  children: [
                                    FrostedTag(
                                      label: '${char.allGreetings.length} 个开场白',
                                    ),
                                    if (char.linkedLorebookId.isNotEmpty)
                                      const FrostedTag(label: '含世界书'),
                                    for (final t in char.tags.take(4))
                                      FrostedTag(
                                        label: t,
                                        color: context.inkSecondary,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (char.creatorNotes.trim().isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          char.creatorNotes.trim(),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.inkSecondary,
                                height: 1.5,
                              ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: _chats.isNotEmpty
                                  ? () => _openChat(_chats.first)
                                  : _startNewChat,
                              child: Text(_chats.isNotEmpty ? '继续上次对话' : '开始对话'),
                            ),
                          ),
                          if (_chats.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            FrostedTapSurface(
                              pill: true,
                              fill: context.accent.withValues(alpha: 0.14),
                              onPressed: _startNewChat,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                child: Text(
                                  '新对话',
                                  style: AppTextStyle.subheadline
                                      .of(context)
                                      .copyWith(
                                        color: context.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FrostedCard(
                        onPressed: () async {
                          await pushPage(
                            context,
                            TavernCharacterEditorPage(character: char),
                          );
                          if (mounted) await _load();
                        },
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            GlyphIcon(
                              FrostedGlyphs.edit,
                              size: 16,
                              color: context.accent,
                            ),
                            const SizedBox(width: 6),
                            Text('编辑角色卡', style: AppTextStyle.footnote.of(context)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FrostedCard(
                        onPressed: _openLinkedLorebook,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            GlyphIcon(
                              FotextGlyphs.lore,
                              size: 16,
                              color: context.accent,
                            ),
                            const SizedBox(width: 6),
                            Text('专属世界书', style: AppTextStyle.footnote.of(context)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                FrostedSectionTitle('对话存档与分支 (${_chats.length})'),
                if (_chats.isEmpty)
                  FrostedCard(
                    child: Text(
                      '还没有存档，点上方「开始对话」立即开局，或点右上角菜单导入 .jsonl 旧存档。',
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: context.inkTertiary),
                    ),
                  )
                else
                  for (final chat in _chats)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FrostedCard(
                        onPressed: () => _openChat(chat),
                        onLongPress: () => _chatMenu(chat),
                        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
                        child: Row(
                          children: [
                            GlyphIcon(
                              chat.isBranch
                                  ? FotextGlyphs.branch
                                  : FrostedGlyphs.comment,
                              size: 18,
                              color: chat.isBranch
                                  ? context.scheme.tertiary
                                  : context.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    chat.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${chat.messageCount} 楼 · ${formatDayTime(chat.updatedAt)}'
                                    '${chat.isBranch ? ' · 分支' : ''}',
                                    style: AppTextStyle.caption2
                                        .of(context)
                                        .copyWith(color: context.inkTertiary),
                                  ),
                                ],
                              ),
                            ),
                            GlyphIcon(
                              Glyphs.chevronForward,
                              size: 16,
                              color: context.inkTertiary,
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
    );
  }
}

/// 完整 V2/V3 角色卡编辑器。
class TavernCharacterEditorPage extends StatefulWidget {
  const TavernCharacterEditorPage({super.key, this.character});

  final StCharacter? character;

  @override
  State<TavernCharacterEditorPage> createState() =>
      _TavernCharacterEditorPageState();
}

class _TavernCharacterEditorPageState extends State<TavernCharacterEditorPage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.character?.name ?? '',
  );
  late final TextEditingController _nickname = TextEditingController(
    text: widget.character?.nickname ?? '',
  );
  late final TextEditingController _desc = TextEditingController(
    text: widget.character?.description ?? '',
  );
  late final TextEditingController _personality = TextEditingController(
    text: widget.character?.personality ?? '',
  );
  late final TextEditingController _scenario = TextEditingController(
    text: widget.character?.scenario ?? '',
  );
  late final TextEditingController _firstMes = TextEditingController(
    text: widget.character?.firstMes ?? '',
  );
  late final TextEditingController _examples = TextEditingController(
    text: widget.character?.mesExample ?? '',
  );
  late final TextEditingController _sysPrompt = TextEditingController(
    text: widget.character?.systemPrompt ?? '',
  );
  late final TextEditingController _phi = TextEditingController(
    text: widget.character?.postHistoryInstructions ?? '',
  );
  late final TextEditingController _tags = TextEditingController(
    text: widget.character?.tags.join(', ') ?? '',
  );
  late final TextEditingController _creator = TextEditingController(
    text: widget.character?.creator ?? '',
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.character?.creatorNotes ?? '',
  );
  late final List<String> _altGreetings = List<String>.of(
    widget.character?.alternateGreetings ?? const [],
  );
  late final String _avatarPath = widget.character?.avatarPath ?? '';
  Uint8List? _pendingAvatarBytes;
  String _pendingAvatarExt = 'png';
  bool _clearAvatar = false;
  late double _talkativeness = widget.character?.talkativeness ?? 0.5;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_char:${widget.character?.id ?? 'new'}',
      fields: {
        'name': _name,
        'nickname': _nickname,
        'desc': _desc,
        'personality': _personality,
        'scenario': _scenario,
        'firstMes': _firstMes,
        'examples': _examples,
        'sysPrompt': _sysPrompt,
        'phi': _phi,
        'tags': _tags,
        'creator': _creator,
        'notes': _notes,
      },
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _draft.dispose();
    _name.dispose();
    _nickname.dispose();
    _desc.dispose();
    _personality.dispose();
    _scenario.dispose();
    _firstMes.dispose();
    _examples.dispose();
    _sysPrompt.dispose();
    _phi.dispose();
    _tags.dispose();
    _creator.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool get _hasActiveAvatar {
    if (_pendingAvatarBytes != null && _pendingAvatarBytes!.isNotEmpty) {
      return true;
    }
    if (_clearAvatar) return false;
    final trimmed = _avatarPath.trim();
    return trimmed.isNotEmpty && File(trimmed).existsSync();
  }

  Future<void> _pickAvatar() async {
    final picked = await pickImageBytes(context);
    if (picked == null || !mounted) return;
    setState(() {
      _pendingAvatarBytes = picked.bytes;
      _pendingAvatarExt = picked.ext;
      _clearAvatar = false;
    });
  }

  void _resetAvatar() {
    setState(() {
      _pendingAvatarBytes = null;
      _clearAvatar = true;
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showFrostedToast(context, '请先填角色名字');
      return;
    }
    final repo = context.read<TavernRepo>();
    final charId = widget.character?.id ?? newId('char');
    final oldAvatarPath = widget.character?.avatarPath ?? '';
    var finalAvatarPath = _avatarPath;
    if (_pendingAvatarBytes != null && _pendingAvatarBytes!.isNotEmpty) {
      final saved = await repo.saveAvatarBytes(
        charId,
        _pendingAvatarBytes!,
        ext: _pendingAvatarExt,
        oldAvatarPath: oldAvatarPath,
      );
      if (saved.isNotEmpty) finalAvatarPath = saved;
    } else if (_clearAvatar) {
      await repo.deleteManagedAsset(oldAvatarPath);
      finalAvatarPath = '';
    }
    if (oldAvatarPath.isNotEmpty && oldAvatarPath != finalAvatarPath) {
      evictFileImageCache(oldAvatarPath);
    }
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final tags = _tags.text
        .split(RegExp(r'[,，]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final char = StCharacter(
      id: charId,
      name: name,
      nickname: _nickname.text.trim(),
      avatarPath: finalAvatarPath,
      description: _desc.text.trim(),
      personality: _personality.text.trim(),
      scenario: _scenario.text.trim(),
      firstMes: _firstMes.text.trim(),
      mesExample: _examples.text.trim(),
      systemPrompt: _sysPrompt.text.trim(),
      postHistoryInstructions: _phi.text.trim(),
      alternateGreetings: _altGreetings,
      groupOnlyGreetings: widget.character?.groupOnlyGreetings ?? const [],
      tags: tags,
      creator: _creator.text.trim(),
      creatorNotes: _notes.text.trim(),
      characterVersion: widget.character?.characterVersion ?? '',
      linkedLorebookId: widget.character?.linkedLorebookId ?? '',
      extensions: widget.character?.extensions ?? const {},
      expressions: widget.character?.expressions ?? const {},
      favorite: widget.character?.favorite ?? false,
      talkativeness: _talkativeness,
      createdAt: widget.character?.createdAt ?? now,
      updatedAt: now,
    );
    await repo.saveCharacter(char);
    _draft.clearAndDetach();
    if (!mounted) return;
    try {
      Provider.of<ChromeController>(
        context,
        listen: false,
      ).requestTavernRefresh();
    } on ProviderNotFoundException {
      // 独立单测未挂载 ChromeController 时静默忽略。
    }
    Navigator.of(context).pop(char);
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: widget.character == null ? '新建角色卡' : '编辑角色卡',
      actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          context.pageHorizontalPadding,
          pageTopInset(context),
          context.pageHorizontalPadding,
          pageBottomInset(context),
        ),
        children: [
          if (_draft.restored) ...[
            DraftRestoredBanner(
              onRestore: () {
                _draft.restoreBaseline();
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 10),
          ],
          FrostedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Tooltip(
                      message: '自定义头像',
                      child: GestureDetector(
                        key: const ValueKey('tavern-editor-avatar-trigger'),
                        onTap: _pickAvatar,
                        child: TavernAvatar(
                          name: _name.text.isEmpty ? '角' : _name.text,
                          imagePath: _avatarPath,
                          previewBytes: _pendingAvatarBytes,
                          hideImage: _clearAvatar && _pendingAvatarBytes == null,
                          size: 64,
                          radius: AppCorner.lg,
                          showEditBadge: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        children: [
                          TextField(
                            controller: _name,
                            decoration: const InputDecoration(hintText: '角色名'),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _nickname,
                            decoration: const InputDecoration(
                              hintText: 'V3 昵称（可选，优先替换 {{char}}）',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FrostedTapSurface(
                      pill: true,
                      fill: context.accent.withValues(alpha: 0.14),
                      onPressed: _pickAvatar,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GlyphIcon(
                              FrostedGlyphs.image,
                              size: 13,
                              color: context.accent,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _hasActiveAvatar ? '更换头像' : '自定义头像',
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(
                                    color: context.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_hasActiveAvatar)
                      FrostedTapSurface(
                        pill: true,
                        fill: context.scheme.surfaceContainerHighest.withValues(
                          alpha: 0.6,
                        ),
                        onPressed: _resetAvatar,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Text(
                            '恢复默认头像',
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: context.inkSecondary),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const FrostedSectionTitle('核心设定'),
          FrostedCard(
            child: Column(
              children: [
                TextField(
                  controller: _desc,
                  minLines: 4,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    hintText: '角色描述 (Description)：外貌、身世、设定、口癖…',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _personality,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(hintText: '性格摘要 (Personality)'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _scenario,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(hintText: '故事场景 (Scenario)'),
                ),
              ],
            ),
          ),
          const FrostedSectionTitle('开场白与示例对话'),
          FrostedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _firstMes,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: '主开场白 (First Message)，支持 {{user}} / {{char}}',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '备选开场白 (${_altGreetings.length})',
                        style: AppTextStyle.caption1.of(context, emphasized: true),
                      ),
                    ),
                    FrostedTapSurface(
                      pill: true,
                      fill: context.accent.withValues(alpha: 0.14),
                      onPressed: () async {
                        final text = await showFrostedInputDialog(
                          context,
                          title: '新增备选开场白',
                          hint: '开局时可在第 0 楼左右滑动切换',
                          multiline: true,
                          draftKey:
                              'st_char_alt:${widget.character?.id ?? 'new'}:new',
                        );
                        if (text != null && text.isNotEmpty) {
                          setState(() => _altGreetings.add(text));
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Text(
                          '新增',
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.accent),
                        ),
                      ),
                    ),
                  ],
                ),
                for (var i = 0; i < _altGreetings.length; i++) ...[
                  const SizedBox(height: 6),
                  FrostedCard(
                    onPressed: () async {
                      final edited = await showFrostedInputDialog(
                        context,
                        title: '备选开场白 #${i + 1}',
                        initial: _altGreetings[i],
                        multiline: true,
                        draftKey:
                            'st_char_alt:${widget.character?.id ?? 'new'}:$i',
                      );
                      if (edited == null) return;
                      setState(() {
                        if (edited.isEmpty) {
                          _altGreetings.removeAt(i);
                        } else {
                          _altGreetings[i] = edited;
                        }
                      });
                    },
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      _altGreetings[i],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1.of(context),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _examples,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: '示例对话 (mes_example，用 <START> 分隔)',
                  ),
                ),
              ],
            ),
          ),
          const FrostedSectionTitle('高级提示词覆写与元信息'),
          FrostedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _sysPrompt,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    hintText: '角色专属 System Prompt（可选，可用 {{original}} 保留主提示）',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _phi,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    hintText: '历史后置指令 (Post-History Instructions)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tags,
                  decoration: const InputDecoration(hintText: '标签，逗号分隔'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _creator,
                  decoration: const InputDecoration(hintText: '作者名'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _notes,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(hintText: '作者说明 (Creator Notes)'),
                ),
                const SizedBox(height: 8),
                Text(
                  '群聊发言活跃度：${(_talkativeness * 100).round()}%',
                  style: AppTextStyle.caption1.of(context),
                ),
                Slider(
                  value: _talkativeness,
                  min: 0.0,
                  max: 1.0,
                  onChanged: (v) => setState(() => _talkativeness = v),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
