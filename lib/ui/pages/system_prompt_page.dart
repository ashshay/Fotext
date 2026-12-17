import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/context_packer.dart'
    show defaultWritingSystemPrompt, estimateTokens;
import '../../core/llm/provider_models.dart';
import '../../core/st/prompt_assembler.dart';
import '../../data/book_repo.dart';
import '../../data/draft_store.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/tavern_repo.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import '../widgets/model_switch_pill.dart';
import '../widgets/thinking_level_selector.dart';

enum SystemPromptMode {
  tavern('酒馆'),
  writing('长篇写作');

  const SystemPromptMode(this.label);
  final String label;
}

/// Chatbox 风格的「一键系统提示词」弹层：在写作页或酒馆聊天页顶栏点一下直接弹出，
/// 支持实时字数/Token 统计、模板一键填入、长文本舒适编辑、复制/清空/另存模板。
Future<String?> showQuickSystemPromptSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required String initialText,
  required String hint,
  required SystemPromptMode mode,
  List<String> quickMacros = const [],
  String? draftKey,
}) async {
  final bookRepo = context.read<BookRepo>();
  final templates = (await bookRepo.prompts())
      .where((p) => p.kind == PromptKind.system)
      .toList(growable: false);
  if (!context.mounted) return null;
  return showFormSheet<String>(
    context: context,
    builder: (_) => _QuickSystemPromptSheet(
      title: title,
      subtitle: subtitle,
      initialText: initialText,
      hint: hint,
      mode: mode,
      templates: templates,
      quickMacros: quickMacros,
      bookRepo: bookRepo,
      draftKey: draftKey,
    ),
  );
}

class _QuickSystemPromptSheet extends StatefulWidget {
  const _QuickSystemPromptSheet({
    required this.title,
    required this.subtitle,
    required this.initialText,
    required this.hint,
    required this.mode,
    required this.templates,
    required this.quickMacros,
    required this.bookRepo,
    this.draftKey,
  });

  final String title;
  final String subtitle;
  final String initialText;
  final String hint;
  final SystemPromptMode mode;
  final List<PromptCard> templates;
  final List<String> quickMacros;
  final BookRepo bookRepo;
  final String? draftKey;

  @override
  State<_QuickSystemPromptSheet> createState() =>
      _QuickSystemPromptSheetState();
}

