import 'dart:async';

import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/chapter_ai_helper.dart';
import '../../core/llm/llm_client.dart';
import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 弹出「AI 生成章节标题」面板：自动基于本章正文/梗概/细纲生成 5 个候选标题，
/// 支持风格偏好、一键保留「第X章」编号前缀、轻点直接采用或微调保存。
Future<String?> showAiTitleSheet(
  BuildContext context, {
  required Book book,
  required Chapter chapter,
  String previousChapterSummary = '',
}) {
  return showFormSheet<String>(
    context: context,
    builder: (_) => _AiTitleSheet(
      book: book,
      chapter: chapter,
      previousChapterSummary: previousChapterSummary,
    ),
  );
}

/// 弹出「章节梗概」管理面板：支持手动编辑、字数限定、一键「AI 总结并写入」，
/// 写入后自动进入剧情记忆链，并可顺手进入「写下一章」。
Future<Chapter?> showChapterSynopsisSheet(
  BuildContext context, {
  required Book book,
  required Chapter chapter,
  String previousChapterSummary = '',
  bool autoSummarize = false,
  ValueChanged<Chapter>? onSaved,
  VoidCallback? onContinueNextChapter,
}) {
  return showFormSheet<Chapter>(
    context: context,
    builder: (_) => _ChapterSynopsisSheet(
      book: book,
      chapter: chapter,
      previousChapterSummary: previousChapterSummary,
      autoSummarize: autoSummarize,
      onSaved: onSaved,
      onContinueNextChapter: onContinueNextChapter,
    ),
  );
}

// ------------------------------------------------------------ AI 生成章节标题

class _AiTitleSheet extends StatefulWidget {
  const _AiTitleSheet({
    required this.book,
    required this.chapter,
    required this.previousChapterSummary,
  });

  final Book book;
  final Chapter chapter;
  final String previousChapterSummary;

  @override
  State<_AiTitleSheet> createState() => _AiTitleSheetState();
}

class _AiTitleSheetState extends State<_AiTitleSheet> {
  static const _stylePresets = <String>[
    '凝练四字',
    '悬疑钩子',
    '古风雅致',
    '直白网文',
    '意象留白',
  ];

  final TextEditingController _styleCtrl = TextEditingController();
  final TextEditingController _customCtrl = TextEditingController();
  late final String _prefix = extractChapterNumberPrefix(widget.chapter.title);
  late bool _keepPrefix = _prefix.isNotEmpty;

  LlmCancelToken? _cancel;
  bool _busy = false;
  String _streamingPreview = '';
  List<String> _candidates = const [];
  String _error = '';
  String _warning = '';
  bool _editingCustom = false;

