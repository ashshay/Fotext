import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/draft_store.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';

/// 世界观的五个格子：都存在 `Book.worldNote` 里，用固定小标题拼起来。
///
/// 不另开数据库字段是有意的：这一页写的东西每一轮都会整段发给模型，
/// 结构只是为了让人填得顺手，喂给 AI 时仍是一段连贯的文字。
enum WorldSlot {
  era('时代背景', '什么年月、什么技术水平、有没有超自然'),
  land('地理与场景', '故事发生在哪、几个关键地点、彼此多远'),
  rules('规则与力量体系', '这套世界怎么运作；能力有代价吗'),
  powers('势力与人物关系', '谁在争什么、谁欠谁'),
  taboos('禁忌与规矩', '什么事绝对不能做、犯了会怎样');

  const WorldSlot(this.label, this.hint);

  final String label;
  final String hint;
}

/// 把 `worldNote` 拆成五格；没写过的格子为空串。
Map<WorldSlot, String> splitWorldNote(String note) {
  final result = {for (final slot in WorldSlot.values) slot: ''};
  if (note.trim().isEmpty) return result;
  var current = WorldSlot.era;
  final buffer = <WorldSlot, StringBuffer>{
    for (final slot in WorldSlot.values) slot: StringBuffer(),
  };
  for (final line in note.split('\n')) {
    final match = RegExp(r'^【(.+?)】\s*(.*)$').firstMatch(line);
    if (match != null) {
      final label = match.group(1)!;
      final slot = WorldSlot.values.where((s) => s.label == label).firstOrNull;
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
  for (final slot in WorldSlot.values) {
    result[slot] = buffer[slot]!.toString().trim();
  }
  return result;
}

/// 把五格拼回 `worldNote`。
String joinWorldNote(Map<WorldSlot, String> parts) => [
  for (final slot in WorldSlot.values)
    if ((parts[slot] ?? '').trim().isNotEmpty)
      '【${slot.label}】${parts[slot]!.trim()}',
].join('\n');

/// 世界观设定：一本书一份，每一轮 AI 生成都会带上。
class WorldSettingPage extends StatefulWidget {
  const WorldSettingPage({super.key, required this.bookId});

  final String bookId;

  @override
  State<WorldSettingPage> createState() => _WorldSettingPageState();
}

class _WorldSettingPageState extends State<WorldSettingPage> {
  late final BookRepo _repo = context.read<BookRepo>();
  late final FotextSettings _settings = context.read<FotextSettings>();
  late final TextDraftStore? _drafts = draftStoreOf(context);
  final Map<WorldSlot, TextEditingController> _fields = {
    for (final slot in WorldSlot.values) slot: TextEditingController(),
  };
  final TextEditingController _style = TextEditingController();
  final TextEditingController _pov = TextEditingController();
  final Map<WorldSlot, String> _lastFields = {};
  String _lastStyle = '';
  String _lastPov = '';
  Timer? _saveTimer;
  Book? _book;
  bool _loading = true;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _drafts?.registerFlusher(_flushAutoSave);
    unawaited(_load());
  }

  @override
  void dispose() {
    _drafts?.unregisterFlusher(_flushAutoSave);
    _saveTimer?.cancel();
    if (_dirty) unawaited(_save(silent: true));
    for (final controller in _fields.values) {
      controller.dispose();
    }
    _style.dispose();
    _pov.dispose();
    super.dispose();
  }

  void _flushAutoSave() {
    _saveTimer?.cancel();
    if (_dirty) unawaited(_save(silent: true));
  }

  void _onFieldChanged() {
    var changed = _style.text != _lastStyle || _pov.text != _lastPov;
    if (!changed) {
      for (final slot in WorldSlot.values) {
        if (_fields[slot]!.text != (_lastFields[slot] ?? '')) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;
    _lastStyle = _style.text;
    _lastPov = _pov.text;
    for (final slot in WorldSlot.values) {
      _lastFields[slot] = _fields[slot]!.text;
    }
    if (!_dirty && mounted) {
      setState(() => _dirty = true);
    } else {
      _dirty = true;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(
      Duration(milliseconds: _settings.autoSaveMs),
      () => unawaited(_save(silent: true)),
    );
  }

  Future<void> _load() async {
    final book = await _repo.book(widget.bookId);
    if (!mounted || book == null) return;
    final parts = splitWorldNote(book.worldNote);
    for (final slot in WorldSlot.values) {
      final text = parts[slot] ?? '';
      _fields[slot]!.text = text;
      _lastFields[slot] = text;
      _fields[slot]!.addListener(_onFieldChanged);
    }
    _style.text = book.styleNote;
    _pov.text = book.povNote;
    _lastStyle = book.styleNote;
    _lastPov = book.povNote;
    _style.addListener(_onFieldChanged);
    _pov.addListener(_onFieldChanged);
    setState(() {
      _book = book;
      _loading = false;
    });
  }

  Future<void> _save({bool silent = false}) async {
    final book = _book;
    if (book == null) return;
    _saveTimer?.cancel();
    final updated = book.copyWith(
      worldNote: joinWorldNote({
        for (final e in _fields.entries) e.key: e.value.text,
      }),
      styleNote: _style.text.trim(),
      povNote: _pov.text.trim(),
    );
    _book = updated;
    _dirty = false;
    await _repo.saveBook(updated);
    if (!mounted) return;
    setState(() {});
    if (!silent) {
      showFrostedToast(context, '世界观已存好，下一次生成就会用上');
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _book == null) return;
        final navigator = Navigator.of(context);
        await _save();
        if (mounted) navigator.pop();
      },
      child: FrostedPage(
        title: '世界观设定',
        actions: [
          TextButton(
            onPressed: _loading ? null : _save,
            child: Text(_dirty ? '保存' : '已保存'),
          ),
        ],
        body: _loading
            ? const FrostedLoading()
            : ListView(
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
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Row(
                        children: [
                          GlyphIcon(
                            FotextGlyphs.lore,
                            size: 18,
                            color: context.accent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '这几格每一轮都会整段发给 AI：填得越具体，'
                              '它越不容易写出「与设定不符」的东西。',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(
                                    color: context.inkSecondary,
                                    height: 1.45,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (final slot in WorldSlot.values) ...[
                    FrostedSectionTitle(slot.label),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.pageHorizontalPadding,
                      ),
                      child: FrostedCard(
                        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                        child: TextField(
                          controller: _fields[slot],
                          minLines: 2,
                          maxLines: 6,
                          decoration: InputDecoration.collapsed(
                            hintText: slot.hint,
                          ),
                          style: ParagraphStyleScope.of(
                            context,
                          ).bodyStyle(context),
                        ),
                      ),
                    ),
                  ],
                  const FrostedSectionTitle('文风与视角'),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.pageHorizontalPadding,
                    ),
                    child: FrostedCard(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                      child: Column(
                        children: [
                          TextField(
                            controller: _style,
                            minLines: 1,
                            maxLines: 4,
                            decoration: const InputDecoration(
                              hintText: '文风基调，例如：冷峻克制、短句、少形容词',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _pov,
                            minLines: 1,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              hintText: '叙事视角，例如：第三人称限知，只跟女主',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
