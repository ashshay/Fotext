import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/tavern_repo.dart';
import '../chrome.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import 'tavern_chat_page.dart';

/// 人物卡里那几个格子在 `LoreCard.detail` 里的存法。
///
/// 和世界观一样，拆格只是为了填得顺手；喂给模型时仍是一段连贯文字，
/// 而 [LoreCard.summary] 保持「一句话人设」，关键词命中时优先发它。
enum CharacterSlot {
  role('身份', '她是做什么的、在故事里站哪边'),
  look('外貌', '第一次出场要让读者记住的那个细节'),
  trait('性格与口癖', '说话方式、习惯动作、最怕什么'),
  want('目标与软肋', '她要什么、为此愿意付什么'),
  ties('关系', '和谁有旧账、和谁不能见面');

  const CharacterSlot(this.label, this.hint);

  final String label;
  final String hint;
}

Map<CharacterSlot, String> splitCharacterDetail(String detail) {
  final result = {for (final slot in CharacterSlot.values) slot: ''};
  if (detail.trim().isEmpty) return result;
  var current = CharacterSlot.role;
  final buffer = <CharacterSlot, StringBuffer>{
    for (final slot in CharacterSlot.values) slot: StringBuffer(),
  };
  for (final line in detail.split('\n')) {
    final match = RegExp(r'^【(.+?)】\s*(.*)$').firstMatch(line);
    if (match != null) {
      final slot = CharacterSlot.values
          .where((s) => s.label == match.group(1))
          .firstOrNull;
      if (slot != null) {
        current = slot;
        if (match.group(2)!.trim().isNotEmpty) {
          buffer[slot]!.writeln(match.group(2)!.trim());
        }
        continue;
      }
    }
    buffer[current]!.writeln(line);
  }
  for (final slot in CharacterSlot.values) {
    result[slot] = buffer[slot]!.toString().trim();
  }
  return result;
}

String joinCharacterDetail(Map<CharacterSlot, String> parts) => [
  for (final slot in CharacterSlot.values)
    if ((parts[slot] ?? '').trim().isNotEmpty)
      '【${slot.label}】${parts[slot]!.trim()}',
].join('\n');

/// 人物设定：这本书里所有人物卡，正文提到名字时自动挂进上下文。
class CharactersPage extends StatefulWidget {
  const CharactersPage({super.key, required this.bookId});

  final String bookId;

  @override
  State<CharactersPage> createState() => _CharactersPageState();
}