class _QuickSystemPromptSheetState extends State<_QuickSystemPromptSheet> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialText,
  );
  TextDraftBinding? _draft;

  @override
  void initState() {
    super.initState();
    if (widget.draftKey != null && widget.draftKey!.trim().isNotEmpty) {
      _draft = TextDraftBinding(
        store: draftStoreOf(context),
        key: widget.draftKey,
        controller: _ctrl,
        baseline: widget.initialText,
      );
    }
    _ctrl.addListener(_onChanged);
  }

  @override
  void dispose() {
    _draft?.dispose();
    _ctrl.removeListener(_onChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _insertToken(String token) {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final next = text.replaceRange(start, end, token);
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  Future<void> _saveAsTemplate() async {
    final body = _ctrl.text.trim();
    if (body.isEmpty) {
      showFrostedToast(context, '提示词为空，先写一点再存模板');
      return;
    }
    final title = await showFrostedInputDialog(
      context,
      title: '另存为系统提示词模板',
      hint: '模板名，例如：我的古风长篇提示词',
      draftKey: 'sys_prompt:save_tpl_title',
    );
    if (title == null || title.trim().isEmpty || !mounted) return;
    await widget.bookRepo.savePrompt(
      PromptCard(
        id: newId('sys'),
        title: title.trim(),
        body: body,
        kind: PromptKind.system,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (mounted) showFrostedToast(context, '已保存到模板库「${title.trim()}」');
  }

  @override
  Widget build(BuildContext context) {
    final text = _ctrl.text;
    final words = countWords(text);
    final tokens = estimateTokens(text);
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FrostedGlyphs.rule, size: 18, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        '${widget.subtitle} · $words 字 / ~$tokens tok',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    _draft?.clearAndDetach();
                    Navigator.of(context).pop(_ctrl.text.trim());
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            AiQuickConfigBar(
              slot: widget.mode == SystemPromptMode.tavern
                  ? ModelRouteSlot.tavern
                  : ModelRouteSlot.text,
              inlineThinking: false,
            ),
            if (_draft?.restored ?? false) ...[
              const SizedBox(height: 8),
              DraftRestoredBanner(
                onRestore: () {
                  _draft?.restoreBaseline();
                  if (mounted) setState(() {});
                },
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _ctrl,
              autofocus: true,
              minLines: 6,
              maxLines: 12,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              style: ParagraphStyleScope.of(context).bodyStyle(context),
              decoration: InputDecoration(hintText: widget.hint),
            ),
            if (widget.quickMacros.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final token in widget.quickMacros)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FrostedTapSurface(
                          pill: true,
                          fill: context.scheme.surfaceContainerHighest
                              .withValues(alpha: 0.6),
                          onPressed: () => _insertToken(token),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              token,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(color: context.inkSecondary),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (widget.templates.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                '一键套用模板',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkSecondary),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final tpl in widget.templates)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FrostedTapSurface(
                          pill: true,
                          fill: context.accent.withValues(alpha: 0.12),
                          onPressed: () {
                            _ctrl.value = TextEditingValue(
                              text: tpl.body,
                              selection: TextSelection.collapsed(
                                offset: tpl.body.length,
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              tpl.title,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(
                                    color: context.accent,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                _miniAction(
                  context,
                  '复制',
                  text.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: text));
                          if (context.mounted) {
                            showFrostedToast(context, '已复制系统提示词');
                          }
                        },
                ),
                const SizedBox(width: 6),
                _miniAction(
                  context,
                  '清空',
                  text.isEmpty ? null : () => _ctrl.clear(),
                ),
                const SizedBox(width: 6),
                _miniAction(
                  context,
                  '存为模板',
                  text.isEmpty ? null : _saveAsTemplate,
                ),
                const Spacer(),
                _miniAction(context, '完整管理', () {
                  Navigator.of(context).pop();
                  pushPage(context, SystemPromptPage(initialMode: widget.mode));
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniAction(BuildContext context, String label, VoidCallback? onTap) =>
      FrostedTapSurface(
        pill: true,
        fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        onPressed: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(
                  color: onTap == null
                      ? context.inkTertiary
                      : context.inkSecondary,
                ),
          ),
        ),
      );
}

/// 系统提示词中心：统一管理「酒馆主提示 / 后置指令」「长篇写作系统提示词」、
/// 「输出长度不限与上下文预算」以及可复用的系统提示词模板库。
class SystemPromptPage extends StatefulWidget {
  const SystemPromptPage({
    super.key,
    this.initialMode = SystemPromptMode.tavern,
  });

  final SystemPromptMode initialMode;

  @override
  State<SystemPromptPage> createState() => _SystemPromptPageState();
}

class _SystemPromptPageState extends State<SystemPromptPage> {
  late final TavernRepo _tavernRepo = context.read<TavernRepo>();
  late final BookRepo _bookRepo = context.read<BookRepo>();
  late final FotextSettings _settings = context.read<FotextSettings>();
  late final TextDraftStore? _drafts = draftStoreOf(context);
  late SystemPromptMode _mode = widget.initialMode;
  List<StPreset> _presets = const [];
  StPreset _activePreset = builtinStPresets.first;
  List<PromptCard> _templates = const [];

  final TextEditingController _tavernMain = TextEditingController();
  final TextEditingController _tavernPost = TextEditingController();
  final TextEditingController _writingSys = TextEditingController();
  String _lastTavernMain = '';
  String _lastTavernPost = '';
  String _lastWritingSys = '';
  Timer? _tavernSaveTimer;
  Timer? _writingSaveTimer;
  bool _tavernDirty = false;
  bool _writingDirty = false;
  bool _suppressAutoSave = false;
  bool _forbidCharOverride = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _tavernMain.addListener(_onTavernEdit);
    _tavernPost.addListener(_onTavernEdit);
    _writingSys.addListener(_onWritingEdit);
    _drafts?.registerFlusher(_flushAll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _drafts?.unregisterFlusher(_flushAll);
    _tavernSaveTimer?.cancel();
    _writingSaveTimer?.cancel();
    _flushAll();
    _tavernMain.removeListener(_onTavernEdit);
    _tavernPost.removeListener(_onTavernEdit);
    _writingSys.removeListener(_onWritingEdit);
    _tavernMain.dispose();
    _tavernPost.dispose();
    _writingSys.dispose();
    super.dispose();
  }

  void _flushAll() {
    _tavernSaveTimer?.cancel();
    _writingSaveTimer?.cancel();
    if (_loading) return;
    if (_tavernDirty) unawaited(_saveTavernPrompt(silent: true));
    if (_writingDirty) _saveWritingPrompt(silent: true);
  }

  void _onTavernEdit() {
    if (_suppressAutoSave || _loading) return;
    final changed =
        _tavernMain.text != _lastTavernMain ||
        _tavernPost.text != _lastTavernPost;
    if (!changed) return;
    _lastTavernMain = _tavernMain.text;
    _lastTavernPost = _tavernPost.text;
    _tavernDirty = true;
    _tavernSaveTimer?.cancel();
    _tavernSaveTimer = Timer(
      Duration(milliseconds: _settings.autoSaveMs),
      () => unawaited(_saveTavernPrompt(silent: true)),
    );
    if (mounted) setState(() {});
  }

  void _onWritingEdit() {
    if (_suppressAutoSave || _loading) return;
    if (_writingSys.text == _lastWritingSys) return;
    _lastWritingSys = _writingSys.text;
    _writingDirty = true;
    _writingSaveTimer?.cancel();
    _writingSaveTimer = Timer(
      Duration(milliseconds: _settings.autoSaveMs),
      () => _saveWritingPrompt(silent: true),
    );
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final presets = await _tavernRepo.presets();
    final active = await _tavernRepo.resolvePreset(
      globalId: _settings.tavernPresetId,
    );
    final allPrompts = await _bookRepo.prompts();
    final templates = allPrompts
        .where((p) => p.kind == PromptKind.system)
        .toList(growable: false);

    if (!mounted) return;
    _presets = presets;
    _suppressAutoSave = true;
    _bindPreset(active);
    _writingSys.text = _settings.writingSystemPrompt;
    _lastWritingSys = _writingSys.text;
    _writingDirty = false;
    _suppressAutoSave = false;
    setState(() {
      _templates = templates;
      _loading = false;
    });
  }

  void _bindPreset(StPreset preset) {
    _activePreset = preset;
    var mainText = '';
    var postText = '';
    var forbid = false;
    for (final b in preset.prompts) {
      if (b.identifier == 'main') {
        mainText = b.content;
        forbid = b.forbidOverrides;
      } else if (b.identifier == 'jailbreak' ||
          b.identifier == 'postHistoryInstructions') {
        postText = b.content;
      }
    }
    final prevSuppress = _suppressAutoSave;
    _suppressAutoSave = true;
    _tavernMain.text = mainText;
    _tavernPost.text = postText;
    _lastTavernMain = mainText;
    _lastTavernPost = postText;
    _tavernDirty = false;
    _forbidCharOverride = forbid;
    _suppressAutoSave = prevSuppress;
  }

  Future<void> _switchPreset() async {
    if (_presets.isEmpty) return;
    if (_tavernDirty) await _saveTavernPrompt(silent: true);
    if (!mounted) return;
    final picked = await showFrostedChoices<String>(
      context,
      title: '选择要编辑的酒馆预设',
      choices: [
        for (final p in _presets)
          FrostedChoice(
            value: p.id,
            label: p.name,
            selected: p.id == _activePreset.id,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final next = _presets.firstWhere((p) => p.id == picked);
    _settings.setTavernPresetId(next.id);
    setState(() => _bindPreset(next));
  }

  Future<void> _saveTavernPrompt({bool silent = false}) async {
    _tavernSaveTimer?.cancel();
    final nextPrompts = List<StPromptBlock>.of(_activePreset.prompts);
    final nextOrder = List<StPromptOrderItem>.of(_activePreset.promptOrder);

    void upsert(String id, String name, String content, {bool? forbid}) {
      final idx = nextPrompts.indexWhere((b) => b.identifier == id);
      if (idx >= 0) {
        nextPrompts[idx] = nextPrompts[idx].copyWith(
          content: content,
          forbidOverrides: forbid,
        );
      } else {
        nextPrompts.add(
          StPromptBlock(
            identifier: id,
            name: name,
            role: LlmRole.system,
            content: content,
            systemPrompt: true,
            forbidOverrides: forbid ?? false,
          ),
        );
        if (!nextOrder.any((o) => o.identifier == id)) {
          if (id == 'main') {
            nextOrder.insert(
              0,
              StPromptOrderItem(identifier: id, enabled: true),
            );
          } else {
            nextOrder.add(StPromptOrderItem(identifier: id, enabled: true));
          }
        }
      }
    }

    upsert(
      'main',
      '主系统提示词 (Main)',
      _tavernMain.text.trim(),
      forbid: _forbidCharOverride,
    );
    final hasPhi = nextPrompts.any(
      (b) => b.identifier == 'postHistoryInstructions',
    );
    upsert(
      hasPhi ? 'postHistoryInstructions' : 'jailbreak',
      '后置指令 (Post-History)',
      _tavernPost.text.trim(),
    );

    final updated = _activePreset.copyWith(
      prompts: nextPrompts,
      promptOrder: nextOrder,
    );
    _activePreset = updated;
    _tavernDirty = false;
    _presets = [
      for (final p in _presets) p.id == updated.id ? updated : p,
    ];
    await _tavernRepo.savePreset(updated);
    if (!mounted) return;
    setState(() {});
    if (!silent) {
      showFrostedToast(context, '已保存到预设「${updated.name}」');
    }
  }

  void _saveWritingPrompt({bool silent = false}) {
    _writingSaveTimer?.cancel();
    _writingDirty = false;
    final value = _writingSys.text.trim();
    _settings.setWritingSystemPrompt(value);
    if (!mounted) return;
    setState(() {});
    if (!silent) {
      showFrostedToast(
        context,
        value.isEmpty ? '已恢复使用内置默认创作守则' : '写作系统提示词已保存（原样置顶发送，下一次生成生效）',
      );
    }
  }

  Future<void> _saveCurrentAsTemplate() async {
    final body = _mode == SystemPromptMode.tavern
        ? _tavernMain.text.trim()
        : _writingSys.text.trim();
    if (body.isEmpty) {
      showFrostedToast(context, '当前提示词还是空的，先写一点再存成模板');
      return;
    }
    final title = await showFrostedInputDialog(
      context,
      title: '另存为系统提示词模板',
      hint: _mode == SystemPromptMode.tavern
          ? '例如：酒馆 · 悬疑克制风'
          : '例如：写作 · 轻快都市视角',
      draftKey: 'sys_prompt:page_tpl_title',
    );
    if (title == null || title.trim().isEmpty || !mounted) return;
    await context.read<BookRepo>().savePrompt(
      PromptCard(
        id: newId('sys'),
        title: title.trim(),
        body: body,
        kind: PromptKind.system,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!mounted) return;
    await _load();
    if (mounted) showFrostedToast(context, '已存成模板「${title.trim()}」');
  }

  Future<void> _importTemplateJson() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json', 'txt', 'md'],
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null || !mounted) return;
    var bytes = file.bytes;
    if (bytes == null && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null || !mounted) return;
    final raw = utf8.decode(bytes, allowMalformed: true).trim();
    var title = file.name.replaceAll(
      RegExp(r'\.(json|txt|md)$', caseSensitive: false),
      '',
    );
    var content = raw;
    if (raw.startsWith('{')) {
      try {
        final map = (jsonDecode(raw) as Map).cast<String, Object?>();
        final name = '${map['name'] ?? map['title'] ?? ''}'.trim();
        final body =
            '${map['content'] ?? map['body'] ?? map['system_prompt'] ?? ''}'
                .trim();
        if (name.isNotEmpty) title = name;
        if (body.isNotEmpty) content = body;
      } on Object {
        // 非标准 JSON 时按纯文本导入。
      }
    }
    if (content.isEmpty) {
      showFrostedToast(context, '文件里没有可读的系统提示词内容', level: BannerLevel.error);
      return;
    }
    await context.read<BookRepo>().savePrompt(
      PromptCard(
        id: newId('sys'),
        title: title.isEmpty ? '导入的系统提示词' : title,
        body: content,
        kind: PromptKind.system,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!mounted) return;
    await _load();
    if (mounted) showFrostedToast(context, '已导入系统提示词模板「$title」');
  }

  Future<void> _applyTemplate(
    PromptCard card, {
    SystemPromptMode? target,
  }) async {
    final to = target ?? _mode;
    if (to == SystemPromptMode.tavern) {
      _tavernMain.text = card.body;
      setState(() => _mode = SystemPromptMode.tavern);
      await _saveTavernPrompt();
    } else {
      _writingSys.text = card.body;
      setState(() => _mode = SystemPromptMode.writing);
      _saveWritingPrompt();
    }
  }

  Future<void> _templateMenu(PromptCard card) async {
    final action = await showFrostedChoices<String>(
      context,
      title: card.title,
      choices: [
        const FrostedChoice(
          value: 'apply_tavern',
          label: '套用到酒馆当前预设',
          leading: GlyphIcon(FotextGlyphs.tavern, size: 18),
        ),
        const FrostedChoice(
          value: 'apply_writing',
          label: '套用到长篇写作',
          leading: GlyphIcon(FotextGlyphs.quill, size: 18),
        ),
        const FrostedChoice(
          value: 'edit',
          label: '编辑模板正文',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        const FrostedChoice(
          value: 'export',
          label: '导出为 ST System Prompt JSON',
          leading: GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
        if (!card.builtin)
          const FrostedChoice(
            value: 'delete',
            label: '删除模板',
            destructive: true,
            leading: GlyphIcon(FrostedGlyphs.delete, size: 18),
          ),
      ],
    );
    if (action == null || !mounted) return;
    final repo = context.read<BookRepo>();
    switch (action) {
      case 'apply_tavern':
        await _applyTemplate(card, target: SystemPromptMode.tavern);
      case 'apply_writing':
        await _applyTemplate(card, target: SystemPromptMode.writing);
      case 'edit':
        final next = await showFrostedInputDialog(
          context,
          title: card.title,
          initial: card.body,
          multiline: true,
          confirmText: '保存',
          draftKey: 'sys_prompt:tpl:${card.id}',
        );
        if (next == null || next.trim().isEmpty || !mounted) return;
        await repo.savePrompt(
          card.copyWith(
            body: next.trim(),
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        if (mounted) await _load();
      case 'export':
        final payload = const JsonEncoder.withIndent(
          '  ',
        ).convert({'name': card.title, 'content': card.body});
        final path = await FilePicker.platform.saveFile(
          dialogTitle: '导出系统提示词 JSON',
          fileName: '${card.title}.json',
          bytes: Uint8List.fromList(utf8.encode(payload)),
        );
        if (mounted) {
          showFrostedToast(context, path == null ? '已取消' : '已导出：$path');
        }
      case 'delete':
        final ok = await showFrostedConfirm(
          context,
          title: '删除模板「${card.title}」？',
          destructive: true,
          confirmText: '删除',
        );
        if (ok != true || !mounted) return;
        await repo.deletePrompt(card.id);
        if (mounted) await _load();
    }
  }

  void _insertMacro(TextEditingController c, String token) {
    final text = c.text;
    final sel = c.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final next = text.replaceRange(start, end, token);
    c.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: '系统提示词',
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.download, size: 20),
          onPressed: _importTemplateJson,
          tooltip: '导入系统提示词 JSON / TXT',
        ),
        TextButton(
          onPressed: _loading
              ? null
              : (_mode == SystemPromptMode.tavern
                    ? _saveTavernPrompt
                    : _saveWritingPrompt),
          child: Text(
            (_mode == SystemPromptMode.tavern ? _tavernDirty : _writingDirty)
                ? '保存'
                : '已保存',
          ),
        ),
      ],
      body: _loading
          ? const FrostedLoading()
          : ListView(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              children: [
                FrostedCard(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      for (final m in SystemPromptMode.values)
                        Expanded(
                          child: FrostedTapSurface(
                            radius: AppCorner.sm,
                            fill: _mode == m
                                ? context.accent.withValues(alpha: 0.14)
                                : const Color(0x00000000),
                            onPressed: () => setState(() => _mode = m),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                m.label,
                                textAlign: TextAlign.center,
                                style: AppTextStyle.subheadline
                                    .of(context)
                                    .copyWith(
                                      color: _mode == m
                                          ? context.accent
                                          : context.inkSecondary,
                                      fontWeight: _mode == m
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (_mode == SystemPromptMode.tavern)
                  _buildTavernEditor(context)
                else
                  _buildWritingEditor(context),
                const SizedBox(height: 4),
                _buildTokenPolicyCard(context),
                FrostedSectionTitle(
                  '系统提示词模板库 (${_templates.length})',
                  trailing: FrostedTapSurface(
                    pill: true,
                    fill: context.accent.withValues(alpha: 0.14),
                    onPressed: _saveCurrentAsTemplate,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        '另存当前',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: context.accent,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ),
                ),
                for (final card in _templates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FrostedCard(
                      onPressed: () => _templateMenu(card),
                      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                      child: Row(
                        children: [
                          Expanded(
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
                                        style: AppTextStyle.subheadline.of(
                                          context,
                                          emphasized: true,
                                        ),
                                      ),
                                    ),
                                    if (card.builtin)
                                      FrostedTag(
                                        label: '内置',
                                        color: context.inkTertiary,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  card.body,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.caption1
                                      .of(context)
                                      .copyWith(color: context.inkSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FrostedTapSurface(
                            pill: true,
                            fill: context.accent.withValues(alpha: 0.14),
                            onPressed: () => _applyTemplate(card),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Text(
                                '套用',
                                style: AppTextStyle.caption1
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
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildTavernEditor(BuildContext context) {
    final words = countWords(_tavernMain.text);
    final tokens = estimateTokens(_tavernMain.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FrostedCard(
          onPressed: _switchPreset,
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '当前绑定预设',
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: context.inkTertiary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _activePreset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ],
                ),
              ),
              FrostedTag(label: '切换预设', color: context.accent),
            ],
          ),
        ),
        FrostedSectionTitle(
          '主系统提示词 (Main Prompt)',
          trailing: Text(
            '$words 字 · ~$tokens tok',
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: context.inkTertiary),
          ),
        ),
        FrostedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _tavernMain,
                minLines: 5,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: ParagraphStyleScope.of(context).bodyStyle(context),
                decoration: const InputDecoration(
                  hintText: '写下酒馆全局主系统提示词，支持 {{char}} / {{user}} 等宏…',
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final token in const [
                      '{{char}}',
                      '{{user}}',
                      '{{persona}}',
                      '{{scenario}}',
                      '{{original}}',
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FrostedTapSurface(
                          pill: true,
                          fill: context.scheme.surfaceContainerHighest
                              .withValues(alpha: 0.6),
                          onPressed: () => _insertMacro(_tavernMain, token),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              token,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(color: context.inkSecondary),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '禁止角色卡的 system_prompt 覆盖主提示',
                      style: AppTextStyle.footnote.of(context),
                    ),
                  ),
                  Switch(
                    value: _forbidCharOverride,
                    onChanged: (v) => setState(() => _forbidCharOverride = v),
                  ),
                ],
              ),
            ],
          ),
        ),
        const FrostedSectionTitle('后置指令 (Post-History / Jailbreak)'),
        FrostedCard(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
          child: TextField(
            controller: _tavernPost,
            minLines: 2,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            style: ParagraphStyleScope.of(context).bodyStyle(context),
            decoration: const InputDecoration.collapsed(
              hintText: '放在聊天历史末尾的收口指令（可选）…',
            ),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: _saveTavernPrompt,
          child: const Text('保存到当前预设'),
        ),
      ],
    );
  }

  Widget _buildWritingEditor(BuildContext context) {
    final isDefault = _writingSys.text.trim().isEmpty;
    final words = countWords(_writingSys.text);
    final tokens = estimateTokens(_writingSys.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FrostedCard(
          padding: const EdgeInsets.all(12),
          child: Text(
            isDefault
                ? '当前使用内置默认守则；填入后将像 Chatbox 一样原样置顶作为 System Prompt 发送（不再套额外规则外框）。每本书还可在写作页顶栏单独设置「本书专属系统提示词」。'
                : '当前已启用自定义写作系统提示词（原样置顶透传）；清空并保存可恢复默认。',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary, height: 1.45),
          ),
        ),
        FrostedSectionTitle(
          '写作全局系统提示词',
          trailing: Text(
            '$words 字 · ~$tokens tok',
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: context.inkTertiary),
          ),
        ),
        FrostedCard(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
          child: TextField(
            controller: _writingSys,
            minLines: 6,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            style: ParagraphStyleScope.of(context).bodyStyle(context),
            decoration: const InputDecoration.collapsed(
              hintText: defaultWritingSystemPrompt,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: _saveWritingPrompt,
                child: const Text('保存写作提示词'),
              ),
            ),
            const SizedBox(width: 8),
            FrostedTapSurface(
              pill: true,
              fill: context.cardFill,
              onPressed: () {
                _writingSys.text = defaultWritingSystemPrompt;
                setState(() {});
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                child: Text('填入默认', style: AppTextStyle.footnote.of(context)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 对齐 Chatbox 的防截断设置卡：回复长度上限（默认不限）与上下文窗口预算。
  Widget _buildTokenPolicyCard(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FrostedSectionTitle('防截断与上下文预算'),
        FrostedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '写作最大回复 Token',
                      style: AppTextStyle.footnote.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ),
                  Text(
                    settings.maxTokens <= 0
                        ? '不限（推荐）'
                        : '${settings.maxTokens}',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: context.accent,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '设为「不限」时与 Chatbox 一致，不向 Gemini / OpenAI 发 max_tokens，彻底避免推理模型思考耗尽配额导致半句截断。',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkTertiary, height: 1.4),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final v in const [0, 4096, 8192, 16384])
                    _settingChip(
                      context,
                      label: v == 0 ? '不限' : '$v',
                      selected: settings.maxTokens == v,
                      onTap: () => settings.setMaxTokens(v),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '写作上下文预算',
                      style: AppTextStyle.footnote.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ),
                  Text(
                    '${(settings.contextBudget / 1000).round()}k tok',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: context.accent,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final b in const [16000, 32000, 64000, 128000])
                    _settingChip(
                      context,
                      label: '${b ~/ 1000}k',
                      selected: settings.contextBudget == b,
                      onTap: () => settings.setContextBudget(b),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '模型思考强度',
                      style: AppTextStyle.footnote.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ),
                  Text(
                    settings.thinkingLevel.label,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: context.accent,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const ThinkingLevelSelector(),
              const SizedBox(height: 6),
              Text(
                thinkingLevelDescription(settings.thinkingLevel),
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkTertiary, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _settingChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => FrostedTapSurface(
    pill: true,
    fill: selected
        ? context.accent.withValues(alpha: 0.16)
        : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
    onPressed: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      child: Text(
        label,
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