  bool get _hasSource =>
      widget.chapter.content.trim().isNotEmpty ||
      widget.chapter.summary.trim().isNotEmpty ||
      widget.chapter.outline.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _customCtrl.text = widget.chapter.title;
    if (_hasSource) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_generate());
      });
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _styleCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    if (_busy) return;
    if (!_hasSource && _styleCtrl.text.trim().isEmpty) {
      setState(() {
        _error = '本章尚无正文、梗概或细纲；可在上方输入一句话剧情想法后再点生成。';
      });
      return;
    }

    final llm = context.read<LlmClient>();
    final settings = context.read<FotextSettings>();
    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;

    setState(() {
      _busy = true;
      _error = '';
      _warning = '';
      _streamingPreview = '';
    });

    final prompt = buildChapterTitleRequest(
      book: widget.book,
      chapter: widget.chapter,
      previousChapterSummary: widget.previousChapterSummary,
      styleHint: _styleCtrl.text.trim(),
    );

    final result = await runChapterUtilityStream(
      llm: llm,
      settings: settings,
      system: prompt.system,
      userMessage: prompt.userMessage,
      temperature: 0.8,
      cancelToken: cancel,
      onDelta: (body, _) {
        if (!mounted || cancel.isCancelled) return;
        setState(() {
          _streamingPreview = body;
        });
      },
    );

    if (!mounted) return;
    final parsed = parseTitleCandidates(result.text);
    setState(() {
      _busy = false;
      _error = result.error;
      _warning = result.warning;
      if (parsed.isNotEmpty) {
        _candidates = parsed;
      } else if (result.error.isEmpty && !cancel.isCancelled) {
        _error = '模型未返回可用的候选标题，可调整风格偏好后再试一次。';
      }
    });
  }

  void _stop() {
    _cancel?.cancel();
    if (mounted) setState(() => _busy = false);
  }

  String _displayTitle(String rawCandidate) =>
      formatChapterTitle(rawCandidate, prefix: _keepPrefix ? _prefix : '');

  void _pick(String title) {
    final clean = title.trim();
    if (clean.isEmpty) return;
    Navigator.of(context).pop(clean);
  }

  void _editCandidate(String title) {
    setState(() {
      _editingCustom = true;
      _customCtrl.text = title;
      _customCtrl.selection = TextSelection.collapsed(offset: title.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 580),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlyphIcon(FotextGlyphs.spark, size: 19, color: context.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'AI 生成章节标题',
                          style: AppTextStyle.headline.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                        Text(
                          '当前：${widget.chapter.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        ),
                      ],
                    ),
                  ),
                  if (_busy)
                    FrostedTapSurface(
                      pill: true,
                      fill: context.scheme.error.withValues(alpha: 0.14),
                      onPressed: _stop,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        child: Text(
                          '停止',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.scheme.error,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    )
                  else
                    FilledButton(
                      onPressed: _generate,
                      child: Text(_candidates.isEmpty ? '生成标题' : '换一批'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _styleCtrl,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_generate()),
                decoration: InputDecoration(
                  hintText: _hasSource
                      ? '风格偏好（可选），例如：四字古风、带悬疑感、突出主角…'
                      : '本章尚无正文，先写一句本章剧情想法，AI 帮你起标题…',
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final preset in _stylePresets)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FrostedTapSurface(
                          pill: true,
                          fill: _styleCtrl.text.trim() == preset
                              ? context.accent.withValues(alpha: 0.16)
                              : context.scheme.surfaceContainerHighest
                                    .withValues(alpha: 0.55),
                          onPressed: () {
                            setState(() => _styleCtrl.text = preset);
                            unawaited(_generate());
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              preset,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(
                                    color: _styleCtrl.text.trim() == preset
                                        ? context.accent
                                        : context.inkSecondary,
                                    fontWeight: _styleCtrl.text.trim() == preset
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
              if (_prefix.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '自动保留编号前缀「$_prefix」',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ),
                    Switch(
                      value: _keepPrefix,
                      onChanged: (v) => setState(() => _keepPrefix = v),
                    ),
                  ],
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                _SheetAlert(message: _error, isError: true),
              ],
              if (_warning.isNotEmpty) ...[
                const SizedBox(height: 8),
                _SheetAlert(message: _warning, isError: false),
              ],
              const SizedBox(height: 10),
              if (_busy)
                FrostedCard(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const ActivityIndicator(size: 13),
                          const SizedBox(width: 8),
                          Text(
                            '正在结合本章内容构思标题…',
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: context.inkSecondary),
                          ),
                        ],
                      ),
                      if (_streamingPreview.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          _streamingPreview.trim(),
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                color: context.inkSecondary,
                                height: 1.55,
                              ),
                        ),
                      ],
                    ],
                  ),
                )
              else if (_candidates.isNotEmpty) ...[
                Text(
                  '点击任意候选标题立即应用（点右侧笔形可微调）',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkTertiary),
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < _candidates.length; i++) ...[
                  Builder(
                    builder: (context) {
                      final formatted = _displayTitle(_candidates[i]);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: FrostedCard(
                          onPressed: () => _pick(formatted),
                          padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
                          child: Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                alignment: Alignment.center,
                                decoration: ShapeDecoration(
                                  color: context.accent.withValues(alpha: 0.14),
                                  shape: AppShape.all(
                                    context.corner(AppCorner.full),
                                  ),
                                ),
                                child: Text(
                                  '${i + 1}',
                                  style: AppTextStyle.caption2
                                      .of(context)
                                      .copyWith(
                                        color: context.accent,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  formatted,
                                  style: AppTextStyle.subheadline.of(
                                    context,
                                    emphasized: true,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: GlyphIcon(
                                  FrostedGlyphs.edit,
                                  size: 16,
                                  color: context.inkTertiary,
                                ),
                                onPressed: () => _editCandidate(formatted),
                                tooltip: '微调此标题',
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ] else if (!_hasSource)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '提示：这一章还没有正文或梗概。在上方输入一句大致情节后点「生成标题」，AI 也能先帮你起名。',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.inkTertiary, height: 1.5),
                  ),
                ),
              if (_editingCustom) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customCtrl,
                        autofocus: true,
                        textInputAction: TextInputAction.done,
                        onSubmitted: _pick,
                        decoration: const InputDecoration(hintText: '微调最终章节标题'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => _pick(_customCtrl.text),
                      child: const Text('采用'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ 章节梗概与 AI 总结

class _ChapterSynopsisSheet extends StatefulWidget {
  const _ChapterSynopsisSheet({
    required this.book,
    required this.chapter,
    required this.previousChapterSummary,
    required this.autoSummarize,
    this.onSaved,
    this.onContinueNextChapter,
  });

  final Book book;
  final Chapter chapter;
  final String previousChapterSummary;
  final bool autoSummarize;
  final ValueChanged<Chapter>? onSaved;
  final VoidCallback? onContinueNextChapter;

  @override
  State<_ChapterSynopsisSheet> createState() => _ChapterSynopsisSheetState();
}

class _ChapterSynopsisSheetState extends State<_ChapterSynopsisSheet> {
  static const _wordPresets = <int>[0, 150, 250, 400, 600];

  late final TextEditingController _summaryCtrl = TextEditingController(
    text: widget.chapter.summary,
  );
  final TextEditingController _hintCtrl = TextEditingController();

  late Chapter _latestChapter = widget.chapter;
  LlmCancelToken? _cancel;
  int _targetWords = 250;
  bool _busy = false;
  bool _autoSaved = false;
  String _error = '';
  String _warning = '';

  @override
  void initState() {
    super.initState();
    _summaryCtrl.addListener(_onTextChanged);
    if (widget.autoSummarize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_summarizeAndSave());
      });
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _summaryCtrl
      ..removeListener(_onTextChanged)
      ..dispose();
    _hintCtrl.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  Future<Chapter> _persistSummary(String raw) async {
    final repo = context.read<BookRepo>();
    final updated = _latestChapter.copyWith(summary: raw.trim());
    await repo.saveChapterMeta(updated);
    _latestChapter = updated;
    widget.onSaved?.call(updated);
    return updated;
  }

  Future<void> _summarizeAndSave() async {
    if (_busy) return;
    if (widget.chapter.content.trim().isEmpty &&
        widget.chapter.outline.trim().isEmpty) {
      setState(() {
        _error = '这一章还没有正文或细纲，先写一点正文再来让 AI 总结梗概吧。';
      });
      return;
    }

    final llm = context.read<LlmClient>();
    final settings = context.read<FotextSettings>();
    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;

    setState(() {
      _busy = true;
      _autoSaved = false;
      _error = '';
      _warning = '';
    });

    final prompt = buildChapterSummaryRequest(
      book: widget.book,
      chapter: widget.chapter,
      previousChapterSummary: widget.previousChapterSummary,
      requirement: _hintCtrl.text.trim(),
      targetWords: _targetWords,
    );

    final result = await runChapterUtilityStream(
      llm: llm,
      settings: settings,
      system: prompt.system,
      userMessage: prompt.userMessage,
      temperature: 0.45,
      cancelToken: cancel,
      onDelta: (body, _) {
        if (!mounted || cancel.isCancelled) return;
        _summaryCtrl.value = TextEditingValue(
          text: body,
          selection: TextSelection.collapsed(offset: body.length),
        );
      },
    );

    if (!mounted) return;
    if (result.error.isEmpty &&
        !cancel.isCancelled &&
        result.text.trim().isNotEmpty) {
      _summaryCtrl.value = TextEditingValue(
        text: result.text.trim(),
        selection: TextSelection.collapsed(offset: result.text.trim().length),
      );
      await _persistSummary(result.text.trim());
      if (!mounted) return;
      setState(() {
        _busy = false;
        _autoSaved = true;
        _error = '';
        _warning = result.warning;
      });
      showFrostedToast(context, '已 AI 总结并写入本章梗概');
      return;
    }

    setState(() {
      _busy = false;
      _error = result.error.isNotEmpty
          ? result.error
          : (cancel.isCancelled ? '' : '模型未返回梗概正文，请重试或检查模型配置');
      _warning = result.warning;
    });
  }

  void _stop() {
    _cancel?.cancel();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _saveAndClose() async {
    final saved = await _persistSummary(_summaryCtrl.text);
    if (!mounted) return;
    Navigator.of(context).pop(saved);
  }

  Future<void> _saveAndNext() async {
    final saved = await _persistSummary(_summaryCtrl.text);
    if (!mounted) return;
    Navigator.of(context).pop(saved);
    widget.onContinueNextChapter?.call();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final words = countWords(_summaryCtrl.text);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 600),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlyphIcon(FotextGlyphs.lore, size: 19, color: context.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '章节梗概',
                              style: AppTextStyle.headline.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                            const SizedBox(width: 6),
                            FrostedTag(
                              label: '$words 字',
                              color: context.inkSecondary,
                            ),
                            if (_autoSaved) ...[
                              const SizedBox(width: 6),
                              FrostedTag(
                                label: '✓ 已自动写入',
                                color: context.accent,
                              ),
                            ],
                          ],
                        ),
                        Text(
                          widget.chapter.title,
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
                    onPressed: _busy ? null : _saveAndClose,
                    child: const Text('保存'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '写入后自动加入全书剧情记忆链，新建或续写下一章时自动带入 AI 上下文。',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkSecondary, height: 1.4),
              ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 8),
                _SheetAlert(message: _error, isError: true),
              ],
              if (_warning.isNotEmpty) ...[
                const SizedBox(height: 8),
                _SheetAlert(message: _warning, isError: false),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _summaryCtrl,
                readOnly: _busy,
                minLines: 4,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: ParagraphStyleScope.of(context).bodyStyle(context),
                decoration: const InputDecoration(
                  hintText: '这里存放本章梗概：发生了什么、人物状态如何变化、章末停在哪、留了什么伏笔…',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _hintCtrl,
                enabled: !_busy,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'AI 总结重点（可选）：例如重点保留某条伏笔或角色伤势…',
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final preset in _wordPresets)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FrostedTapSurface(
                          pill: true,
                          fill: _targetWords == preset
                              ? context.accent.withValues(alpha: 0.16)
                              : context.scheme.surfaceContainerHighest
                                    .withValues(alpha: 0.55),
                          onPressed: _busy
                              ? null
                              : () => setState(() => _targetWords = preset),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              preset == 0 ? '字数不限' : '约 $preset 字',
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(
                                    color: _targetWords == preset
                                        ? context.accent
                                        : context.inkSecondary,
                                    fontWeight: _targetWords == preset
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
              Row(
                children: [
                  Expanded(
                    child: FrostedTapSurface(
                      pill: true,
                      fill: _busy
                          ? context.scheme.error.withValues(alpha: 0.14)
                          : context.accent.withValues(alpha: 0.15),
                      onPressed: _busy ? _stop : _summarizeAndSave,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_busy) ...[
                              const ActivityIndicator(size: 13),
                              const SizedBox(width: 6),
                              Text(
                                '停止总结',
                                style: AppTextStyle.subheadline
                                    .of(context)
                                    .copyWith(
                                      color: context.scheme.error,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ] else ...[
                              GlyphIcon(
                                FotextGlyphs.ai,
                                size: 15,
                                color: context.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'AI 总结并写入',
                                style: AppTextStyle.subheadline
                                    .of(context)
                                    .copyWith(
                                      color: context.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (widget.onContinueNextChapter != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FrostedTapSurface(
                        pill: true,
                        fill: context.cardFill,
                        onPressed: _busy ? null : _saveAndNext,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '写下一章',
                                style: AppTextStyle.subheadline.of(
                                  context,
                                  emphasized: true,
                                ),
                              ),
                              const SizedBox(width: 3),
                              GlyphIcon(
                                Glyphs.chevronForward,
                                size: 15,
                                color: context.inkSecondary,
                              ),
                            ],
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
      ),
    );
  }
}

class _SheetAlert extends StatelessWidget {
  const _SheetAlert({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? context.scheme.error : context.scheme.tertiary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: ShapeDecoration(
        color: color.withValues(alpha: 0.12),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
          side: BorderSide(color: color.withValues(alpha: 0.35), width: 0.8),
        ),
      ),
      child: Text(
        message,
        style: AppTextStyle.caption1
            .of(context)
            .copyWith(color: color, height: 1.45),
      ),
    );
  }
}