class _CharactersPageState extends State<CharactersPage> {
  List<LoreCard> _cards = const [];
  List<Chapter> _chapters = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.read<BookRepo>();
    final cards = await repo.loreCards(widget.bookId);
    final workspace = await repo.workspace(widget.bookId);
    if (!mounted) return;
    setState(() {
      _cards = cards
          .where((c) => c.kind == LoreKind.character)
          .toList(growable: false);
      _chapters = workspace?.chapters ?? const [];
      _loading = false;
    });
  }

  /// 整本书里出现过这个名字的章节数——用来提示「这张卡是不是还没登场」。
  int _appearances(LoreCard card) {
    final names = [
      card.name,
      ...card.keywordList,
    ].where((n) => n.trim().length >= 2).toList(growable: false);
    if (names.isEmpty) return 0;
    var count = 0;
    for (final chapter in _chapters) {
      if (names.any(chapter.content.contains)) count++;
    }
    return count;
  }

  Future<void> _edit([LoreCard? card]) async {
    final repo = context.read<BookRepo>();
    final book = await repo.book(widget.bookId);
    if (!mounted) return;
    await showFloatingDialog<void>(
      context: context,
      child: _CharacterEditor(
        bookId: widget.bookId,
        book: book,
        card: card,
        repo: repo,
      ),
    );
    if (mounted) await _load();
  }

  /// 一键去酒馆试戏：把小说人物卡转成酒馆角色卡并直接开聊。
  Future<void> _tryInTavern(LoreCard card) async {
    final bookRepo = context.read<BookRepo>();
    final tavernRepo = context.read<TavernRepo>();
    final settings = context.read<FotextSettings>();
    final book = await bookRepo.book(widget.bookId);
    final char = await tavernRepo.createCharacterFromLoreCard(card, book: book);
    final persona = await tavernRepo.resolvePersona(
      globalDefaultId: settings.tavernPersonaId,
    );
    final chat = await tavernRepo.createChatForCharacter(
      char,
      personaId: persona.id,
      presetId: settings.tavernPresetId,
      title: '${card.name} · 试戏',
    );
    if (!mounted) return;
    context.read<ChromeController>().requestTavernRefresh();
    await pushPage(context, TavernChatPage(chatId: chat.id));
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: '人物设定',
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
          onPressed: () => _edit(),
          tooltip: '新增人物',
        ),
      ],
      body: _loading
          ? const FrostedLoading()
          : _cards.isEmpty
          ? FrostedEmpty(
              title: '还没有人物卡',
              message:
                  '建一张卡：名字、一句话人设、关键词。'
                  '之后正文里提到这个名字，这张卡会自动挂进 AI 的上下文。',
              icon: FotextGlyphs.lore,
              action: FilledButton(
                onPressed: () => _edit(),
                child: const Text('新建人物'),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.only(
                top: pageTopInset(context),
                bottom: pageBottomInset(context),
              ),
              itemCount: _cards.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final card = _cards[index];
                final appearances = _appearances(card);
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.pageHorizontalPadding,
                  ),
                  child: FrostedCard(
                    onPressed: () => _edit(card),
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                card.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.subheadline.of(
                                  context,
                                  emphasized: true,
                                ),
                              ),
                            ),
                            if (card.alwaysOn)
                              const FrostedTag(
                                label: '常驻',
                                icon: FrostedGlyphs.pin,
                              )
                            else
                              FrostedTag(
                                label: appearances == 0
                                    ? '还没登场'
                                    : '登场 $appearances 章',
                                color: appearances == 0
                                    ? context.inkTertiary
                                    : context.accent,
                              ),
                            const SizedBox(width: 6),
                            FrostedTapSurface(
                              pill: true,
                              fill: context.accent.withValues(alpha: 0.14),
                              onPressed: () => _tryInTavern(card),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Text(
                                  '试戏',
                                  style: AppTextStyle.caption2
                                      .of(context)
                                      .copyWith(
                                        color: context.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (card.summary.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            card.summary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: context.inkSecondary),
                          ),
                        ],
                        if (card.keywordList.isNotEmpty) ...[
                          const SizedBox(height: 7),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final keyword in card.keywordList.take(5))
                                FrostedTag(
                                  label: keyword,
                                  color: context.inkTertiary,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// 人物卡的编辑表单。
class _CharacterEditor extends StatefulWidget {
  const _CharacterEditor({
    required this.bookId,
    required this.book,
    required this.card,
    required this.repo,
  });

  final String bookId;
  final Book? book;
  final LoreCard? card;
  final BookRepo repo;

  @override
  State<_CharacterEditor> createState() => _CharacterEditorState();
}

class _CharacterEditorState extends State<_CharacterEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.card?.name ?? '',
  );
  late final TextEditingController _summary = TextEditingController(
    text: widget.card?.summary ?? '',
  );
  late final TextEditingController _keywords = TextEditingController(
    text: widget.card?.keywords ?? '',
  );
  late final Map<CharacterSlot, TextEditingController> _fields = {
    for (final e in splitCharacterDetail(widget.card?.detail ?? '').entries)
      e.key: TextEditingController(text: e.value),
  };
  late bool _alwaysOn = widget.card?.alwaysOn ?? false;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'char:${widget.bookId}:${widget.card?.id ?? 'new'}',
      fields: {
        'name': _name,
        'summary': _summary,
        'keywords': _keywords,
        for (final slot in CharacterSlot.values) slot.name: _fields[slot]!,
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
    _summary.dispose();
    _keywords.dispose();
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showFrostedToast(context, '先给这个人物起个名字');
      return;
    }
    final card = LoreCard(
      id: widget.card?.id ?? newId('lore'),
      bookId: widget.bookId,
      kind: LoreKind.character,
      name: name,
      summary: _summary.text.trim(),
      keywords: _keywords.text.trim().isEmpty ? name : _keywords.text.trim(),
      detail: joinCharacterDetail({
        for (final e in _fields.entries) e.key: e.value.text,
      }),
      alwaysOn: _alwaysOn,
      enabled: widget.card?.enabled ?? true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await widget.repo.saveLoreCard(card);
    _draft.clearAndDetach();
    if (!mounted) return;
    Navigator.of(context).pop();
    showFrostedToast(context, '已存好「$name」');
  }

  Future<void> _delete() async {
    final card = widget.card;
    if (card == null) return;
    final ok = await showFrostedConfirm(
      context,
      title: '删除「${card.name}」？',
      destructive: true,
      confirmText: '删除',
    );
    if (ok != true || !mounted) return;
    await widget.repo.deleteLoreCard(card.id);
    _draft.clearAndDetach();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.card == null ? '新增人物' : widget.card!.name,
      hasFields: true,
      actions: [
        if (widget.card != null)
          TextButton(onPressed: _delete, child: const Text('删除')),
        TextButton(onPressed: _save, child: const Text('保存')),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
              controller: _name,
              decoration: const InputDecoration(hintText: '名字'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _summary,
              decoration: const InputDecoration(hintText: '一句话人设（命中时优先发这一句）'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _keywords,
              decoration: const InputDecoration(hintText: '触发关键词，逗号分隔（留空就用名字）'),
            ),
            const SizedBox(height: 4),
            for (final slot in CharacterSlot.values) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _fields[slot],
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: '${slot.label}：${slot.hint}',
                ),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '常驻卡（每轮都带，不靠关键词命中）',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                Switch(
                  value: _alwaysOn,
                  onChanged: (v) => setState(() => _alwaysOn = v),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
