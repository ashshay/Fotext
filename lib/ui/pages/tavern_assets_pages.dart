import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/llm/provider_models.dart';
import '../../core/st/regex_pipeline.dart';
import '../../core/st/st_codecs.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/tavern_repo.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import '../widgets/tavern_avatar.dart';

Future<({String name, Uint8List bytes})?> _pickFileBytes(
  BuildContext context,
  List<String> extensions,
) async {
  final picked = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: extensions,
    withData: true,
  );
  final file = picked?.files.firstOrNull;
  if (file == null) return null;
  var bytes = file.bytes;
  if (bytes == null && file.path != null) {
    bytes = await File(file.path!).readAsBytes();
  }
  if (bytes == null) {
    if (context.mounted) {
      showFrostedToast(context, '读不到该文件内容，请换目录再试', level: BannerLevel.error);
    }
    return null;
  }
  return (name: file.name, bytes: bytes);
}

// ================================================================== 用户人设

class TavernPersonasPage extends StatefulWidget {
  const TavernPersonasPage({super.key});

  @override
  State<TavernPersonasPage> createState() => _TavernPersonasPageState();
}

class _TavernPersonasPageState extends State<TavernPersonasPage> {
  List<StPersona> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await context.read<TavernRepo>().personas();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _edit([StPersona? persona]) async {
    final repo = context.read<TavernRepo>();
    final settings = context.read<FotextSettings>();
    await showFloatingDialog<void>(
      context: context,
      child: _PersonaEditorDialog(
        persona: persona,
        repo: repo,
        onSaved: (saved) {
          if (saved.isDefault) settings.setTavernPersonaId(saved.id);
        },
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: '用户人设 (Personas)',
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
          onPressed: () => _edit(),
          tooltip: '新建人设',
        ),
      ],
      body: _loading
          ? const FrostedLoading()
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final p = _items[index];
                return FrostedCard(
                  onPressed: () => _edit(p),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      TavernAvatar(
                        name: p.name,
                        imagePath: p.avatarPath,
                        size: 46,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    p.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                ),
                                if (p.isDefault)
                                  const FrostedTag(
                                    label: '默认',
                                    icon: FrostedGlyphs.pin,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              p.description.isEmpty
                                  ? '未填写人设描述 · ${p.injectionPosition.label}'
                                  : p.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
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
}

class _PersonaEditorDialog extends StatefulWidget {
  const _PersonaEditorDialog({
    required this.persona,
    required this.repo,
    required this.onSaved,
  });

  final StPersona? persona;
  final TavernRepo repo;
  final ValueChanged<StPersona> onSaved;

  @override
  State<_PersonaEditorDialog> createState() => _PersonaEditorDialogState();
}

class _PersonaEditorDialogState extends State<_PersonaEditorDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.persona?.name ?? '',
  );
  late final TextEditingController _desc = TextEditingController(
    text: widget.persona?.description ?? '',
  );
  late final TextEditingController _depth = TextEditingController(
    text: '${widget.persona?.injectionDepth ?? 2}',
  );
  late StPersonaPosition _pos =
      widget.persona?.injectionPosition ?? StPersonaPosition.inPrompt;
  late bool _isDefault = widget.persona?.isDefault ?? false;
  late String _avatarPath = widget.persona?.avatarPath ?? '';
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_persona:${widget.persona?.id ?? 'new'}',
      fields: {'name': _name, 'desc': _desc, 'depth': _depth},
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _draft.dispose();
    _name.dispose();
    _desc.dispose();
    _depth.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final picked = await _pickFileBytes(context, const [
      'png',
      'jpg',
      'jpeg',
      'webp',
    ]);
    if (picked == null || !mounted) return;
    final id = widget.persona?.id ?? newId('persona');
    final ext = picked.name.contains('.')
        ? picked.name.split('.').last.toLowerCase()
        : 'png';
    final path = await widget.repo.saveAssetBytes(
      picked.bytes,
      subDir: 'avatars',
      fileName: 'p-$id.$ext',
    );
    if (mounted && path.isNotEmpty) setState(() => _avatarPath = path);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showFrostedToast(context, '请先填一个人设名字');
      return;
    }
    final next = StPersona(
      id: widget.persona?.id ?? newId('persona'),
      name: name,
      avatarPath: _avatarPath,
      description: _desc.text.trim(),
      injectionPosition: _pos,
      injectionDepth: (int.tryParse(_depth.text.trim()) ?? 2).clamp(0, 99),
      isDefault: _isDefault,
      boundCharacterIds: widget.persona?.boundCharacterIds ?? const [],
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await widget.repo.savePersona(next);
    _draft.clearAndDetach();
    widget.onSaved(next);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final p = widget.persona;
    if (p == null) return;
    final ok = await showFrostedConfirm(
      context,
      title: '删除人设「${p.name}」？',
      destructive: true,
      confirmText: '删除',
    );
    if (ok != true || !mounted) return;
    await widget.repo.deletePersona(p.id);
    _draft.clearAndDetach();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.persona == null ? '新建用户人设' : '编辑人设',
      hasFields: true,
      actions: [
        if (widget.persona != null)
          TextButton(onPressed: _delete, child: const Text('删除')),
        TextButton(
          onPressed: () {
            _draft.clearAndDetach();
            Navigator.of(context).pop();
          },
          child: const Text('取消'),
        ),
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
            Row(
              children: [
                GestureDetector(
                  onTap: _pickAvatar,
                  child: TavernAvatar(
                    name: _name.text.isEmpty ? '你' : _name.text,
                    imagePath: _avatarPath,
                    size: 52,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      hintText: '称呼（对应 {{user}}）',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _desc,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText: '人设描述（外貌、身份、性格，对应 {{persona}}）',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '注入位置：${_pos.label}',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                FrostedTapSurface(
                  pill: true,
                  fill: context.cardFill,
                  onPressed: () async {
                    final picked = await showFrostedChoices<StPersonaPosition>(
                      context,
                      title: '选择人设注入位置',
                      choices: [
                        for (final pos in StPersonaPosition.values)
                          FrostedChoice(
                            value: pos,
                            label: pos.label,
                            selected: pos == _pos,
                          ),
                      ],
                    );
                    if (picked != null) setState(() => _pos = picked);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text('切换', style: AppTextStyle.caption1.of(context)),
                  ),
                ),
              ],
            ),
            if (_pos == StPersonaPosition.atDepth) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _depth,
                decoration: const InputDecoration(hintText: '深度 @D（默认 2）'),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text('设为全局默认人设', style: AppTextStyle.footnote.of(context)),
                ),
                Switch(
                  value: _isDefault,
                  onChanged: (v) => setState(() => _isDefault = v),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =========================================================== Chat Completion 预设

class TavernPresetsPage extends StatefulWidget {
  const TavernPresetsPage({super.key});

  @override
  State<TavernPresetsPage> createState() => _TavernPresetsPageState();
}

class _TavernPresetsPageState extends State<TavernPresetsPage> {
  List<StPreset> _presets = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await context.read<TavernRepo>().presets();
    if (!mounted) return;
    setState(() {
      _presets = list;
      _loading = false;
    });
  }

  Future<void> _importPreset() async {
    final picked = await _pickFileBytes(context, const ['json']);
    if (picked == null || !mounted) return;
    try {
      final raw = utf8.decode(picked.bytes, allowMalformed: true);
      final name = picked.name.replaceAll(RegExp(r'\.json$', caseSensitive: false), '');
      final preset = await context.read<TavernRepo>().importPresetJson(
        raw,
        fallbackName: name,
      );
      if (!mounted) return;
      context.read<FotextSettings>().setTavernPresetId(preset.id);
      await _load();
      if (mounted) showFrostedToast(context, '已导入并启用预设「${preset.name}」');
    } on Object catch (err) {
      if (mounted) {
        showFrostedToast(context, cleanError(err), level: BannerLevel.error);
      }
    }
  }

  Future<void> _createBlank() async {
    final name = await showFrostedInputDialog(
      context,
      title: '新建对话预设',
      hint: '预设名称，例如：Claude 长篇细腻风',
      draftKey: 'st_preset:new_name',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final base = _presets.first;
    final created = base.copyWith(name: name.trim(), builtin: false);
    final fresh = StPreset.fromJson({...created.toJson(), 'id': newId('preset')});
    await context.read<TavernRepo>().savePreset(fresh);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await pushPage(context, TavernPresetEditorPage(preset: fresh));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    final activeId = settings.tavernPresetId.isEmpty && _presets.isNotEmpty
        ? _presets.first.id
        : settings.tavernPresetId;

    return FrostedPage(
      title: '对话预设',
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.download, size: 21),
          onPressed: _importPreset,
          tooltip: '导入 ST 预设 JSON',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
          onPressed: _createBlank,
          tooltip: '新建预设',
        ),
      ],
      body: _loading
          ? const FrostedLoading()
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              itemCount: _presets.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final preset = _presets[index];
                final selected = preset.id == activeId;
                final enabledCount = preset.promptOrder
                    .where((o) => o.enabled)
                    .length;
                return FrostedCard(
                  fill: selected ? context.accent.withValues(alpha: 0.1) : null,
                  onPressed: () async {
                    await pushPage(
                      context,
                      TavernPresetEditorPage(preset: preset),
                    );
                    if (mounted) await _load();
                  },
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              preset.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.subheadline.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                          ),
                          if (selected)
                            const FrostedTag(
                              label: '当前启用',
                              icon: FrostedGlyphs.signIn,
                            )
                          else
                            FrostedTapSurface(
                              pill: true,
                              fill: context.accent.withValues(alpha: 0.14),
                              onPressed: () {
                                settings.setTavernPresetId(preset.id);
                                showFrostedToast(
                                  context,
                                  '已启用「${preset.name}」',
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                child: Text(
                                  '启用',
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
                      const SizedBox(height: 6),
                      Text(
                        '上下文 ${preset.contextSize} · 输出 ${preset.maxTokens > 0 ? preset.maxTokens : '不限'} · '
                        '温度 ${preset.sampling.temperature?.toStringAsFixed(2) ?? '默认'} · '
                        '$enabledCount/${preset.promptOrder.length} 个提示词块',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

/// 预设编辑器：采样参数 + Prompt Manager 排序/开关/编辑 + ST JSON 导出。
class TavernPresetEditorPage extends StatefulWidget {
  const TavernPresetEditorPage({super.key, required this.preset});

  final StPreset preset;

  @override
  State<TavernPresetEditorPage> createState() => _TavernPresetEditorPageState();
}

class _TavernPresetEditorPageState extends State<TavernPresetEditorPage> {
  late StPreset _preset = widget.preset;
  late final TextEditingController _name = TextEditingController(
    text: widget.preset.name,
  );
  late final TextEditingController _context = TextEditingController(
    text: '${widget.preset.contextSize}',
  );
  late final TextEditingController _maxTokens = TextEditingController(
    text: widget.preset.maxTokens > 0 ? '${widget.preset.maxTokens}' : '',
  );
  late final TextEditingController _prefill = TextEditingController(
    text: widget.preset.prefill,
  );
  late final TextEditingController _topP = TextEditingController(
    text: widget.preset.sampling.topP?.toString() ?? '',
  );
  late final TextEditingController _topK = TextEditingController(
    text: widget.preset.sampling.topK?.toString() ?? '',
  );
  late final TextEditingController _minP = TextEditingController(
    text: widget.preset.sampling.minP?.toString() ?? '',
  );
  late final TextEditingController _freqPen = TextEditingController(
    text: widget.preset.sampling.frequencyPenalty?.toString() ?? '',
  );
  late final TextEditingController _presPen = TextEditingController(
    text: widget.preset.sampling.presencePenalty?.toString() ?? '',
  );
  late final TextEditingController _repPen = TextEditingController(
    text: widget.preset.sampling.repetitionPenalty?.toString() ?? '',
  );
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_preset:${widget.preset.id}',
      fields: {
        'name': _name,
        'context': _context,
        'maxTokens': _maxTokens,
        'prefill': _prefill,
        'topP': _topP,
        'topK': _topK,
        'minP': _minP,
        'freqPen': _freqPen,
        'presPen': _presPen,
        'repPen': _repPen,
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
    _context.dispose();
    _maxTokens.dispose();
    _prefill.dispose();
    _topP.dispose();
    _topK.dispose();
    _minP.dispose();
    _freqPen.dispose();
    _presPen.dispose();
    _repPen.dispose();
    super.dispose();
  }

  StPreset _collect() {
    double? parseD(TextEditingController c) => double.tryParse(c.text.trim());
    int? parseI(TextEditingController c) => int.tryParse(c.text.trim());
    return _preset.copyWith(
      name: _name.text.trim().isEmpty ? _preset.name : _name.text.trim(),
      contextSize: (int.tryParse(_context.text.trim()) ?? _preset.contextSize)
          .clamp(1024, 1000000),
      maxTokens: _maxTokens.text.trim().isEmpty
          ? 0
          : (int.tryParse(_maxTokens.text.trim()) ?? 0).clamp(0, 65536),
      prefill: _prefill.text,
      sampling: _preset.sampling.copyWith(
        topP: parseD(_topP),
        clearTopP: _topP.text.trim().isEmpty,
        topK: parseI(_topK),
        clearTopK: _topK.text.trim().isEmpty,
        minP: parseD(_minP),
        clearMinP: _minP.text.trim().isEmpty,
        frequencyPenalty: parseD(_freqPen),
        clearFrequencyPenalty: _freqPen.text.trim().isEmpty,
        presencePenalty: parseD(_presPen),
        clearPresencePenalty: _presPen.text.trim().isEmpty,
        repetitionPenalty: parseD(_repPen),
        clearRepetitionPenalty: _repPen.text.trim().isEmpty,
      ),
    );
  }

  Future<void> _save() async {
    final next = _collect();
    await context.read<TavernRepo>().savePreset(next);
    _draft.commitBaseline();
    if (!mounted) return;
    setState(() => _preset = next);
    showFrostedToast(context, '预设已保存');
  }

  Future<void> _exportJson() async {
    final next = _collect();
    final json = const JsonEncoder.withIndent(
      '  ',
    ).convert(StCodecs.encodePresetJson(next));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出 SillyTavern 预设 JSON',
      fileName: '${next.name}.json',
      bytes: Uint8List.fromList(utf8.encode(json)),
    );
    if (!mounted) return;
    showFrostedToast(context, path == null ? '已取消导出' : '已导出：$path');
  }

  Future<void> _delete() async {
    if (_preset.builtin) {
      showFrostedToast(context, '内置预设可以改参数与提示词，但不能删除');
      return;
    }
    final ok = await showFrostedConfirm(
      context,
      title: '删除预设「${_preset.name}」？',
      destructive: true,
      confirmText: '删除',
    );
    if (ok != true || !mounted) return;
    await context.read<TavernRepo>().deletePreset(_preset.id);
    _draft.clearAndDetach();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _addBlock() async {
    final name = await showFrostedInputDialog(
      context,
      title: '新增提示词条目',
      hint: '名称，例如：文风约束 / 状态栏规则',
      draftKey: 'st_block_new:${_preset.id}',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final id = newId('blk');
    final block = StPromptBlock(
      identifier: id,
      name: name.trim(),
      role: LlmRole.system,
      content: '',
    );
    setState(() {
      _preset = _preset.copyWith(
        prompts: [..._preset.prompts, block],
        promptOrder: [
          ..._preset.promptOrder,
          StPromptOrderItem(identifier: id, enabled: true),
        ],
      );
    });
    await _editBlock(block);
  }

  Future<void> _editBlock(StPromptBlock block) async {
    if (block.marker) {
      showFrostedToast(context, '「${block.name}」是动态占位块，可用右侧开关和上下箭头调整位置');
      return;
    }
    final updated = await showFloatingDialog<StPromptBlock>(
      context: context,
      child: _PromptBlockDialog(presetId: _preset.id, block: block),
    );
    if (updated == null || !mounted) return;
    setState(() {
      _preset = _preset.copyWith(
        prompts: [
          for (final b in _preset.prompts)
            b.identifier == updated.identifier ? updated : b,
        ],
      );
    });
  }

  void _moveOrder(int index, int delta) {
    final next = index + delta;
    if (next < 0 || next >= _preset.promptOrder.length) return;
    final list = List<StPromptOrderItem>.of(_preset.promptOrder);
    final item = list.removeAt(index);
    list.insert(next, item);
    setState(() => _preset = _preset.copyWith(promptOrder: list));
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final b in _preset.prompts) b.identifier: b};
    final temp = _preset.sampling.temperature ?? 1.0;

    return FrostedPage(
      title: _preset.name,
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.share, size: 20),
          onPressed: _exportJson,
          tooltip: '导出 ST 预设 JSON',
        ),
        if (!_preset.builtin)
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.delete, size: 20),
            onPressed: _delete,
            tooltip: '删除',
          ),
        TextButton(onPressed: _save, child: const Text('保存')),
      ],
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
            const SizedBox(height: 8),
          ],
          const FrostedSectionTitle('基本与采样参数'),
          FrostedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(hintText: '预设名称'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '温度 Temperature：${temp.toStringAsFixed(2)}',
                        style: AppTextStyle.footnote.of(context),
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: temp.clamp(0.0, 2.0),
                  min: 0.0,
                  max: 2.0,
                  divisions: 40,
                  onChanged: (v) => setState(() {
                    _preset = _preset.copyWith(
                      sampling: _preset.sampling.copyWith(temperature: v),
                    );
                  }),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: _labeledField(
                        context,
                        '上下文窗口',
                        _context,
                        '32768',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _labeledField(
                        context,
                        '最大回复 Token（留空不限）',
                        _maxTokens,
                        '不限（推荐）',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _labeledField(context, 'Top P', _topP, '0.95'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _labeledField(context, 'Top K', _topK, '留空'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _labeledField(context, 'Min P', _minP, '留空'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _labeledField(context, '频率惩罚', _freqPen, '0.0'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _labeledField(context, '存在惩罚', _presPen, '0.0'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _labeledField(context, '重复惩罚', _repPen, '1.0'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '消息后处理：${_preset.postProcessing.label}',
                        style: AppTextStyle.footnote.of(context),
                      ),
                    ),
                    FrostedTapSurface(
                      pill: true,
                      fill: context.cardFill,
                      onPressed: () async {
                        final picked =
                            await showFrostedChoices<PromptPostProcessing>(
                              context,
                              title: '提示词消息后处理',
                              choices: [
                                for (final m in PromptPostProcessing.values)
                                  FrostedChoice(
                                    value: m,
                                    label: m.label,
                                    selected: m == _preset.postProcessing,
                                  ),
                              ],
                            );
                        if (picked != null) {
                          setState(
                            () =>
                                _preset = _preset.copyWith(postProcessing: picked),
                          );
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Text(
                          '切换',
                          style: AppTextStyle.caption1.of(context),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Gemini 关闭默认安全拦截（OFF）',
                        style: AppTextStyle.footnote.of(context),
                      ),
                    ),
                    Switch(
                      value: _preset.sampling.geminiSafetyOff,
                      onChanged: (v) => setState(() {
                        _preset = _preset.copyWith(
                          sampling: _preset.sampling.copyWith(
                            geminiSafetyOff: v,
                          ),
                        );
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _prefill,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: 'Assistant Prefill（可选，留空关闭）',
                  ),
                ),
              ],
            ),
          ),
          FrostedSectionTitle(
            'Prompt Manager 编排 (${_preset.promptOrder.length})',
            trailing: FrostedTapSurface(
              pill: true,
              fill: context.accent.withValues(alpha: 0.14),
              onPressed: _addBlock,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: Text(
                  '新增块',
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
          for (var i = 0; i < _preset.promptOrder.length; i++) ...[
            Builder(
              builder: (context) {
                final item = _preset.promptOrder[i];
                final block = byId[item.identifier];
                final label = block?.name ?? item.identifier;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FrostedCard(
                    onPressed: block == null ? null : () => _editBlock(block),
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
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
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.footnote
                                          .of(context)
                                          .copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: item.enabled
                                                ? context.ink
                                                : context.inkTertiary,
                                          ),
                                    ),
                                  ),
                                  if (block?.marker == true)
                                    FrostedTag(
                                      label: '占位',
                                      color: context.inkTertiary,
                                    )
                                  else if (block?.isInChat == true)
                                    FrostedTag(
                                      label: '@D${block!.injectionDepth}',
                                      color: context.accent,
                                    )
                                  else if (block != null)
                                    FrostedTag(
                                      label: block.role.name,
                                      color: context.inkSecondary,
                                    ),
                                ],
                              ),
                              if (block != null &&
                                  !block.marker &&
                                  block.content.trim().isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  block.content.trim(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.caption2
                                      .of(context)
                                      .copyWith(color: context.inkTertiary),
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const GlyphIcon(FotextGlyphs.chevronUp, size: 15),
                          onPressed: i == 0 ? null : () => _moveOrder(i, -1),
                          tooltip: '上移',
                        ),
                        IconButton(
                          icon: const GlyphIcon(Glyphs.chevronDown, size: 15),
                          onPressed: i == _preset.promptOrder.length - 1
                              ? null
                              : () => _moveOrder(i, 1),
                          tooltip: '下移',
                        ),
                        Switch(
                          value: item.enabled,
                          onChanged: (v) {
                            final list = List<StPromptOrderItem>.of(
                              _preset.promptOrder,
                            );
                            list[i] = item.copyWith(enabled: v);
                            setState(
                              () => _preset = _preset.copyWith(promptOrder: list),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
  Widget _labeledField(
    BuildContext context,
    String label,
    TextEditingController controller,
    String hint,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 3),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.caption2
              .of(context)
              .copyWith(color: context.inkSecondary),
        ),
      ),
      TextField(
        controller: controller,
        decoration: InputDecoration(hintText: hint),
      ),
    ],
  );
}

class _PromptBlockDialog extends StatefulWidget {
  const _PromptBlockDialog({required this.presetId, required this.block});

  final String presetId;
  final StPromptBlock block;

  @override
  State<_PromptBlockDialog> createState() => _PromptBlockDialogState();
}

class _PromptBlockDialogState extends State<_PromptBlockDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.block.name,
  );
  late final TextEditingController _content = TextEditingController(
    text: widget.block.content,
  );
  late final TextEditingController _depth = TextEditingController(
    text: '${widget.block.injectionDepth}',
  );
  late LlmRole _role = widget.block.role;
  late bool _inChat = widget.block.isInChat;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_block:${widget.presetId}:${widget.block.identifier}',
      fields: {'name': _name, 'content': _content, 'depth': _depth},
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _draft.dispose();
    _name.dispose();
    _content.dispose();
    _depth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '编辑提示词块',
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
          onPressed: () {
            _draft.clearAndDetach();
            Navigator.of(context).pop(
              widget.block.copyWith(
                name: _name.text.trim().isEmpty
                    ? widget.block.name
                    : _name.text.trim(),
                content: _content.text,
                role: _role,
                injectionPosition: _inChat ? 1 : 0,
                injectionDepth: (int.tryParse(_depth.text.trim()) ?? 4).clamp(
                  0,
                  999,
                ),
              ),
            );
          },
          child: const Text('确定'),
        ),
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
              decoration: const InputDecoration(hintText: '块名称'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _content,
              minLines: 4,
              maxLines: 8,
              decoration: const InputDecoration(
                hintText: '支持 {{char}} / {{user}} / {{getvar::...}} 等宏',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '角色：${_role.name}',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                FrostedTapSurface(
                  pill: true,
                  fill: context.cardFill,
                  onPressed: () async {
                    final picked = await showFrostedChoices<LlmRole>(
                      context,
                      title: '消息角色',
                      choices: [
                        for (final r in LlmRole.values)
                          FrostedChoice(
                            value: r,
                            label: r.name,
                            selected: r == _role,
                          ),
                      ],
                    );
                    if (picked != null) setState(() => _role = picked);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text('切换', style: AppTextStyle.caption1.of(context)),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '按深度注入对话中 (@D)',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                Switch(
                  value: _inChat,
                  onChanged: (v) => setState(() => _inChat = v),
                ),
              ],
            ),
            if (_inChat)
              TextField(
                controller: _depth,
                decoration: const InputDecoration(hintText: '插入深度（0 为末尾，默认 4）'),
              ),
          ],
        ),
      ),
    );
  }
}

// =========================================================== World Info 世界书

class TavernLorebooksPage extends StatefulWidget {
  const TavernLorebooksPage({super.key});

  @override
  State<TavernLorebooksPage> createState() => _TavernLorebooksPageState();
}

class _TavernLorebooksPageState extends State<TavernLorebooksPage> {
  List<StLorebook> _books = const [];
  Map<String, int> _counts = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.read<TavernRepo>();
    final books = await repo.lorebooks();
    final counts = <String, int>{};
    for (final b in books) {
      counts[b.id] = (await repo.loreEntries(b.id)).length;
    }
    if (!mounted) return;
    setState(() {
      _books = books;
      _counts = counts;
      _loading = false;
    });
  }

  Future<void> _import() async {
    final picked = await _pickFileBytes(context, const ['json']);
    if (picked == null || !mounted) return;
    try {
      final raw = utf8.decode(picked.bytes, allowMalformed: true);
      final name = picked.name.replaceAll(RegExp(r'\.json$', caseSensitive: false), '');
      final book = await context.read<TavernRepo>().importLorebookJson(
        raw,
        fallbackName: name,
      );
      if (!mounted) return;
      await _load();
      if (mounted) showFrostedToast(context, '已导入世界书「${book.name}」');
    } on Object catch (err) {
      if (mounted) {
        showFrostedToast(context, cleanError(err), level: BannerLevel.error);
      }
    }
  }

  Future<void> _create() async {
    final name = await showFrostedInputDialog(
      context,
      title: '新建世界书',
      hint: '世界书名称',
      draftKey: 'st_wi:new_name',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final book = StLorebook(
      id: newId('wi'),
      name: name.trim(),
      scope: StLorebookScope.global,
      globalEnabled: true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await context.read<TavernRepo>().saveLorebook(book);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await pushPage(context, TavernLorebookEditorPage(lorebook: book));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: '世界书 (World Info)',
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.download, size: 21),
          onPressed: _import,
          tooltip: '导入世界书 JSON',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
          onPressed: _create,
          tooltip: '新建世界书',
        ),
      ],
      body: _loading
          ? const FrostedLoading()
          : _books.isEmpty
          ? FrostedEmpty(
              title: '还没有世界书',
              message:
                  '支持导入 SillyTavern World Info JSON，或在角色卡里自动带入内嵌世界书。'
                  '开启全局开关后，同时对酒馆对话与长篇小说写作生效。',
              icon: FotextGlyphs.lore,
              action: FilledButton(
                onPressed: _import,
                child: const Text('导入世界书 JSON'),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              itemCount: _books.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final book = _books[index];
                final count = _counts[book.id] ?? 0;
                return FrostedCard(
                  onPressed: () async {
                    await pushPage(
                      context,
                      TavernLorebookEditorPage(lorebook: book),
                    );
                    if (mounted) await _load();
                  },
                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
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
                                    book.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                ),
                                FrostedTag(
                                  label: book.scope.label,
                                  color: context.inkSecondary,
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '$count 条目 · 扫描深度 ${book.scanDepth} · 预算 ${book.tokenBudget} tok'
                              '${book.recursiveScanning ? ' · 递归扫描' : ''}',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: context.inkSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: book.globalEnabled,
                            onChanged: (v) async {
                              await context.read<TavernRepo>().saveLorebook(
                                book.copyWith(globalEnabled: v),
                              );
                              if (mounted) await _load();
                            },
                          ),
                          Text(
                            '全局',
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: context.inkTertiary),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class TavernLorebookEditorPage extends StatefulWidget {
  const TavernLorebookEditorPage({super.key, required this.lorebook});

  final StLorebook lorebook;

  @override
  State<TavernLorebookEditorPage> createState() =>
      _TavernLorebookEditorPageState();
}

class _TavernLorebookEditorPageState extends State<TavernLorebookEditorPage> {
  late StLorebook _book = widget.lorebook;
  List<StLoreEntry> _entries = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await context.read<TavernRepo>().loreEntries(_book.id);
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
    });
  }

  Future<void> _editEntry([StLoreEntry? entry]) async {
    final repo = context.read<TavernRepo>();
    await showFloatingDialog<void>(
      context: context,
      child: _LoreEntryDialog(
        lorebookId: _book.id,
        nextUid: _entries.length,
        entry: entry,
        repo: repo,
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _exportJson() async {
    final json = await context.read<TavernRepo>().exportLorebookJson(_book);
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出世界书 JSON',
      fileName: '${_book.name}.json',
      bytes: Uint8List.fromList(utf8.encode(json)),
    );
    if (!mounted) return;
    showFrostedToast(context, path == null ? '已取消' : '已导出：$path');
  }

  Future<void> _deleteBook() async {
    final ok = await showFrostedConfirm(
      context,
      title: '删除世界书「${_book.name}」？',
      message: '下属 ${_entries.length} 条条目会一并删除。',
      destructive: true,
      confirmText: '删除',
    );
    if (ok != true || !mounted) return;
    await context.read<TavernRepo>().deleteLorebook(_book.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: _book.name,
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.share, size: 20),
          onPressed: _exportJson,
          tooltip: '导出 JSON',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.delete, size: 20),
          onPressed: _deleteBook,
          tooltip: '删除世界书',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
          onPressed: () => _editEntry(),
          tooltip: '新增条目',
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
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '全局启用（酒馆与小说通用）',
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ),
                          Switch(
                            value: _book.globalEnabled,
                            onChanged: (v) async {
                              final next = _book.copyWith(globalEnabled: v);
                              await context.read<TavernRepo>().saveLorebook(next);
                              if (mounted) setState(() => _book = next);
                            },
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '递归扫描（条目正文触发其他条目）',
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ),
                          Switch(
                            value: _book.recursiveScanning,
                            onChanged: (v) async {
                              final next = _book.copyWith(recursiveScanning: v);
                              await context.read<TavernRepo>().saveLorebook(next);
                              if (mounted) setState(() => _book = next);
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                FrostedSectionTitle('条目清单 (${_entries.length})'),
                if (_entries.isEmpty)
                  FrostedEmpty(
                    title: '还没有世界书条目',
                    message: '添加常驻设定或关键词触发条目。',
                    icon: FotextGlyphs.lore,
                    action: FilledButton(
                      onPressed: () => _editEntry(),
                      child: const Text('新增条目'),
                    ),
                  )
                else
                  for (final e in _entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FrostedCard(
                        onPressed: () => _editEntry(e),
                        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      FrostedTag(
                                        label: e.constant ? '蓝灯·常驻' : '绿灯·关键词',
                                        color: e.constant
                                            ? context.accent
                                            : context.scheme.tertiary,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          e.name.isEmpty
                                              ? (e.keys.isEmpty
                                                    ? '未命名条目'
                                                    : e.keys.join(', '))
                                              : e.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyle.footnote
                                              .of(context)
                                              .copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: e.enabled
                                                    ? context.ink
                                                    : context.inkTertiary,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${e.position.label}'
                                    '${e.position == StLorePosition.atDepth ? ' @D${e.depth}' : ''} · '
                                    '权重 ${e.insertionOrder}'
                                    '${e.keys.isNotEmpty ? ' · 词：${e.keys.take(4).join("、")}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.caption2
                                        .of(context)
                                        .copyWith(color: context.inkTertiary),
                                  ),
                                  if (e.content.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      e.content,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.caption1
                                          .of(context)
                                          .copyWith(
                                            color: context.inkSecondary,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Switch(
                              value: e.enabled,
                              onChanged: (v) async {
                                await context.read<TavernRepo>().saveLoreEntry(
                                  e.copyWith(enabled: v),
                                );
                                if (mounted) await _load();
                              },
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

class _LoreEntryDialog extends StatefulWidget {
  const _LoreEntryDialog({
    required this.lorebookId,
    required this.nextUid,
    required this.entry,
    required this.repo,
  });

  final String lorebookId;
  final int nextUid;
  final StLoreEntry? entry;
  final TavernRepo repo;

  @override
  State<_LoreEntryDialog> createState() => _LoreEntryDialogState();
}

class _LoreEntryDialogState extends State<_LoreEntryDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.entry?.name ?? '',
  );
  late final TextEditingController _keys = TextEditingController(
    text: widget.entry?.keys.join(', ') ?? '',
  );
  late final TextEditingController _secKeys = TextEditingController(
    text: widget.entry?.secondaryKeys.join(', ') ?? '',
  );
  late final TextEditingController _content = TextEditingController(
    text: widget.entry?.content ?? '',
  );
  late final TextEditingController _order = TextEditingController(
    text: '${widget.entry?.insertionOrder ?? 100}',
  );
  late final TextEditingController _depth = TextEditingController(
    text: '${widget.entry?.depth ?? 4}',
  );
  late final TextEditingController _prob = TextEditingController(
    text: '${widget.entry?.probability ?? 100}',
  );
  late final TextEditingController _sticky = TextEditingController(
    text: '${widget.entry?.sticky ?? 0}',
  );
  late bool _constant = widget.entry?.constant ?? false;
  late bool _useRegex = widget.entry?.useRegex ?? false;
  late StLorePosition _position =
      widget.entry?.position ?? StLorePosition.beforeChar;
  late StSelectiveLogic _logic =
      widget.entry?.selectiveLogic ?? StSelectiveLogic.andAny;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_lore_entry:${widget.lorebookId}:${widget.entry?.id ?? 'new'}',
      fields: {
        'name': _name,
        'keys': _keys,
        'secKeys': _secKeys,
        'content': _content,
        'order': _order,
        'depth': _depth,
        'prob': _prob,
        'sticky': _sticky,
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
    _keys.dispose();
    _secKeys.dispose();
    _content.dispose();
    _order.dispose();
    _depth.dispose();
    _prob.dispose();
    _sticky.dispose();
    super.dispose();
  }

  List<String> _splitKeys(String raw) => raw
      .split(RegExp(r'[,，\n]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);

  Future<void> _save() async {
    final next = StLoreEntry(
      id: widget.entry?.id ?? newId('wie'),
      lorebookId: widget.lorebookId,
      uid: widget.entry?.uid ?? widget.nextUid,
      name: _name.text.trim(),
      keys: _splitKeys(_keys.text),
      secondaryKeys: _splitKeys(_secKeys.text),
      selective: true,
      selectiveLogic: _logic,
      content: _content.text.trim(),
      constant: _constant,
      enabled: widget.entry?.enabled ?? true,
      useRegex: _useRegex,
      probability: (int.tryParse(_prob.text.trim()) ?? 100).clamp(0, 100),
      position: _position,
      depth: (int.tryParse(_depth.text.trim()) ?? 4).clamp(0, 999),
      insertionOrder: int.tryParse(_order.text.trim()) ?? 100,
      sticky: (int.tryParse(_sticky.text.trim()) ?? 0).clamp(0, 99),
    );
    await widget.repo.saveLoreEntry(next);
    _draft.clearAndDetach();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.entry == null ? '新增世界书条目' : '编辑条目',
      hasFields: true,
      actions: [
        if (widget.entry != null)
          TextButton(
            onPressed: () async {
              await widget.repo.deleteLoreEntry(widget.entry!.id);
              _draft.clearAndDetach();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: () {
            _draft.clearAndDetach();
            Navigator.of(context).pop();
          },
          child: const Text('取消'),
        ),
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
              decoration: const InputDecoration(hintText: '条目备注名'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _keys,
              decoration: const InputDecoration(
                hintText: '主关键词（逗号分隔，支持 /regex/i）',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _secKeys,
              decoration: const InputDecoration(hintText: '次关键词（可选，逗号分隔）'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _content,
              minLines: 3,
              maxLines: 7,
              decoration: const InputDecoration(hintText: '注入正文（支持宏）'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _order,
                    decoration: const InputDecoration(hintText: '权重 (100)'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _prob,
                    decoration: const InputDecoration(hintText: '概率% (100)'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _sticky,
                    decoration: const InputDecoration(hintText: '黏性轮数 (0)'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '位置：${_position.label}',
                    style: AppTextStyle.caption1.of(context),
                  ),
                ),
                FrostedTapSurface(
                  pill: true,
                  fill: context.cardFill,
                  onPressed: () async {
                    final picked = await showFrostedChoices<StLorePosition>(
                      context,
                      title: '注入位置',
                      choices: [
                        for (final pos in StLorePosition.values)
                          FrostedChoice(
                            value: pos,
                            label: pos.label,
                            selected: pos == _position,
                          ),
                      ],
                    );
                    if (picked != null) setState(() => _position = picked);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text('切换', style: AppTextStyle.caption2.of(context)),
                  ),
                ),
              ],
            ),
            if (_position == StLorePosition.atDepth) ...[
              const SizedBox(height: 6),
              TextField(
                controller: _depth,
                decoration: const InputDecoration(hintText: '注入深度 @D（默认 4）'),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '次词逻辑：${_logic.label}',
                    style: AppTextStyle.caption1.of(context),
                  ),
                ),
                FrostedTapSurface(
                  pill: true,
                  fill: context.cardFill,
                  onPressed: () async {
                    final picked = await showFrostedChoices<StSelectiveLogic>(
                      context,
                      title: '次关键词逻辑',
                      choices: [
                        for (final l in StSelectiveLogic.values)
                          FrostedChoice(
                            value: l,
                            label: l.label,
                            selected: l == _logic,
                          ),
                      ],
                    );
                    if (picked != null) setState(() => _logic = picked);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text('切换', style: AppTextStyle.caption2.of(context)),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '常驻蓝灯（每轮必带）',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                Switch(
                  value: _constant,
                  onChanged: (v) => setState(() => _constant = v),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '关键词启用正则匹配',
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
                Switch(
                  value: _useRegex,
                  onChanged: (v) => setState(() => _useRegex = v),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================== 正则脚本管理

class TavernRegexPage extends StatefulWidget {
  const TavernRegexPage({super.key, this.characterId = ''});

  /// 空串 = 全局正则；非空 = 某角色专属正则。
  final String characterId;

  @override
  State<TavernRegexPage> createState() => _TavernRegexPageState();
}

class _TavernRegexPageState extends State<TavernRegexPage> {
  List<StRegexScript> _scripts = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await context.read<TavernRepo>().regexScripts(
      characterId: widget.characterId,
    );
    if (!mounted) return;
    setState(() {
      _scripts = list;
      _loading = false;
    });
  }

  Future<void> _import() async {
    final picked = await _pickFileBytes(context, const ['json']);
    if (picked == null || !mounted) return;
    try {
      final raw = utf8.decode(picked.bytes, allowMalformed: true);
      final added = await context.read<TavernRepo>().importRegexJson(
        raw,
        scope: widget.characterId.isEmpty
            ? StRegexScope.global
            : StRegexScope.character,
        characterId: widget.characterId,
      );
      if (!mounted) return;
      await _load();
      if (mounted) showFrostedToast(context, '已导入 ${added.length} 条正则脚本');
    } on Object catch (err) {
      if (mounted) {
        showFrostedToast(context, cleanError(err), level: BannerLevel.error);
      }
    }
  }

  Future<void> _exportAll() async {
    if (_scripts.isEmpty) {
      showFrostedToast(context, '还没有正则脚本');
      return;
    }
    final json = const JsonEncoder.withIndent(
      '  ',
    ).convert([for (final s in _scripts) StCodecs.encodeRegexJson(s)]);
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出正则脚本 JSON',
      fileName: 'fotext-regex.json',
      bytes: Uint8List.fromList(utf8.encode(json)),
    );
    if (!mounted) return;
    showFrostedToast(context, path == null ? '已取消' : '已导出：$path');
  }

  Future<void> _edit([StRegexScript? script]) async {
    await showFloatingDialog<void>(
      context: context,
      child: _RegexEditorDialog(
        script: script,
        characterId: widget.characterId,
        sortIndex: _scripts.length,
        repo: context.read<TavernRepo>(),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: widget.characterId.isEmpty ? '全局正则脚本' : '角色专属正则',
      actions: [
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.share, size: 20),
          onPressed: _exportAll,
          tooltip: '导出 JSON',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.download, size: 21),
          onPressed: _import,
          tooltip: '导入 ST 正则 JSON',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.add, size: 22),
          onPressed: () => _edit(),
          tooltip: '新建正则',
        ),
      ],
      body: _loading
          ? const FrostedLoading()
          : _scripts.isEmpty
          ? FrostedEmpty(
              title: '还没有正则脚本',
              message:
                  '兼容 SillyTavern Regex JSON：支持仅改展示 (markdownOnly)、'
                  '仅改提示词 (promptOnly) 与深度过滤 (minDepth/maxDepth)。',
              icon: FotextGlyphs.regex,
              action: FilledButton(
                onPressed: _import,
                child: const Text('导入正则 JSON'),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context),
              ),
              itemCount: _scripts.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final s = _scripts[index];
                final modeTag = s.markdownOnly
                    ? '仅展示'
                    : s.promptOnly
                    ? '仅提示词'
                    : '落盘修改';
                return FrostedCard(
                  onPressed: () => _edit(s),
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
                                    s.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                ),
                                FrostedTag(
                                  label: modeTag,
                                  color: context.accent,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              s.findRegex,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(
                                    fontFamily: 'monospace',
                                    color: context.inkSecondary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: !s.disabled,
                        onChanged: (v) async {
                          await context.read<TavernRepo>().saveRegexScript(
                            s.copyWith(disabled: !v),
                          );
                          if (mounted) await _load();
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _RegexEditorDialog extends StatefulWidget {
  const _RegexEditorDialog({
    required this.script,
    required this.characterId,
    required this.sortIndex,
    required this.repo,
  });

  final StRegexScript? script;
  final String characterId;
  final int sortIndex;
  final TavernRepo repo;

  @override
  State<_RegexEditorDialog> createState() => _RegexEditorDialogState();
}

class _RegexEditorDialogState extends State<_RegexEditorDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.script?.name ?? '',
  );
  late final TextEditingController _find = TextEditingController(
    text: widget.script?.findRegex ?? '',
  );
  late final TextEditingController _replace = TextEditingController(
    text: widget.script?.replaceString ?? '',
  );
  late final TextEditingController _minDepth = TextEditingController(
    text: widget.script?.minDepth?.toString() ?? '',
  );
  late final TextEditingController _maxDepth = TextEditingController(
    text: widget.script?.maxDepth?.toString() ?? '',
  );
  late final TextEditingController _sample = TextEditingController();
  late bool _markdownOnly = widget.script?.markdownOnly ?? false;
  late bool _promptOnly = widget.script?.promptOnly ?? false;
  late bool _onUser =
      widget.script?.placement.contains(StRegexScript.placementUserInput) ??
      false;
  late bool _onAi =
      widget.script?.placement.contains(StRegexScript.placementAiOutput) ?? true;
  late bool _onWi =
      widget.script?.placement.contains(StRegexScript.placementWorldInfo) ??
      false;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_regex:${widget.characterId}:${widget.script?.id ?? 'new'}',
      fields: {
        'name': _name,
        'find': _find,
        'replace': _replace,
        'minDepth': _minDepth,
        'maxDepth': _maxDepth,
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
    _find.dispose();
    _replace.dispose();
    _minDepth.dispose();
    _maxDepth.dispose();
    _sample.dispose();
    super.dispose();
  }

  StRegexScript _buildDraft() => StRegexScript(
    id: widget.script?.id ?? newId('rx'),
    name: _name.text.trim().isEmpty ? '未命名正则' : _name.text.trim(),
    scope: widget.characterId.isEmpty
        ? StRegexScope.global
        : StRegexScope.character,
    characterId: widget.characterId,
    findRegex: _find.text,
    replaceString: _replace.text,
    placement: [
      if (_onUser) StRegexScript.placementUserInput,
      if (_onAi) StRegexScript.placementAiOutput,
      if (_onWi) StRegexScript.placementWorldInfo,
    ],
    disabled: widget.script?.disabled ?? false,
    markdownOnly: _markdownOnly,
    promptOnly: _promptOnly,
    minDepth: int.tryParse(_minDepth.text.trim()),
    maxDepth: int.tryParse(_maxDepth.text.trim()),
    sortIndex: widget.script?.sortIndex ?? widget.sortIndex,
  );

  Future<void> _save() async {
    await widget.repo.saveRegexScript(_buildDraft());
    _draft.clearAndDetach();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _sample.text.isEmpty
        ? ''
        : RegexPipeline.apply(
            _sample.text,
            [_buildDraft().copyWith(disabled: false, markdownOnly: false, promptOnly: false, placement: const [2])],
            placement: 2,
            mode: RegexRunMode.storage,
          );

    return AlertDialog(
      title: widget.script == null ? '新建正则脚本' : '编辑正则脚本',
      hasFields: true,
      actions: [
        if (widget.script != null)
          TextButton(
            onPressed: () async {
              await widget.repo.deleteRegexScript(widget.script!.id);
              _draft.clearAndDetach();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: () {
            _draft.clearAndDetach();
            Navigator.of(context).pop();
          },
          child: const Text('取消'),
        ),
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
              decoration: const InputDecoration(hintText: '脚本名'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _find,
              decoration: const InputDecoration(
                hintText: '匹配正则（如 /<status>[\\s\\S]*?<\\/status>/g）',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _replace,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: '替换为（支持 \$1 / {{match}}，留空即删除）',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _minDepth,
                    decoration: const InputDecoration(hintText: '最小深度'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _maxDepth,
                    decoration: const InputDecoration(hintText: '最大深度'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '仅影响展示 (markdownOnly)',
                    style: AppTextStyle.caption1.of(context),
                  ),
                ),
                Switch(
                  value: _markdownOnly,
                  onChanged: (v) => setState(() {
                    _markdownOnly = v;
                    if (v) _promptOnly = false;
                  }),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '仅影响发往 AI (promptOnly)',
                    style: AppTextStyle.caption1.of(context),
                  ),
                ),
                Switch(
                  value: _promptOnly,
                  onChanged: (v) => setState(() {
                    _promptOnly = v;
                    if (v) _markdownOnly = false;
                  }),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text('作用对象：', style: AppTextStyle.caption1.of(context)),
                ),
                _toggleChip(context, 'AI回复', _onAi, (v) => setState(() => _onAi = v)),
                const SizedBox(width: 6),
                _toggleChip(context, '用户输入', _onUser, (v) => setState(() => _onUser = v)),
                const SizedBox(width: 6),
                _toggleChip(context, '世界书', _onWi, (v) => setState(() => _onWi = v)),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sample,
              decoration: const InputDecoration(hintText: '实时测试文本（可选）'),
              onChanged: (_) => setState(() {}),
            ),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '结果：$preview',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.accent),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _toggleChip(
    BuildContext context,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) => FrostedTapSurface(
    pill: true,
    fill: value
        ? context.accent.withValues(alpha: 0.16)
        : context.cardFill,
    onPressed: () => onChanged(!value),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(color: value ? context.accent : context.inkSecondary),
      ),
    ),
  );
}

// =============================================================== 群聊房间编辑器

class TavernGroupEditorPage extends StatefulWidget {
  const TavernGroupEditorPage({super.key, this.group});

  final StGroup? group;

  @override
  State<TavernGroupEditorPage> createState() => _TavernGroupEditorPageState();
}

class _TavernGroupEditorPageState extends State<TavernGroupEditorPage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.group?.name ?? '',
  );
  late final TextEditingController _desc = TextEditingController(
    text: widget.group?.description ?? '',
  );
  List<StCharacter> _allChars = const [];
  late final List<String> _memberIds = List<String>.of(
    widget.group?.memberIds ?? const [],
  );
  late final List<String> _disabledIds = List<String>.of(
    widget.group?.disabledMemberIds ?? const [],
  );
  late StGroupStrategy _strategy =
      widget.group?.strategy ?? StGroupStrategy.natural;
  late bool _allowSelf = widget.group?.allowSelfResponse ?? false;
  bool _loading = true;
  late final FormDraftBinding _draft;

  @override
  void initState() {
    super.initState();
    _draft = FormDraftBinding(
      store: draftStoreOf(context),
      key: 'st_group:${widget.group?.id ?? 'new'}',
      fields: {'name': _name, 'desc': _desc},
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    _load();
  }

  @override
  void dispose() {
    _draft.dispose();
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final chars = await context.read<TavernRepo>().characters();
    if (!mounted) return;
    setState(() {
      _allChars = chars;
      _loading = false;
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showFrostedToast(context, '请先给群聊起个名字');
      return;
    }
    if (_memberIds.length < 2) {
      showFrostedToast(context, '群聊至少选择 2 名角色');
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final group = StGroup(
      id: widget.group?.id ?? newId('grp'),
      name: name,
      description: _desc.text.trim(),
      memberIds: _memberIds,
      disabledMemberIds: _disabledIds,
      strategy: _strategy,
      allowSelfResponse: _allowSelf,
      linkedLorebookIds: widget.group?.linkedLorebookIds ?? const [],
      createdAt: widget.group?.createdAt ?? now,
      updatedAt: now,
    );
    await context.read<TavernRepo>().saveGroup(group);
    _draft.clearAndDetach();
    if (!mounted) return;
    Navigator.of(context).pop(group);
  }

  @override
  Widget build(BuildContext context) {
    return FrostedPage(
      title: widget.group == null ? '新建多角色群聊' : '编辑群聊',
      actions: [
        if (widget.group != null)
          IconButton(
            icon: const GlyphIcon(FrostedGlyphs.delete, size: 20),
            onPressed: () async {
              final repo = context.read<TavernRepo>();
              final navigator = Navigator.of(context);
              final ok = await showFrostedConfirm(
                context,
                title: '删除群聊「${widget.group!.name}」？',
                destructive: true,
                confirmText: '删除',
              );
              if (ok != true || !mounted) return;
              await repo.deleteGroup(widget.group!.id);
              _draft.clearAndDetach();
              if (mounted) navigator.pop();
            },
            tooltip: '删除群聊',
          ),
        TextButton(onPressed: _save, child: const Text('保存')),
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
                    children: [
                      TextField(
                        controller: _name,
                        decoration: const InputDecoration(hintText: '群聊剧场名称'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _desc,
                        minLines: 2,
                        maxLines: 4,
                        decoration: const InputDecoration(hintText: '群聊背景简介（可选）'),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '发言策略：${_strategy.label}',
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ),
                          FrostedTapSurface(
                            pill: true,
                            fill: context.cardFill,
                            onPressed: () async {
                              final picked =
                                  await showFrostedChoices<StGroupStrategy>(
                                    context,
                                    title: '群聊发言调度策略',
                                    choices: [
                                      for (final s in StGroupStrategy.values)
                                        FrostedChoice(
                                          value: s,
                                          label: s.label,
                                          selected: s == _strategy,
                                        ),
                                    ],
                                  );
                              if (picked != null) {
                                setState(() => _strategy = picked);
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Text(
                                '切换',
                                style: AppTextStyle.caption1.of(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '允许同一角色连续发言',
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ),
                          Switch(
                            value: _allowSelf,
                            onChanged: (v) => setState(() => _allowSelf = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                FrostedSectionTitle('选择群成员 (已选 ${_memberIds.length})'),
                if (_allChars.isEmpty)
                  const FrostedEmpty(
                    title: '还没有角色卡',
                    message: '先在酒馆导入或新建至少 2 张角色卡，就能组建群聊剧场。',
                    icon: FotextGlyphs.tavern,
                  )
                else
                  for (final c in _allChars)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FrostedCard(
                        fill: _memberIds.contains(c.id)
                            ? context.accent.withValues(alpha: 0.1)
                            : null,
                        onPressed: () {
                          setState(() {
                            if (_memberIds.contains(c.id)) {
                              _memberIds.remove(c.id);
                              _disabledIds.remove(c.id);
                            } else {
                              _memberIds.add(c.id);
                            }
                          });
                        },
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            TavernAvatar(
                              name: c.name,
                              imagePath: c.avatarPath,
                              size: 40,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.name,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                  if (c.personality.isNotEmpty)
                                    Text(
                                      c.personality,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.caption2
                                          .of(context)
                                          .copyWith(color: context.inkSecondary),
                                    ),
                                ],
                              ),
                            ),
                            if (_memberIds.contains(c.id))
                              GlyphIcon(
                                Glyphs.check,
                                size: 18,
                                color: context.accent,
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
