import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/chapter_ai_helper.dart';
import '../../core/context_packer.dart';
import '../../core/llm/llm_client.dart';
import '../../core/llm/provider_models.dart';
import '../../core/novel_format.dart';
import '../../data/book_repo.dart';
import '../../data/draft_store.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/store.dart';
import '../../data/tavern_repo.dart';
import '../ai_controller.dart';
import '../book_chat_controller.dart';
import '../studio_state.dart';
import '../theme.dart';
import '../widgets/ai_command_bar.dart';
import '../widgets/back_to_top_overlay.dart';
import '../widgets/book_export_sheet.dart';
import '../widgets/chapter_meta_sheets.dart';
import '../widgets/common.dart';
import '../widgets/diff_review_card.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import '../widgets/model_switch_pill.dart';
import '../widgets/studio_panels.dart';
import 'book_search_page.dart';
import 'system_prompt_page.dart';

/// 写作现场：纯 AI 写作态 ⇄ 沉浸快速翻页阅读态。
///
/// * **写作态**：去掉传统手机标点键盘栏，底部常驻纯 AI 创作栏；点任意 AI 功能弹出
///   「要求 + 字数限定」面板，按作者输入的内容与限定字数流式生成审阅卡。
/// * **阅读态**：支持左/右屏边缘一键翻页、跨章连读与悬浮快速翻页底栏（上下页、
///   本章进度速拖、上下章切换、全书目录速跳）。
class ChapterEditorPage extends StatefulWidget {
  const ChapterEditorPage({
    super.key,
    required this.bookId,
    required this.chapterId,
    this.startInReadMode = false,
    this.initialCursorOffset,
    this.initialFindQuery,
  });

  final String bookId;
  final String chapterId;
  final bool startInReadMode;
  final int? initialCursorOffset;
  final String? initialFindQuery;

  @override
  State<ChapterEditorPage> createState() => _ChapterEditorPageState();
}

class _ChapterEditorPageState extends State<ChapterEditorPage> {
  late final BookRepo _repo = context.read<BookRepo>();
  late final StudioState _studio = context.read<StudioState>();
  late final FotextSettings _settings = context.read<FotextSettings>();
  late final TextDraftStore? _drafts = draftStoreOf(context);
  late final TextEditingController _text = TextEditingController();
  late final UndoHistoryController _undo = UndoHistoryController();
  final ScrollController _readScroll = ScrollController();
  final ScrollController _writeScroll = ScrollController();
  final FocusNode _focus = FocusNode();
  final ValueNotifier<int> _words = ValueNotifier<int>(0);
  final ValueNotifier<bool> _chromeHidden = ValueNotifier<bool>(false);
  final ValueNotifier<double> _readProgress = ValueNotifier<double>(0.0);
  final Map<int, GlobalKey> _paragraphKeys = {};
  final GlobalKey _reviewCardKey = GlobalKey();

  late String _activeChapterId = widget.chapterId;
  Chapter? _chapter;
  BookWorkspace? _workspace;
  List<LoreCard> _lore = const [];
  List<StLoreEntry> _stLore = const [];
  List<Chapter> _nextChapters = const [];
  List<Chapter> _readAppended = const [];
  List<Annotation> _annotations = const [];
  List<ChapterSnapshot> _snapshots = const [];
  late final AiController _ai;
  late final BookChatController _bookChat;
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  bool _showFindBar = false;
  List<int> _findHits = const [];
  int _findIndex = 0;
  bool _appliedInitialSearch = false;
  GenerationCheckpoint? _pendingCheckpoint;
  Timer? _saveTimer;
  Timer? _snapshotTimer;
  Future<void>? _persistInFlight;
  String _lastSeenText = '';
  String _pendingContent = '';
  int _pendingCursor = 0;
  bool _disposed = false;
  bool _suppressTextListener = false;
  bool _loading = true;
  bool _dirty = false;
  bool _readMode = false;
  bool _loadingNext = false;
  bool _aiAutoScrolled = false;
  bool _wasAiStreaming = false;
  bool _autoSaveSummary = true;
  bool _summaryAutoSaved = false;
  int _baseWords = 0;
  int _anchorOffset = 0;

  @override
  void initState() {
    super.initState();
    _readMode = widget.startInReadMode;
    _ai = AiController(
      llm: context.read<LlmClient>(),
      settings: _settings,
      repo: _repo,
    )..addListener(_onAiTick);
    _bookChat = BookChatController(
      store: context.read<FotextStore>(),
      llm: context.read<LlmClient>(),
      settings: _settings,
    );
    _findCtrl.addListener(() => _recomputeFindHits(keepIndex: false));
    _text.addListener(_onTextChanged);
    _readScroll.addListener(_onReadScroll);
    _drafts?.registerFlusher(_flushAutoSave);
    unawaited(_load());
    unawaited(_bookChat.load(widget.bookId, activeChapterId: _activeChapterId));
  }

  @override
  void dispose() {
    _drafts?.unregisterFlusher(_flushAutoSave);
    _saveTimer?.cancel();
    _snapshotTimer?.cancel();
    if (_dirty) {
      _pendingContent = _text.text;
      _pendingCursor = _text.selection.baseOffset < 0
          ? (_chapter?.cursorOffset ?? 0)
          : _text.selection.baseOffset;
      unawaited(_persistNow());
    }
    _disposed = true;
    _text.removeListener(_onTextChanged);
    _readScroll.removeListener(_onReadScroll);
    _ai
      ..removeListener(_onAiTick)
      ..dispose();
    _bookChat.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _text.dispose();
    _undo.dispose();
    _readScroll.dispose();
    _writeScroll.dispose();
    _focus.dispose();
    _words.dispose();
    _chromeHidden.dispose();
    _readProgress.dispose();
    super.dispose();
  }

  void _flushAutoSave() {
    _saveTimer?.cancel();
    if (_dirty) unawaited(_persistNow());
  }

  void _onReadScroll() {
    if (!_readScroll.hasClients) return;
    final max = _readScroll.position.maxScrollExtent;
    final ratio = max <= 0 ? 0.0 : (_readScroll.offset / max).clamp(0.0, 1.0);
    if ((ratio - _readProgress.value).abs() > 0.004) {
      _readProgress.value = ratio;
    }
  }

  bool _shouldPlaceReviewAfterBody(AiSuggestion? review, bool hasBody) {
    if (review == null || !hasBody) return false;
    return review.kind == AiTaskKind.continueWriting ||
        (review.kind == AiTaskKind.custom && review.target.isEmpty);
  }

  void _scrollToReviewCard({required bool afterBody}) {
    if (!mounted || !_writeScroll.hasClients) return;
    final disabled = context.disableAnimations;
    double target = 0;
    if (afterBody) {
      final renderObject = _reviewCardKey.currentContext?.findRenderObject();
      final viewport = renderObject == null
          ? null
          : RenderAbstractViewport.maybeOf(renderObject);
      if (renderObject != null && viewport != null) {
        final cardTop = viewport.getOffsetToReveal(renderObject, 0.0).offset;
        final topMargin = pageTopInset(context) + 140;
        target = (cardTop - topMargin).clamp(
          0.0,
          _writeScroll.position.maxScrollExtent,
        );
      } else {
        target = _writeScroll.position.maxScrollExtent;
      }
    }
    if (disabled) {
      _writeScroll.jumpTo(target);
    } else {
      _writeScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onAiTick() {
    if (!mounted) return;
    final cur = _ai.current;
    final streaming = cur?.streaming ?? false;
    setState(() {});

    // 刚启动生成时自动滚到合适位置：续写模式落到前一段正文与生成框衔接处，整章/润色/总结保持置顶。
    if (cur != null && !_aiAutoScrolled) {
      _aiAutoScrolled = true;
      final afterBody = _shouldPlaceReviewAfterBody(
        cur,
        _text.text.trim().isNotEmpty,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToReviewCard(afterBody: afterBody);
      });
    } else if (cur == null) {
      _aiAutoScrolled = false;
    }

    // 流式结束瞬间触发醒目顶部提示（模型报错 / 长度截断 / 安全策略中断），
    // 若为「总结梗概」且开启了自动写入，则第一时间落盘到本章梗概字段。
    if (_wasAiStreaming && !streaming && cur != null) {
      if (cur.error.trim().isNotEmpty) {
        showFrostedToast(
          context,
          'AI 报错：${cur.error.trim()}',
          level: BannerLevel.error,
        );
      } else {
        if (cur.kind == AiTaskKind.summary &&
            _autoSaveSummary &&
            !cur.cancelled &&
            !cur.isEmpty) {
          unawaited(_autoCommitSummary(cur.text.trim()));
        }
        if (cur.abnormalWarning.trim().isNotEmpty) {
          showFrostedToast(
            context,
            cur.abnormalWarning.trim(),
            level: cur.usage.isContentBlocked
                ? BannerLevel.error
                : BannerLevel.warning,
          );
        }
      }
    }
    _wasAiStreaming = streaming;
  }

  void _updateChapterInWorkspace(Chapter updated) {
    final ws = _workspace;
    if (!mounted) return;
    setState(() {
      if (_chapter?.id == updated.id) _chapter = updated;
      if (ws != null) {
        _workspace = BookWorkspace(
          book: ws.book,
          volumes: ws.volumes,
          chapters: [
            for (final c in ws.chapters) c.id == updated.id ? updated : c,
          ],
        );
      }
    });
  }

  Future<void> _autoCommitSummary(String summaryText) async {
    final chapter = _chapter;
    if (chapter == null || summaryText.isEmpty) return;
    final saved = chapter.copyWith(summary: summaryText);
    await _repo.saveChapterMeta(saved);
    if (!mounted) return;
    _updateChapterInWorkspace(saved);
    setState(() => _summaryAutoSaved = true);
    showFrostedToast(context, '已自动总结并写入本章梗概，下一章续写时自动带入');
  }

  Future<void> _openAiTitleGenerator() async {
    final workspace = _workspace;
    final chapter = _chapter;
    if (workspace == null || chapter == null) return;
    await _persistNow();
    if (!mounted) return;
    final latest = (_chapter ?? chapter).copyWith(
      content: _text.text,
      wordCount: _words.value,
    );
    final chosen = await showAiTitleSheet(
      context,
      book: workspace.book,
      chapter: latest,
      previousChapterSummary: _prevChapter?.summary ?? '',
    );
    if (chosen == null || chosen.trim().isEmpty || !mounted) return;
    final saved = latest.copyWith(title: chosen.trim());
    await _repo.saveChapterMeta(saved);
    if (!mounted) return;
    _updateChapterInWorkspace(saved);
    showFrostedToast(context, '已采用标题：${saved.title}');
  }

  Future<void> _openChapterSynopsis({bool autoSummarize = false}) async {
    final workspace = _workspace;
    final chapter = _chapter;
    if (workspace == null || chapter == null) return;
    await _persistNow();
    if (!mounted) return;
    final latest = (_chapter ?? chapter).copyWith(
      content: _text.text,
      wordCount: _words.value,
    );
    final updated = await showChapterSynopsisSheet(
      context,
      book: workspace.book,
      chapter: latest,
      previousChapterSummary: _prevChapter?.summary ?? '',
      autoSummarize: autoSummarize,
      onSaved: _updateChapterInWorkspace,
      onContinueNextChapter: () => unawaited(_openOrCreateNextChapter()),
    );
    if (updated != null && mounted) {
      _updateChapterInWorkspace(updated);
    }
  }

  /// 切换到下一章继续写作；若当前已是最后一章，则自动新建下一章并带入上章梗概。
  Future<void> _openOrCreateNextChapter() async {
    final chapter = _chapter;
    if (chapter == null) return;
    await _persistNow();
    if (!mounted) return;

    final existingNext = _nextChapter;
    if (existingNext != null) {
      final hasPrevSummary = (_chapter?.summary.trim().isNotEmpty ?? false);
      await _jumpToChapter(existingNext, keepReadMode: false);
      if (mounted) {
        showFrostedToast(
          context,
          hasPrevSummary
              ? '已切到「${existingNext.title}」，上一章梗概已自动接入上下文'
              : '已切到下一章：${existingNext.title}',
        );
      }
      return;
    }

    final created = await _repo.createChapter(
      bookId: widget.bookId,
      volumeId: chapter.volumeId,
    );
    if (!mounted) return;
    await _jumpToChapter(created, keepReadMode: false);
    if (mounted) {
      final hasPrevSummary = chapter.summary.trim().isNotEmpty;
      showFrostedToast(
        context,
        hasPrevSummary
            ? '已新建「${created.title}」，上一章梗概已自动带入续写上下文'
            : '已新建下一章：${created.title}',
      );
    }
  }

  // ---------------------------------------------------------------- 纯 AI 协作

  ContextPack? _packFor(
    String selection,
    int start, {
    bool blankBody = false,
    String? outlineOverride,
    List<String> promptCards = const [],
    String instructionOverride = '',
  }) {
    final chapter = _chapter;
    final workspace = _workspace;
    if (chapter == null || workspace == null) return null;
    return packContext(
      PackRequest(
        book: workspace.book,
        volumes: workspace.volumes,
        chapters: workspace.chapters,
        currentChapter: chapter.copyWith(
          content: blankBody ? '' : _text.text,
          outline: outlineOverride ?? chapter.outline,
          wordCount: blankBody ? 0 : _words.value,
        ),
        lore: _lore,
        stLoreEntries: _stLore,
        cursorOffset: blankBody ? 0 : start,
        selection: selection,
        promptCardBodies: promptCards,
        instructionOverride: instructionOverride,
        options: PackOptions(
          budgetTokens: _settings.contextBudget,
          loreScanWindow: _settings.loreScanWindow,
          anchorChars: _settings.anchorChars,
          includeAnchor: _settings.useTailAnchor,
          tailAnchorParagraphs: _settings.useTailAnchor
              ? _settings.tailAnchorParagraphs
              : 0,
          anchorInUserMessage: true,
          includeOutline: true,
          systemPromptOverride: _settings.writingSystemPrompt,
        ),
      ),
    );
  }

  /// 生成正文前静默生成本章梗概；失败或空输出时弹出「重试 / 使用已有继续 / 取消」。
  /// 返回 false 表示用户选择取消本次正文生成。
  Future<bool> _ensureSilentSummaryBeforeWrite(Chapter chapter) async {
    final workspace = _workspace;
    if (workspace == null) return true;
    final hasSource =
        _text.text.trim().isNotEmpty || chapter.outline.trim().isNotEmpty;
    if (!hasSource) return true;
    final llm = context.read<LlmClient>();
    while (true) {
      if (!mounted) return false;
      showFrostedToast(context, '正在静默生成本章梗概…');
      final req = buildChapterSummaryRequest(
        book: workspace.book,
        chapter: chapter.copyWith(content: _text.text),
        previousChapterSummary: _prevChapter?.summary ?? '',
      );
      final result = await runChapterUtilityStream(
        llm: llm,
        settings: _settings,
        slot: ModelRouteSlot.summary,
        system: req.system,
        userMessage: req.userMessage,
        temperature: 0.45,
      );
      if (!mounted) return false;
      if (result.error.isEmpty && result.text.trim().isNotEmpty) {
        final updated = (_chapter ?? chapter).copyWith(
          summary: result.text.trim(),
        );
        await _repo.saveChapterMeta(updated);
        if (mounted) _updateChapterInWorkspace(updated);
        return true;
      }
      final hasExisting = chapter.summary.trim().isNotEmpty;
      final choice = await showFrostedChoices<String>(
        context,
        title: '静默生成梗概失败',
        choices: [
          FrostedChoice(
            value: 'retry',
            label: '重试生成梗概',
            subtitle: result.error.isNotEmpty ? result.error : '模型返回了空内容',
            leading: const GlyphIcon(FrostedGlyphs.refresh, size: 18),
          ),
          FrostedChoice(
            value: 'use_existing',
            label: hasExisting ? '使用已有梗概继续写正文' : '跳过梗概，直接写正文',
            subtitle: hasExisting ? chapter.summary.trim() : '不写入新梗概，按当前要求继续',
            leading: const GlyphIcon(Glyphs.chevronForward, size: 18),
          ),
          const FrostedChoice(
            value: 'cancel',
            label: '取消本次生成',
            destructive: true,
            leading: GlyphIcon(Glyphs.close, size: 18),
          ),
        ],
      );
      if (choice == 'retry') continue;
      return choice == 'use_existing';
    }
  }

  /// 从侧边共创对话一键写入当前章节正文（非空时先确认并自动拍快照）。
  Future<void> _applyChatBody(String raw) async {
    final clean = raw.trim();
    if (clean.isEmpty) return;
    final current = _text.text;
    if (current.trim().isNotEmpty) {
      final ok = await showFrostedConfirm(
        context,
        title: '覆盖写入当前章节？',
        message: '将先为当前正文存一份历史快照，再用这条 AI 回复覆盖并按排版设置缩进。',
        confirmText: '写入正文',
        destructive: true,
      );
      if (ok != true || !mounted) return;
      final chapter = _chapter;
      if (chapter != null) {
        await _repo.snapshot(
          chapter.copyWith(content: current, wordCount: countWords(current)),
          label: '共创对话写入前',
          skipIfSame: false,
        );
      }
    }
    final formatted = _settings.firstLineIndent
        ? normalizeIndent(clean)
        : clean;
    _text.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    await _persistNow();
    if (mounted) showFrostedToast(context, '已写入当前章节并自动保存');
  }

  Future<void> _applyChatSummary(String raw) async {
    final clean = raw.trim();
    final chapter = _chapter;
    if (clean.isEmpty || chapter == null) return;
    final saved = chapter.copyWith(summary: clean);
    await _repo.saveChapterMeta(saved);
    if (!mounted) return;
    _updateChapterInWorkspace(saved);
    showFrostedToast(context, '已写入本章梗概');
  }

  void _openFindReplace([String? initialQuery]) {
    setState(() {
      _readMode = false;
      _showFindBar = true;
      if (initialQuery != null) _findCtrl.text = initialQuery;
    });
    _recomputeFindHits(keepIndex: false);
  }

  void _closeFindReplace() {
    if (!_showFindBar) return;
    setState(() {
      _showFindBar = false;
      _findHits = const [];
      _findIndex = 0;
    });
  }

  void _recomputeFindHits({required bool keepIndex, int? selectNearOffset}) {
    final q = _findCtrl.text;
    final hits = findAllOccurrences(_text.text, q);
    var nextIdx = 0;
    if (hits.isNotEmpty) {
      if (selectNearOffset != null) {
        final exact = hits.indexWhere((h) => h >= selectNearOffset);
        nextIdx = exact >= 0 ? exact : 0;
      } else if (keepIndex) {
        nextIdx = _findIndex.clamp(0, hits.length - 1);
      }
    }
    if (mounted) {
      setState(() {
        _findHits = hits;
        _findIndex = nextIdx;
      });
    }
    if (hits.isNotEmpty && !keepIndex && _showFindBar) {
      _selectFindHit(nextIdx, q.length);
    }
  }

  void _selectFindHit(int index, int length) {
    if (_findHits.isEmpty || length <= 0) return;
    final clamped = index % _findHits.length;
    final start = _findHits[clamped].clamp(0, _text.text.length);
    final end = (start + length).clamp(start, _text.text.length);
    _text.selection = TextSelection(baseOffset: start, extentOffset: end);
  }

  void _jumpFind(int delta) {
    if (_findHits.isEmpty) return;
    final next = (_findIndex + delta) % _findHits.length;
    final normalized = next < 0 ? next + _findHits.length : next;
    setState(() => _findIndex = normalized);
    _selectFindHit(normalized, _findCtrl.text.length);
  }

  void _replaceCurrent() {
    final q = _findCtrl.text;
    if (q.isEmpty || _findHits.isEmpty) return;
    final start = _findHits[_findIndex].clamp(0, _text.text.length);
    final end = (start + q.length).clamp(start, _text.text.length);
    final replacement = _replaceCtrl.text;
    final next = _text.text.replaceRange(start, end, replacement);
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + replacement.length),
    );
    _recomputeFindHits(keepIndex: true);
    if (_findHits.isNotEmpty) {
      _selectFindHit(_findIndex, q.length);
    }
  }

  void _replaceAll() {
    final q = _findCtrl.text;
    if (q.isEmpty || _findHits.isEmpty) return;
    final count = _findHits.length;
    final replacement = _replaceCtrl.text;
    final pattern = RegExp(RegExp.escape(q), caseSensitive: false);
    final next = _text.text.replaceAll(pattern, replacement);
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _recomputeFindHits(keepIndex: false);
    showFrostedToast(context, '已全部替换 $count 处');
  }

  Future<void> _openBookSearch() async {
    await _persistNow();
    final workspace = await _repo.workspace(widget.bookId);
    if (!mounted || workspace == null) return;
    final hit = await Navigator.of(context).push<BookSearchHit>(
      CardPageRoute<BookSearchHit>(
        builder: (_) => BookSearchPage(workspace: workspace),
      ),
    );
    if (hit == null || !mounted) return;
    if (hit.chapter.id != _activeChapterId) {
      await _jumpToChapter(hit.chapter, keepReadMode: false);
      if (!mounted) return;
    }
    setState(() {
      _readMode = false;
      _showFindBar = true;
      _findCtrl.text = hit.query;
    });
    _recomputeFindHits(keepIndex: false, selectNearOffset: hit.offset);
  }

  ({int start, int end, String text}) _selectionRange() {
    final selection = _text.selection;
    if (selection.isValid && !selection.isCollapsed) {
      final start = selection.start.clamp(0, _text.text.length);
      final end = selection.end.clamp(start, _text.text.length);
      return (start: start, end: end, text: _text.text.substring(start, end));
    }
    final offset = selection.baseOffset < 0
        ? _text.text.length
        : selection.baseOffset.clamp(0, _text.text.length);
    return (start: offset, end: offset, text: '');
  }

  /// 点击任意 AI 功能 → 弹出「输入写作要求 + 限定字数」面板，再启动流式写作；
  /// 点「生成标题」则直接弹出候选标题选择面板。
  Future<void> _runAi(AiTaskKind kind) async {
    final chapter = _chapter;
    if (chapter == null || _ai.busy) return;

    if (kind == AiTaskKind.generateTitle) {
      await _openAiTitleGenerator();
      return;
    }

    final range = _selectionRange();
    final hasSelection = range.text.trim().isNotEmpty;
    final skills = (await _repo.prompts())
        .where((p) => p.kind != PromptKind.system)
        .toList(growable: false);
    if (!mounted) return;

    final prev = _prevChapter;
    final spec = await showFormSheet<_AiPromptSpec>(
      context: context,
      builder: (_) => _AiRequirementSheet(
        chapterId: chapter.id,
        kind: kind,
        initialRequirement: kind.replacesChapter ? chapter.outline : '',
        hasSelection: hasSelection,
        selectionWords: countWords(range.text),
        chapterWords: _words.value,
        skillCards: skills,
        previousChapterTitle: prev?.title ?? '',
        previousChapterSummary: prev?.summary ?? '',
        initialAutoWriteSummary: _autoSaveSummary,
      ),
    );
    if (spec == null || !mounted) return;

    final hasPrevContext =
        prev != null &&
        (prev.summary.trim().isNotEmpty || prev.content.trim().isNotEmpty);
    var requirement = spec.requirement.trim();
    if (kind.replacesChapter && requirement.isEmpty) {
      if (hasPrevContext) {
        requirement = '紧密承接上一章梗概与末尾剧情，自然推进本章完整情节。';
      } else {
        showFrostedToast(context, '请先输入这一章的梗概或写作要求');
        return;
      }
    }

    if (kind == AiTaskKind.summary &&
        _text.text.trim().isEmpty &&
        chapter.outline.trim().isEmpty) {
      showFrostedToast(context, '本章还没有正文，先写内容后再来总结梗概');
      return;
    }

    // 「写全章」时把作者输入的本章要求同步存进细纲，下次打开还能复用。
    if (kind.replacesChapter &&
        spec.requirement.trim().isNotEmpty &&
        spec.requirement.trim() != chapter.outline.trim()) {
      final savedMeta = chapter.copyWith(outline: spec.requirement.trim());
      await _repo.saveChapterMeta(savedMeta);
      if (!mounted) return;
      _updateChapterInWorkspace(savedMeta);
    }

    // 若开启「生成正文前静默生成梗概」，先用章节梗概模型总结并写入。
    final isWritingTask =
        kind == AiTaskKind.fullChapter ||
        kind == AiTaskKind.continueWriting ||
        kind == AiTaskKind.custom;
    if (isWritingTask && spec.generateSummaryFirst) {
      final ok = await _ensureSilentSummaryBeforeWrite(_chapter ?? chapter);
      if (!ok || !mounted) return;
    }

    await _persistNow();
    if (!mounted) return;

    final full = _text.text;
    late final int targetStart;
    late final int targetEnd;
    late final String targetText;
    late final bool blankBody;

    if (kind.replacesChapter) {
      targetStart = 0;
      targetEnd = full.length;
      targetText = full;
      blankBody = true;
    } else if (kind == AiTaskKind.polish ||
        kind == AiTaskKind.expand ||
        kind == AiTaskKind.condense ||
        kind == AiTaskKind.dialogue) {
      if (hasSelection) {
        targetStart = range.start;
        targetEnd = range.end;
        targetText = range.text;
      } else {
        targetStart = 0;
        targetEnd = full.length;
        targetText = full;
      }
      blankBody = false;
    } else if (kind == AiTaskKind.continueWriting ||
        kind == AiTaskKind.custom) {
      targetStart = hasSelection ? range.start : full.length;
      targetEnd = hasSelection ? range.end : full.length;
      targetText = hasSelection ? range.text : '';
      blankBody = false;
    } else {
      // brainstorm / review / summary：默认在文末或单独审阅，不直接替换选区。
      targetStart = full.length;
      targetEnd = full.length;
      targetText = '';
      blankBody = false;
    }

    final userInstruction =
        '请执行「${kind.label}」'
        '${spec.targetWords > 0 ? '，严格按约 ${spec.targetWords} 字篇幅输出' : ''}'
        '${requirement.isNotEmpty ? '。\n具体要求：$requirement' : '。'}';
    final pack = _packFor(
      hasSelection ? range.text : '',
      targetStart,
      blankBody: blankBody,
      outlineOverride: kind.replacesChapter ? requirement : null,
      promptCards: spec.skillBodies,
      instructionOverride: userInstruction,
    );
    if (pack == null) return;

    setState(() {
      _pendingCheckpoint = null;
      _summaryAutoSaved = false;
      if (kind == AiTaskKind.summary) {
        _autoSaveSummary = spec.autoWriteSummary;
      }
    });

    final isNewChapterWithPrev = full.trim().isEmpty && hasPrevContext;
    final promptOverride = kind.buildPrompt(
      requirement: requirement,
      targetWords: spec.targetWords,
      hasSelection: hasSelection,
      isNewChapterWithPrev: isNewChapterWithPrev,
    );
    final maxTokens = AiTaskKind.recommendedMaxTokens(
      spec.targetWords,
      configuredMaxTokens: _settings.maxTokens,
    );

    // 「总结梗概」使用独立客观的剧情记录提示词，避免正文写作系统提示词干扰总结。
    var systemOverride = '';
    var userOverride = '';
    if (kind == AiTaskKind.summary && _workspace != null) {
      final sumReq = buildChapterSummaryRequest(
        book: _workspace!.book,
        chapter: (_chapter ?? chapter).copyWith(content: full),
        previousChapterSummary: prev?.summary ?? '',
        requirement: requirement,
        targetWords: spec.targetWords,
      );
      systemOverride = sumReq.system;
      userOverride = sumReq.userMessage;
    }

    await _ai.generate(
      kind: kind,
      pack: pack,
      target: targetText,
      start: targetStart,
      end: targetEnd,
      promptOverride: promptOverride,
      systemOverride: systemOverride,
      userOverride: userOverride,
      maxTokens: maxTokens,
      thinking: kind == AiTaskKind.brainstorm || kind == AiTaskKind.review,
      checkpointScope: 'chapter:${chapter.id}',
    );
  }

  Future<void> _adoptAi() async {
    final suggestion = _ai.current;
    if (suggestion == null || suggestion.isEmpty) return;

    // 总结梗概：采纳时直接写入本章梗概，不覆盖正文。
    if (suggestion.kind == AiTaskKind.summary) {
      final chapter = _chapter;
      if (chapter != null) {
        final saved = chapter.copyWith(summary: suggestion.text.trim());
        await _repo.saveChapterMeta(saved);
        if (mounted) {
          _updateChapterInWorkspace(saved);
          setState(() => _summaryAutoSaved = true);
          showFrostedToast(context, '已写入本章梗概，下一章续写时自动带入');
        }
      }
      _ai.settle();
      return;
    }

    final text = _text.text;
    if ((suggestion.kind.replacesChapter ||
            (suggestion.start == 0 && suggestion.end == text.length)) &&
        text.trim().isNotEmpty) {
      final chapter = _chapter;
      if (chapter != null) {
        await _repo.snapshot(
          chapter.copyWith(content: text, wordCount: countWords(text)),
          label: 'AI ${suggestion.kind.label}前',
          skipIfSame: false,
        );
      }
    }
    final start = suggestion.start.clamp(0, text.length);
    final end = suggestion.end.clamp(start, text.length);
    final next = text.replaceRange(start, end, suggestion.text);
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: start + suggestion.text.length,
      ),
    );
    _ai.settle();
    await _persistNow();
  }

  void _insertAi() {
    final suggestion = _ai.current;
    if (suggestion == null || suggestion.isEmpty) return;
    final text = _text.text;
    final at = suggestion.end.clamp(0, text.length);
    final sep = at > 0 && !text.substring(0, at).endsWith('\n') ? '\n\n' : '';
    final insertText = '$sep${suggestion.text}';
    final next = text.replaceRange(at, at, insertText);
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: at + insertText.length),
    );
    _ai.settle();
    unawaited(_persistNow());
  }

  Future<void> _retryAi() async {
    final suggestion = _ai.current;
    if (suggestion == null) return;
    final pack = _packFor(
      suggestion.kind.replacesChapter ? '' : suggestion.target,
      suggestion.start,
      blankBody: suggestion.kind.replacesChapter,
    );
    if (pack == null) return;
    await _ai.retry(
      pack,
      target: suggestion.target,
      thinking:
          suggestion.kind == AiTaskKind.brainstorm ||
          suggestion.kind == AiTaskKind.review,
    );
  }

  /// 截断 / 断流后原地继续补完。
  Future<void> _continueAi() async {
    final suggestion = _ai.current;
    if (suggestion == null || suggestion.streaming) return;
    final pack = _packFor(
      suggestion.kind.replacesChapter ? '' : suggestion.target,
      suggestion.start,
      blankBody: suggestion.kind.replacesChapter,
    );
    if (pack == null) return;
    await _ai.continueGenerating(pack);
  }

  // ---------------------------------------------------------------- 数据载入

  Future<void> _load() async {
    final chapter = await _repo.store.chapter(_activeChapterId);
    final workspace = await _repo.workspace(widget.bookId);
    final annotations = await _repo.annotationsOfChapter(_activeChapterId);
    final snapshots = await _repo.snapshots(_activeChapterId);
    if (!mounted || chapter == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _paragraphKeys.clear();
    _saveTimer?.cancel();
    _chapter = chapter;
    _suppressTextListener = true;
    _text.text = chapter.content;
    _lastSeenText = chapter.content;
    _suppressTextListener = false;
    _dirty = false;
    _words.value = chapter.wordCount;
    _baseWords = chapter.wordCount;
    _anchorOffset = chapter.cursorOffset;
    _annotations = annotations;
    _snapshots = snapshots;
    _workspace = workspace;
    _readAppended = const [];
    _nextChapters = _following(workspace, chapter);
    _readProgress.value = 0.0;
    _studio.open(bookId: widget.bookId, chapterId: chapter.id);
    _studio.setWriteMode(!_readMode);
    _bookChat.focusChapter(chapter.id);
    _pendingCheckpoint = _ai.current == null
        ? _ai.readCheckpoint('chapter:${chapter.id}')
        : null;
    setState(() => _loading = false);
    if (!_appliedInitialSearch) {
      _appliedInitialSearch = true;
      final q = widget.initialFindQuery;
      final off = widget.initialCursorOffset;
      if (q != null && q.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() {
            _readMode = false;
            _showFindBar = true;
            _findCtrl.text = q;
          });
          _recomputeFindHits(keepIndex: false, selectNearOffset: off);
        });
      } else if (off != null) {
        _anchorOffset = off.clamp(0, _text.text.length);
        _text.selection = TextSelection.collapsed(offset: _anchorOffset);
      }
    }
    _restartSnapshotTimer();
    if (_readMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToAnchor());
    }
    unawaited(_loadLore());
  }

  Future<void> _loadLore() async {
    TavernRepo? tavernRepo;
    try {
      tavernRepo = context.read<TavernRepo>();
    } on Object {
      tavernRepo = null;
    }
    final cards = await _repo.loreCards(widget.bookId);
    final stEntries = <StLoreEntry>[];
    if (tavernRepo != null) {
      final books = await tavernRepo.lorebooks();
      for (final b in books) {
        if (!b.globalEnabled) continue;
        stEntries.addAll(await tavernRepo.loreEntries(b.id));
      }
    }
    if (mounted) {
      setState(() {
        _lore = cards;
        _stLore = stEntries;
      });
    }
  }

  Future<void> _reloadPanels() async {
    final chapter = await _repo.store.chapter(_activeChapterId);
    final workspace = await _repo.workspace(widget.bookId);
    final annotations = await _repo.annotationsOfChapter(_activeChapterId);
    final snapshots = await _repo.snapshots(_activeChapterId);
    final lore = await _repo.loreCards(widget.bookId);
    if (!mounted) return;
    setState(() {
      if (chapter != null) _chapter = chapter;
      _workspace = workspace ?? _workspace;
      _annotations = annotations;
      _snapshots = snapshots;
      _lore = lore;
    });
  }

  int get _currentChapterIndex {
    final list = _workspace?.chapters ?? const <Chapter>[];
    return list.indexWhere((c) => c.id == _activeChapterId);
  }

  Chapter? get _prevChapter {
    final list = _workspace?.chapters ?? const <Chapter>[];
    final idx = _currentChapterIndex;
    if (idx <= 0) return null;
    return list[idx - 1];
  }

  Chapter? get _nextChapter {
    final list = _workspace?.chapters ?? const <Chapter>[];
    final idx = _currentChapterIndex;
    if (idx < 0 || idx + 1 >= list.length) return null;
    return list[idx + 1];
  }

  List<Chapter> _following(BookWorkspace? workspace, Chapter chapter) {
    if (workspace == null) return const [];
    final index = workspace.chapters.indexWhere((c) => c.id == chapter.id);
    if (index < 0) return const [];
    return workspace.chapters.skip(index + 1).take(3).toList(growable: false);
  }

  /// 就地切换章节（阅读态上下章 / 目录速跳均不堆叠路由栈）。
  Future<void> _jumpToChapter(Chapter target, {bool keepReadMode = true}) async {
    if (target.id == _activeChapterId) return;
    await _persistNow();
    if (!mounted) return;
    _ai.discard();
    setState(() {
      _activeChapterId = target.id;
      _readMode = keepReadMode;
      _loading = true;
    });
    await _load();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_readScroll.hasClients) _readScroll.jumpTo(0);
      if (_writeScroll.hasClients) _writeScroll.jumpTo(0);
    });
  }

  void _restartSnapshotTimer() {
    _snapshotTimer?.cancel();
    final minutes = _settings.snapshotMinutes;
    if (minutes <= 0) return;
    _snapshotTimer = Timer.periodic(Duration(minutes: minutes), (_) {
      final chapter = _chapter;
      if (chapter == null || !_dirty) return;
      unawaited(
        _repo.snapshot(
          chapter.copyWith(content: _text.text, wordCount: _words.value),
        ),
      );
    });
  }

  void _onTextChanged() {
    if (_suppressTextListener) return;
    final current = _text.text;
    if (current == _lastSeenText) return;
    _lastSeenText = current;
    final words = countWords(current);
    if (words != _words.value) _words.value = words;
    _dirty = current != (_chapter?.content ?? '');
    _saveTimer?.cancel();
    if (_dirty) {
      _saveTimer = Timer(
        Duration(milliseconds: _settings.autoSaveMs),
        () => unawaited(_persistNow()),
      );
    }
    if (_showFindBar) {
      _recomputeFindHits(keepIndex: true);
    }
  }

  Future<void> _persistNow() {
    _saveTimer?.cancel();
    final chapter = _chapter;
    if (chapter == null) return Future<void>.value();
    if (!_disposed) {
      _pendingContent = _text.text;
      _pendingCursor = _text.selection.baseOffset < 0
          ? chapter.cursorOffset
          : _text.selection.baseOffset;
    }
    final existing = _persistInFlight;
    if (existing != null) {
      return existing.then((_) {
        if (_dirty) return _persistNow();
      });
    }
    final content = _pendingContent;
    final cursor = _pendingCursor;
    if (!_dirty && content == chapter.content && cursor == chapter.cursorOffset) {
      return Future<void>.value();
    }
    _dirty = false;
    late final Future<void> tracked;
    tracked = _doPersist(chapter, content, cursor).whenComplete(() {
      if (identical(_persistInFlight, tracked)) {
        _persistInFlight = null;
      }
    });
    _persistInFlight = tracked;
    return tracked;
  }

  Future<void> _doPersist(Chapter chapter, String content, int cursor) async {
    final saved = await _repo.saveChapterContent(
      chapter,
      content,
      cursorOffset: cursor,
    );
    if (_chapter?.id == saved.id) {
      _chapter = saved;
    }
    if (mounted && _chapter?.id == saved.id) {
      _updateChapterInWorkspace(saved);
      if (_text.text == content) {
        _words.value = saved.wordCount;
      } else {
        _dirty = true;
      }
    }
  }

  Future<void> _toggleMode() async {
    await _persistNow();
    if (!mounted) return;
    if (!_readMode) {
      _anchorOffset = _text.selection.baseOffset >= 0
          ? _text.selection.baseOffset
          : 0;
      _studio.setAnchor(_anchorOffset);
      _focus.unfocus();
      setState(() => _readMode = true);
      _studio.setWriteMode(false);
      if (context.read<FotextSettings>().readModeImmersive) {
        _chromeHidden.value = true;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToAnchor());
    } else {
      setState(() => _readMode = false);
      _studio.setWriteMode(true);
      _chromeHidden.value = false;
      final offset = _anchorOffset.clamp(0, _text.text.length);
      _text.selection = TextSelection.collapsed(offset: offset);
    }
  }

  void _scrollToAnchor() {
    final paragraphs = splitParagraphs(_text.text);
    final index = _paragraphIndexOf(paragraphs, _anchorOffset);
    final key = _paragraphKeys[index];
    if (key?.currentContext == null) return;
    Scrollable.ensureVisible(
      key!.currentContext!,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: 0.12,
    );
  }

  int paragraphStartOffset(int index) {
    final text = _text.text;
    var cursor = 0;
    var found = 0;
    for (final line in text.split('\n')) {
      if (line.trim().isNotEmpty) {
        if (found == index) return cursor;
        found++;
      }
      cursor += line.length + 1;
    }
    return cursor.clamp(0, text.length);
  }

  int _paragraphIndexOf(List<String> paragraphs, int offset) {
    final text = _text.text;
    if (text.isEmpty || paragraphs.isEmpty) return 0;
    final target = offset.clamp(0, text.length);
    var cursor = 0;
    var index = 0;
    for (final line in text.split('\n')) {
      final end = cursor + line.length;
      if (line.trim().isNotEmpty) {
        if (target <= end) return index;
        index++;
      }
      cursor = end + 1;
    }
    return (index - 1).clamp(0, paragraphs.length - 1);
  }

  // ------------------------------------------------------------- 阅读态快速翻页

  /// 屏内翻页：`direction < 0` 上一页，`direction > 0` 下一页；
  /// 已在章首/章末时自动衔接上一章/下一章。
  Future<void> _turnReadPage(int direction) async {
    if (!_readScroll.hasClients) return;
    final pos = _readScroll.position;
    final step = (pos.viewportDimension * 0.85).clamp(180.0, 2000.0);
    if (direction < 0) {
      if (pos.pixels <= 8) {
        final prev = _prevChapter;
        if (prev != null) {
          await _jumpToChapter(prev, keepReadMode: true);
          if (mounted) showFrostedToast(context, '上一章：${prev.title}');
        } else {
          showFrostedToast(context, '已是第一章开头');
        }
        return;
      }
      final target = (pos.pixels - step).clamp(0.0, pos.maxScrollExtent);
      await _readScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    } else {
      if (pos.extentAfter <= 8) {
        final next = _nextChapter;
        if (next != null) {
          await _jumpToChapter(next, keepReadMode: true);
          if (mounted) showFrostedToast(context, '下一章：${next.title}');
        } else {
          showFrostedToast(context, '已是最后一章末尾');
        }
        return;
      }
      final target = (pos.pixels + step).clamp(0.0, pos.maxScrollExtent);
      await _readScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _scrubReadProgress(double ratio) {
    if (!_readScroll.hasClients) return;
    final max = _readScroll.position.maxScrollExtent;
    _readScroll.jumpTo((ratio.clamp(0.0, 1.0) * max));
    _readProgress.value = ratio.clamp(0.0, 1.0);
  }

  Future<void> _openChapterToc() async {
    final workspace = _workspace;
    if (workspace == null) return;
    final picked = await showFormSheet<Chapter>(
      context: context,
      builder: (_) => _ChapterTocSheet(
        workspace: workspace,
        currentChapterId: _activeChapterId,
      ),
    );
    if (picked != null && mounted) {
      await _jumpToChapter(picked, keepReadMode: _readMode);
    }
  }

  // -------------------------------------------------------------- 阅读态段落菜单

  Future<void> _paragraphMenu(int index, String paragraph) async {
    final action = await showFrostedChoices<String>(
      context,
      title: '第 ${index + 1} 段',
      choices: const [
        FrostedChoice(
          value: 'ai',
          label: 'AI 润色此段',
          subtitle: '切回写作态并打开 AI 润色要求与字数面板',
          leading: GlyphIcon(FotextGlyphs.ai, size: 18),
        ),
        FrostedChoice(
          value: 'edit',
          label: '在此处微调',
          subtitle: '切回写作模式，光标落在这一段末尾',
          leading: GlyphIcon(FotextGlyphs.write, size: 18),
        ),
        FrostedChoice(
          value: 'foreshadow',
          label: '记一枚伏笔',
          subtitle: '标在段落上，侧边批注也会同步汇总',
          leading: GlyphIcon(FotextGlyphs.foreshadow, size: 18),
        ),
        FrostedChoice(
          value: 'revise',
          label: '标记待改',
          subtitle: '节奏拖沓、对话偏平……写一句提醒自己',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'ai':
        final start = paragraphStartOffset(index);
        final end = (start + paragraph.length).clamp(start, _text.text.length);
        _anchorOffset = start;
        setState(() => _readMode = false);
        _studio.setWriteMode(true);
        _chromeHidden.value = false;
        _text.selection = TextSelection(baseOffset: start, extentOffset: end);
        await _runAi(AiTaskKind.polish);
      case 'edit':
        final offset = paragraphStartOffset(index);
        _anchorOffset = offset + paragraph.length;
        await _persistNow();
        if (!mounted) return;
        setState(() => _readMode = false);
        _studio.setWriteMode(true);
        _chromeHidden.value = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final value = _text.value;
          final at = _anchorOffset.clamp(0, value.text.length);
          _text.selection = TextSelection.collapsed(offset: at);
          _focus.requestFocus();
        });
      case 'foreshadow':
      case 'revise':
        await _addAnnotation(index, paragraph, action);
    }
  }

  Future<void> _addAnnotation(int index, String paragraph, String kind) async {
    final body = await showFrostedInputDialog(
      context,
      title: kind == 'foreshadow' ? '伏笔：这条线后面怎么收？' : '待改：哪里不对劲？',
      hint: kind == 'foreshadow' ? '例如：古玉来历，第三卷要交代' : '例如：这段对话太平，缺冲突',
      draftKey: 'annotation:${_chapter?.id ?? _activeChapterId}:$kind:$index',
    );
    if (body == null || body.trim().isEmpty || !mounted) return;
    final chapter = _chapter;
    if (chapter == null) return;
    final annotation = Annotation(
      id: newId('note'),
      bookId: widget.bookId,
      chapterId: chapter.id,
      kind: kind == 'foreshadow'
          ? AnnotationKind.foreshadow
          : AnnotationKind.revise,
      body: body.trim(),
      paragraphIndex: index,
      charOffset: paragraphStartOffset(index),
      quote: paragraph.length > 40 ? paragraph.substring(0, 40) : paragraph,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _repo.saveAnnotation(annotation);
    final annotations = await _repo.annotationsOfChapter(chapter.id);
    if (!mounted) return;
    setState(() => _annotations = annotations);
    showFrostedToast(context, '已挂上「${annotation.kind.label}」');
  }

  // ------------------------------------------------------------------ 面板与菜单

  Widget _withPanels(BuildContext context, Widget editor) {
    final workspace = _workspace;
    final chapter = _chapter;
    if (workspace == null || chapter == null || !context.canShowTwoPane) {
      return editor;
    }
    return TwoPaneScaffold(
      initialMasterWidth: 480,
      minMasterWidth: 380,
      maxMasterWidth: 780,
      master: editor,
      detail: _panelColumn(context, workspace, chapter),
    );
  }

  Widget _panelColumn(
    BuildContext context,
    BookWorkspace workspace,
    Chapter chapter,
  ) {
    return ColoredBox(
      color: context.pageFill,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(10, pageTopInset(context), 10, 8),
            child: StudioPanelTabs(
              selected: _studio.panel,
              onSelected: (panel) {
                _studio.setPanel(panel);
                setState(() {});
              },
            ),
          ),
          Expanded(child: _panelView(workspace, chapter)),
        ],
      ),
    );
  }

  Widget _panelView(BookWorkspace workspace, Chapter chapter) {
    return StudioPanelView(
      panel: _studio.panel,
      book: workspace.book,
      chapters: workspace.chapters,
      chapter: chapter,
      lore: _lore,
      annotations: _annotations,
      snapshots: _snapshots,
      ai: _ai,
      bookChat: _bookChat,
      onBuildChatPack: () => _packFor('', _text.text.length),
      onApplyBody: _applyChatBody,
      onApplySummary: _applyChatSummary,
      onNextChapter: () => unawaited(_openOrCreateNextChapter()),
      onChanged: () => unawaited(_reloadPanels()),
      onOpenChapter: (next) =>
          unawaited(_jumpToChapter(next, keepReadMode: _readMode)),
    );
  }

  Future<void> _openPanelSheet() async {
    final workspace = _workspace;
    final chapter = _chapter;
    if (workspace == null || chapter == null) return;
    await showStudioPanelSheet(
      context,
      studio: _studio,
      builder: (panel) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => StudioPanelView(
          panel: panel,
          book: _workspace?.book ?? workspace.book,
          chapters: _workspace?.chapters ?? workspace.chapters,
          chapter: _chapter ?? chapter,
          lore: _lore,
          annotations: _annotations,
          snapshots: _snapshots,
          ai: _ai,
          bookChat: _bookChat,
          onBuildChatPack: () => _packFor('', _text.text.length),
          onApplyBody: _applyChatBody,
          onApplySummary: _applyChatSummary,
          onNextChapter: () async {
            await _openOrCreateNextChapter();
            if (sheetContext.mounted) setSheetState(() {});
          },
          onChanged: () async {
            await _reloadPanels();
            if (sheetContext.mounted) setSheetState(() {});
          },
          onOpenChapter: (next) {
            Navigator.of(sheetContext).pop();
            unawaited(_jumpToChapter(next, keepReadMode: _readMode));
          },
        ),
      ),
    );
    if (mounted) await _reloadPanels();
  }

  Future<void> _chapterMenu() async {
    final chapter = _chapter;
    if (chapter == null) return;
    final action = await showFrostedChoices<String>(
      context,
      title: chapter.title,
      choices: [
        const FrostedChoice(
          value: 'ai_title',
          label: 'AI 生成章节标题',
          subtitle: '根据本章内容生成 5 个候选标题一键采用',
          leading: GlyphIcon(FotextGlyphs.spark, size: 18),
        ),
        FrostedChoice(
          value: 'synopsis',
          label: '章节梗概（编辑 / AI 总结）',
          subtitle: chapter.summary.isEmpty
              ? '还没有梗概 · 总结后自动用于下一章续写'
              : chapter.summary,
          leading: const GlyphIcon(FotextGlyphs.lore, size: 18),
        ),
        FrostedChoice(
          value: 'next_chapter',
          label: _nextChapter == null ? '新建并写下一章' : '跳转到下一章',
          subtitle: _nextChapter == null
              ? '自动新建下一章并带入本章梗概续写'
              : _nextChapter!.title,
          leading: const GlyphIcon(Glyphs.chevronForward, size: 18),
        ),
        const FrostedChoice(
          value: 'find',
          label: '查找与替换',
          subtitle: '在本章正文内定位、逐个或全部替换',
          leading: GlyphIcon(FrostedGlyphs.search, size: 18),
        ),
        const FrostedChoice(
          value: 'book_search',
          label: '全书搜索',
          subtitle: '按标题与正文全文检索并跳转定位',
          leading: GlyphIcon(FrostedGlyphs.search, size: 18),
        ),
        const FrostedChoice(
          value: 'toc',
          label: '快速切换章节目录',
          leading: GlyphIcon(FotextGlyphs.shelf, size: 18),
        ),
        const FrostedChoice(
          value: 'rename',
          label: '手动重命名',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        const FrostedChoice(
          value: 'snapshot',
          label: '存一个历史版本',
          subtitle: '时光机里可以对比回滚',
          leading: GlyphIcon(FotextGlyphs.history, size: 18),
        ),
        const FrostedChoice(
          value: 'panel',
          label: '打开 AI 面板',
          subtitle: '跟书共创对话 / 细纲梗概 / 设定集 / 快照批注',
          leading: GlyphIcon(FotextGlyphs.ai, size: 18),
        ),
        const FrostedChoice(
          value: 'gen_mode',
          label: '生成方式与稳定性',
          subtitle: '非流式接收 / 自动抗截断续写',
          leading: GlyphIcon(FrostedGlyphs.wrench, size: 18),
        ),
        const FrostedChoice(
          value: 'export',
          label: '导出书籍',
          subtitle: '先保存本章，再导出整书或分卷',
          leading: GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'ai_title':
        await _openAiTitleGenerator();
      case 'synopsis':
        await _openChapterSynopsis();
      case 'next_chapter':
        await _openOrCreateNextChapter();
      case 'find':
        _openFindReplace();
      case 'book_search':
        await _openBookSearch();
      case 'toc':
        await _openChapterToc();
      case 'rename':
        final name = await showFrostedInputDialog(
          context,
          title: '重命名章节',
          initial: chapter.title,
          draftKey: 'chapter_rename:${chapter.id}',
        );
        if (name == null || name.trim().isEmpty) return;
        final saved = chapter.copyWith(title: name.trim());
        await _repo.saveChapterMeta(saved);
        if (mounted) _updateChapterInWorkspace(saved);
      case 'snapshot':
        await _persistNow();
        final latest = _chapter;
        if (latest == null) return;
        await _repo.snapshot(latest, label: '手动存档', skipIfSame: false);
        if (mounted) showFrostedToast(context, '已存一个历史版本');
      case 'panel':
        await _openPanelSheet();
      case 'gen_mode':
        await showGenerationModeSheet(context);
      case 'export':
        await _persistNow();
        final ws = await _repo.workspace(widget.bookId);
        if (!mounted || ws == null) return;
        await showBookExportSheet(context, workspace: ws);
    }
  }

  /// 顶栏 1 步直达的「本书系统提示词」弹层（Chatbox 风格）。
  Future<void> _openBookSystemPrompt() async {
    final workspace = _workspace;
    if (workspace == null) return;
    final book = workspace.book;
    final hasBookSys = book.systemPrompt.trim().isNotEmpty;
    final hasGlobalSys = _settings.writingSystemPrompt.trim().isNotEmpty;
    final subtitle = hasBookSys
        ? '本书专属（原样置顶发送）'
        : hasGlobalSys
        ? '留空走全局写作系统提示词'
        : '留空走默认创作守则';
    final next = await showQuickSystemPromptSheet(
      context,
      title: '《${book.title}》系统提示词',
      subtitle: subtitle,
      initialText: book.systemPrompt,
      hint: '直接贴入你习惯的 Chatbox 系统提示词；原样置顶发送，不再套默认创作守则外框。留空则沿用全局设置。',
      mode: SystemPromptMode.writing,
      draftKey: 'quick_sys:book:${book.id}',
    );
    if (next == null || !mounted) return;
    final updated = book.copyWith(systemPrompt: next);
    await _repo.saveBook(updated);
    final fresh = await _repo.workspace(widget.bookId);
    if (!mounted) return;
    setState(() => _workspace = fresh ?? workspace);
    showFrostedToast(
      context,
      next.isEmpty ? '已清空本书专属系统提示词，改为跟随全局' : '已保存本书系统提示词，下一次生成生效',
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final totalChapters = _workspace?.chapters.length ?? 0;
    final currentIndex = _currentChapterIndex;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_persistNow());
      },
      child: PrismScaffold(
        bar: FrostedAppBar(
          leading: IconButton(
            icon: const GlyphIcon(Glyphs.chevronBack, size: 24),
            onPressed: () async {
              final navigator = Navigator.of(context);
              await _persistNow();
              if (mounted) navigator.maybePop();
            },
            tooltip: '返回',
          ),
          title: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _chapterMenu,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    chapter?.title ?? '载入中',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.title3
                        .of(context)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 2),
                GlyphIcon(
                  Glyphs.chevronDown,
                  size: 14,
                  color: context.inkTertiary,
                ),
              ],
            ),
          ),
          hiddenListenable: _chromeHidden,
          actions: [
            if (!context.canShowTwoPane)
              IconButton(
                icon: GlyphIcon(
                  FrostedGlyphs.comment,
                  size: 19,
                  color: _bookChat.busy ? context.accent : context.inkSecondary,
                ),
                onPressed: _loading
                    ? null
                    : () {
                        _studio.setPanel(StudioPanel.ai);
                        unawaited(_openPanelSheet());
                      },
                tooltip: 'AI 共创对话',
              ),
            IconButton(
              icon: GlyphIcon(
                FrostedGlyphs.rule,
                size: 19,
                color: (_workspace?.book.systemPrompt.trim().isNotEmpty ?? false)
                    ? context.accent
                    : context.inkSecondary,
              ),
              onPressed: _loading ? null : _openBookSystemPrompt,
              tooltip: '本书系统提示词',
            ),
            ModePill(readMode: _readMode, onTap: _loading ? null : _toggleMode),
            const SizedBox(width: 4),
          ],
        ),
        body: _loading
            ? const FrostedLoading(label: '正在打开这一章')
            : _withPanels(
                context,
                _readMode
                    ? _ReadView(
                        text: _text.text,
                        scroll: _readScroll,
                        chromeHidden: _chromeHidden,
                        sentences: _annotations,
                        paragraphKeys: _paragraphKeys,
                        appended: _readAppended,
                        nextChapters: _nextChapters,
                        onLongPress: _paragraphMenu,
                        onOpenNext: (c) =>
                            unawaited(_jumpToChapter(c, keepReadMode: true)),
                        onTapCenter: () =>
                            _chromeHidden.value = !_chromeHidden.value,
                        onPageUp: () => unawaited(_turnReadPage(-1)),
                        onPageDown: () => unawaited(_turnReadPage(1)),
                        onReachEnd: _loadNextInRead,
                      )
                    : _WriteView(
                        controller: _text,
                        focus: _focus,
                        undo: _undo,
                        scroll: _writeScroll,
                        reviewCardKey: _reviewCardKey,
                        words: _words,
                        baseWords: _baseWords,
                        chapter: chapter,
                        prevChapter: _prevChapter,
                        hasNextChapter: _nextChapter != null,
                        review: _ai.current,
                        summaryAutoSaved: _summaryAutoSaved,
                        pendingCheckpoint: _ai.current == null
                            ? _pendingCheckpoint
                            : null,
                        onRestoreCheckpoint: () {
                          final ch = _chapter;
                          if (ch == null) return;
                          final ok = _ai.restoreCheckpoint(
                            'chapter:${ch.id}',
                            insertAt: _text.text.length,
                          );
                          if (ok && mounted) {
                            setState(() => _pendingCheckpoint = null);
                          }
                        },
                        onDismissCheckpoint: () async {
                          final ch = _chapter;
                          if (ch != null) {
                            await _ai.dismissCheckpoint('chapter:${ch.id}');
                          }
                          if (mounted) {
                            setState(() => _pendingCheckpoint = null);
                          }
                        },
                        findBar: _showFindBar
                            ? _FindReplaceBar(
                                findCtrl: _findCtrl,
                                replaceCtrl: _replaceCtrl,
                                hitIndex: _findIndex,
                                hitCount: _findHits.length,
                                onPrev: () => _jumpFind(-1),
                                onNext: () => _jumpFind(1),
                                onReplace: _replaceCurrent,
                                onReplaceAll: _replaceAll,
                                onClose: _closeFindReplace,
                              )
                            : null,
                        onAdopt: _adoptAi,
                        onInsert: _insertAi,
                        onRetry: _retryAi,
                        onContinue: _continueAi,
                        onDiscard: _ai.discard,
                        onStop: _ai.cancel,
                        onAiTitle: () => unawaited(_openAiTitleGenerator()),
                        onOpenSynopsis: () => unawaited(_openChapterSynopsis()),
                        onQuickSummarize: () =>
                            unawaited(_openChapterSynopsis(autoSummarize: true)),
                        onContinueFromPrev: () =>
                            unawaited(_runAi(AiTaskKind.continueWriting)),
                        onNextChapter: () =>
                            unawaited(_openOrCreateNextChapter()),
                      ),
              ),
        foot: _loading
            ? null
            : _readMode
            ? ValueListenableBuilder<bool>(
                valueListenable: _chromeHidden,
                builder: (context, hidden, child) => IgnorePointer(
                  ignoring: hidden,
                  child: FrostedSlideHidden(
                    hidden: hidden,
                    offset: const Offset(0, 1),
                    duration: context.disableAnimations
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    child: child!,
                  ),
                ),
                child: _ReadQuickNavBar(
                  progress: _readProgress,
                  currentIndex: currentIndex,
                  totalChapters: totalChapters,
                  hasPrev: _prevChapter != null,
                  hasNext: _nextChapter != null,
                  onPageUp: () => unawaited(_turnReadPage(-1)),
                  onPageDown: () => unawaited(_turnReadPage(1)),
                  onScrub: _scrubReadProgress,
                  onPrevChapter: () {
                    final prev = _prevChapter;
                    if (prev != null) {
                      unawaited(_jumpToChapter(prev, keepReadMode: true));
                    }
                  },
                  onNextChapter: () {
                    final next = _nextChapter;
                    if (next != null) {
                      unawaited(_jumpToChapter(next, keepReadMode: true));
                    }
                  },
                  onOpenToc: _openChapterToc,
                ),
              )
            : AiCommandBar(
                hasSelection: _selectionRange().text.trim().isNotEmpty,
                busy: _ai.busy,
                onRun: _runAi,
                onStop: _ai.cancel,
              ),
      ),
    );
  }

  Future<void> _loadNextInRead() async {
    if (_loadingNext || _nextChapters.isEmpty) return;
    _loadingNext = true;
    final next = _nextChapters.first;
    setState(() => _nextChapters = _nextChapters.skip(1).toList());
    final loaded = await _repo.store.chapter(next.id);
    if (!mounted || loaded == null) {
      _loadingNext = false;
      return;
    }
    final workspace = await _repo.workspace(widget.bookId);
    if (!mounted) {
      _loadingNext = false;
      return;
    }
    setState(() {
      _readAppended = [..._readAppended, loaded];
      _nextChapters = _following(workspace, loaded);
      _loadingNext = false;
    });
  }
}

// ------------------------------------------------------ 弹出式 AI 要求与字数面板

class _AiPromptSpec {
  const _AiPromptSpec({
    required this.requirement,
    required this.targetWords,
    this.skillBodies = const [],
    this.autoWriteSummary = true,
    this.generateSummaryFirst = false,
  });

  final String requirement;
  final int targetWords;
  final List<String> skillBodies;
  final bool autoWriteSummary;
  final bool generateSummaryFirst;
}

class _AiRequirementSheet extends StatefulWidget {
  const _AiRequirementSheet({
    required this.chapterId,
    required this.kind,
    required this.initialRequirement,
    required this.hasSelection,
    required this.selectionWords,
    required this.chapterWords,
    required this.skillCards,
    this.previousChapterTitle = '',
    this.previousChapterSummary = '',
    this.initialAutoWriteSummary = true,
  });

  final String chapterId;
  final AiTaskKind kind;
  final String initialRequirement;
  final bool hasSelection;
  final int selectionWords;
  final int chapterWords;
  final List<PromptCard> skillCards;
  final String previousChapterTitle;
  final String previousChapterSummary;
  final bool initialAutoWriteSummary;

  @override
  State<_AiRequirementSheet> createState() => _AiRequirementSheetState();
}

class _AiRequirementSheetState extends State<_AiRequirementSheet> {
  late final String _defaultWordsText = widget.kind.defaultTargetWords > 0
      ? '${widget.kind.defaultTargetWords}'
      : '';
  late final TextEditingController _req = TextEditingController(
    text: widget.initialRequirement,
  );
  late final TextEditingController _wordsCtrl = TextEditingController(
    text: _defaultWordsText,
  );
  late final TextDraftBinding _reqDraft;
  late final TextDraftBinding _wordsDraft;
  late int _targetWords = widget.kind.defaultTargetWords;
  late bool _autoWriteSummary = widget.initialAutoWriteSummary;
  final Set<String> _pickedSkillIds = {};

  @override
  void initState() {
    super.initState();
    final store = draftStoreOf(context);
    _reqDraft = TextDraftBinding(
      store: store,
      key: 'ai_req:${widget.chapterId}:${widget.kind.name}',
      controller: _req,
      baseline: widget.initialRequirement,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    _wordsDraft = TextDraftBinding(
      store: store,
      key: 'ai_words:${widget.chapterId}:${widget.kind.name}',
      controller: _wordsCtrl,
      baseline: _defaultWordsText,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    if (_wordsDraft.restored) {
      final parsed = int.tryParse(_wordsCtrl.text.trim());
      _targetWords = (parsed == null || parsed <= 0)
          ? 0
          : parsed.clamp(50, 20000);
    }
  }

  @override
  void dispose() {
    _reqDraft.dispose();
    _wordsDraft.dispose();
    _req.dispose();
    _wordsCtrl.dispose();
    super.dispose();
  }

  void _selectWordPreset(int words) {
    setState(() {
      _targetWords = words;
      _wordsCtrl.text = words > 0 ? '$words' : '';
    });
  }

  void _onWordsTyped(String raw) {
    final parsed = int.tryParse(raw.trim());
    setState(() {
      _targetWords = (parsed == null || parsed <= 0)
          ? 0
          : parsed.clamp(50, 20000);
    });
  }

  void _submit() {
    final chosenSkills = [
      for (final card in widget.skillCards)
        if (_pickedSkillIds.contains(card.id)) card.body,
    ];
    _reqDraft.clearAndDetach();
    _wordsDraft.clearAndDetach();
    final settings = context.read<FotextSettings>();
    Navigator.of(context).pop(
      _AiPromptSpec(
        requirement: _req.text.trim(),
        targetWords: _targetWords,
        skillBodies: chosenSkills,
        autoWriteSummary: _autoWriteSummary,
        generateSummaryFirst: settings.autoSummaryBeforeWrite,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final hasPrevSummary = widget.previousChapterSummary.trim().isNotEmpty;
    final showPrevBox =
        hasPrevSummary &&
        (widget.kind == AiTaskKind.continueWriting ||
            widget.kind == AiTaskKind.fullChapter ||
            widget.kind == AiTaskKind.custom);
    final scopeLabel = widget.kind == AiTaskKind.summary
        ? '客观总结本章梗概，自动写入后便于下一章直接续写'
        : widget.kind.replacesChapter
        ? '将按要求全新生成整章（采纳前自动留快照）'
        : widget.hasSelection
        ? '针对已选段落（${widget.selectionWords} 字）'
        : '当前本章正文 ${widget.chapterWords} 字';

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FotextGlyphs.ai, size: 19, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI · ${widget.kind.label}',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        scopeLabel,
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
                  onPressed: _submit,
                  child: Text(
                    widget.kind == AiTaskKind.summary ? '开始总结' : '开始写作',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: AiQuickConfigBar(slot: widget.kind.routeSlot)),
                IconButton(
                  icon: GlyphIcon(
                    FrostedGlyphs.wrench,
                    size: 17,
                    color: context.inkSecondary,
                  ),
                  onPressed: () => showGenerationModeSheet(context),
                  tooltip: '生成方式与稳定性',
                ),
              ],
            ),
            if (_reqDraft.restored || _wordsDraft.restored) ...[
              const SizedBox(height: 8),
              DraftRestoredBanner(
                onRestore: () {
                  _reqDraft.restoreBaseline();
                  _wordsDraft.restoreBaseline();
                  if (mounted) {
                    setState(
                      () => _targetWords = widget.kind.defaultTargetWords,
                    );
                  }
                },
              ),
            ],
            if (showPrevBox) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
                decoration: ShapeDecoration(
                  color: context.accent.withValues(alpha: 0.08),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(
                      context.corner(AppCorner.md),
                    ),
                    side: BorderSide(
                      color: context.accent.withValues(alpha: 0.22),
                      width: 0.6,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '已自动带入上章梗概 · ${widget.previousChapterTitle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(
                            color: context.accent,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.previousChapterSummary.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: context.inkSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _req,
              autofocus: true,
              minLines: 3,
              maxLines: 7,
              style: ParagraphStyleScope.of(context).bodyStyle(context),
              decoration: InputDecoration(hintText: widget.kind.inputHint),
            ),
            if (widget.kind == AiTaskKind.summary) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '总结完成后自动写入本章梗概',
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: context.inkSecondary),
                    ),
                  ),
                  Switch(
                    value: _autoWriteSummary,
                    onChanged: (v) => setState(() => _autoWriteSummary = v),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '限定字数',
                  style: AppTextStyle.caption1.of(context, emphasized: true),
                ),
                const SizedBox(width: 8),
                Text(
                  _targetWords > 0 ? '约 $_targetWords 字' : '不限字数',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(
                        color: _targetWords > 0
                            ? context.accent
                            : context.inkTertiary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const Spacer(),
                SizedBox(
                  width: 96,
                  child: TextField(
                    controller: _wordsCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textAlign: TextAlign.center,
                    onChanged: _onWordsTyped,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      hintText: '自定义',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _wordChip(context, 0, '不限'),
                  for (final preset in widget.kind.wordPresets)
                    _wordChip(context, preset, '$preset 字'),
                ],
              ),
            ),
            if (widget.kind == AiTaskKind.fullChapter ||
                widget.kind == AiTaskKind.continueWriting ||
                widget.kind == AiTaskKind.custom) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final settings = context.watch<FotextSettings>();
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '生成正文前静默生成梗概',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: context.inkSecondary),
                            ),
                          ),
                          Switch(
                            value: settings.autoSummaryBeforeWrite,
                            onChanged: settings.setAutoSummaryBeforeWrite,
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '尾部衔接（仅作当轮前情）',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: context.inkSecondary),
                            ),
                          ),
                          if (settings.useTailAnchor) ...[
                            FrostedTapSurface(
                              pill: true,
                              fill: context.scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                              onPressed: settings.tailAnchorParagraphs > 1
                                  ? () => settings.setTailAnchorParagraphs(
                                      settings.tailAnchorParagraphs - 1,
                                    )
                                  : null,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                child: Text('−'),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: Text(
                                '${settings.tailAnchorParagraphs} 段',
                                style: AppTextStyle.caption2
                                    .of(context)
                                    .copyWith(color: context.accent),
                              ),
                            ),
                            FrostedTapSurface(
                              pill: true,
                              fill: context.scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                              onPressed: settings.tailAnchorParagraphs < 20
                                  ? () => settings.setTailAnchorParagraphs(
                                      settings.tailAnchorParagraphs + 1,
                                    )
                                  : null,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                child: Text('+'),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Switch(
                            value: settings.useTailAnchor,
                            onChanged: settings.setUseTailAnchor,
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
            if (widget.skillCards.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '叠加技能卡 / 样章（可选）',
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
                    for (final card in widget.skillCards)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FrostedTapSurface(
                          pill: true,
                          fill: _pickedSkillIds.contains(card.id)
                              ? context.accent.withValues(alpha: 0.16)
                              : context.scheme.surfaceContainerHighest
                                    .withValues(alpha: 0.55),
                          onPressed: () {
                            setState(() {
                              if (_pickedSkillIds.contains(card.id)) {
                                _pickedSkillIds.remove(card.id);
                              } else {
                                _pickedSkillIds.add(card.id);
                              }
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              card.title,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(
                                    color: _pickedSkillIds.contains(card.id)
                                        ? context.accent
                                        : context.inkSecondary,
                                    fontWeight:
                                        _pickedSkillIds.contains(card.id)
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
            ],
          ],
        ),
      ),
    );
  }

  Widget _wordChip(BuildContext context, int words, String label) {
    final selected = _targetWords == words;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FrostedTapSurface(
        pill: true,
        fill: selected
            ? context.accent.withValues(alpha: 0.16)
            : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        onPressed: () => _selectWordPreset(words),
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
      ),
    );
  }
}

// ------------------------------------------------------------ 阅读模式快速翻页栏

class _ReadQuickNavBar extends StatelessWidget {
  const _ReadQuickNavBar({
    required this.progress,
    required this.currentIndex,
    required this.totalChapters,
    required this.hasPrev,
    required this.hasNext,
    required this.onPageUp,
    required this.onPageDown,
    required this.onScrub,
    required this.onPrevChapter,
    required this.onNextChapter,
    required this.onOpenToc,
  });

  final ValueListenable<double> progress;
  final int currentIndex;
  final int totalChapters;
  final bool hasPrev;
  final bool hasNext;
  final VoidCallback onPageUp;
  final VoidCallback onPageDown;
  final ValueChanged<double> onScrub;
  final VoidCallback onPrevChapter;
  final VoidCallback onNextChapter;
  final VoidCallback onOpenToc;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final chapterTag = totalChapters > 0 && currentIndex >= 0
        ? '目录 · ${currentIndex + 1}/$totalChapters'
        : '章节目录';

    return FrostedBlurBar(
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: progress,
              builder: (context, value, _) {
                final pct = (value * 100).round();
                return Row(
                  children: [
                    _miniBtn(context, label: '上页', onTap: onPageUp),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Slider(
                          value: value.clamp(0.0, 1.0),
                          onChanged: onScrub,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '$pct%',
                        textAlign: TextAlign.right,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _miniBtn(context, label: '下页', onTap: onPageDown),
                  ],
                );
              },
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _chapterBtn(
                    context,
                    label: '上一章',
                    leading: const GlyphIcon(Glyphs.chevronBack, size: 14),
                    enabled: hasPrev,
                    onTap: onPrevChapter,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FrostedTapSurface(
                    pill: true,
                    fill: context.accent.withValues(alpha: 0.14),
                    onPressed: onOpenToc,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          GlyphIcon(
                            FotextGlyphs.shelf,
                            size: 13,
                            color: context.accent,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              chapterTag,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(
                                    color: context.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _chapterBtn(
                    context,
                    label: '下一章',
                    trailing: const GlyphIcon(Glyphs.chevronForward, size: 14),
                    enabled: hasNext,
                    onTap: onNextChapter,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniBtn(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
  }) => FrostedTapSurface(
    pill: true,
    fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
    onPressed: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(color: context.ink, fontWeight: FontWeight.w600),
      ),
    ),
  );

  Widget _chapterBtn(
    BuildContext context, {
    required String label,
    Widget? leading,
    Widget? trailing,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final fg = enabled ? context.ink : context.inkTertiary;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: FrostedTapSurface(
        pill: true,
        fill: context.cardFill,
        onPressed: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ?leading,
              if (leading != null) const SizedBox(width: 2),
              Text(
                label,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: fg, fontWeight: FontWeight.w500),
              ),
              if (trailing != null) const SizedBox(width: 2),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// 全书章节目录速跳弹层。
class _ChapterTocSheet extends StatelessWidget {
  const _ChapterTocSheet({
    required this.workspace,
    required this.currentChapterId,
  });

  final BookWorkspace workspace;
  final String currentChapterId;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 480),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '《${workspace.book.title}》目录 (${workspace.chapters.length} 章)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.headline.of(context, emphasized: true),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final vol in workspace.volumes) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                      child: Text(
                        vol.title,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: context.inkTertiary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    for (final ch in workspace.chaptersOf(vol.id))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: FrostedTapSurface(
                          radius: AppCorner.md,
                          fill: ch.id == currentChapterId
                              ? context.accent.withValues(alpha: 0.14)
                              : const Color(0x00000000),
                          onPressed: () => Navigator.of(context).pop(ch),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        ch.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyle.subheadline
                                            .of(context)
                                            .copyWith(
                                              color: ch.id == currentChapterId
                                                  ? context.accent
                                                  : context.ink,
                                              fontWeight:
                                                  ch.id == currentChapterId
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                            ),
                                      ),
                                      if (ch.summary.trim().isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          ch.summary.trim(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyle.caption2
                                              .of(context)
                                              .copyWith(
                                                color: context.inkTertiary,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${formatCount(ch.wordCount)} 字',
                                  style: AppTextStyle.caption2
                                      .of(context)
                                      .copyWith(color: context.inkTertiary),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶栏的「写作 | 阅读」物理弹簧胶囊：两格，滑块跟着当前形态走。
class ModePill extends StatelessWidget {
  const ModePill({super.key, required this.readMode, required this.onTap});

  final bool readMode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final disabled = context.disableAnimations;
    final foreground = readMode ? context.scheme.onPrimary : context.accent;
    return FrostedTapSurface(
      pill: true,
      onPressed: onTap,
      fill: readMode ? context.accent : context.accent.withValues(alpha: 0.14),
      child: SizedBox(
        height: 30,
        width: 64,
        child: AnimatedSwitcher(
          duration: disabled
              ? Duration.zero
              : const Duration(milliseconds: 220),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.9, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: Center(
            key: ValueKey(readMode),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlyphIcon(
                  readMode ? FotextGlyphs.read : FotextGlyphs.write,
                  size: 12,
                  color: foreground,
                ),
                const SizedBox(width: 3),
                Text(
                  readMode ? '阅读' : '写作',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: foreground, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WriteView extends StatelessWidget {
  const _WriteView({
    required this.controller,
    required this.focus,
    required this.undo,
    required this.scroll,
    required this.reviewCardKey,
    required this.words,
    required this.baseWords,
    required this.chapter,
    required this.prevChapter,
    required this.hasNextChapter,
    this.review,
    this.summaryAutoSaved = false,
    this.pendingCheckpoint,
    this.onRestoreCheckpoint,
    this.onDismissCheckpoint,
    this.findBar,
    required this.onAdopt,
    required this.onInsert,
    required this.onRetry,
    required this.onContinue,
    required this.onDiscard,
    required this.onStop,
    required this.onAiTitle,
    required this.onOpenSynopsis,
    required this.onQuickSummarize,
    required this.onContinueFromPrev,
    required this.onNextChapter,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final UndoHistoryController undo;
  final ScrollController scroll;
  final GlobalKey reviewCardKey;
  final ValueListenable<int> words;
  final int baseWords;
  final Chapter? chapter;
  final Chapter? prevChapter;
  final bool hasNextChapter;
  final AiSuggestion? review;
  final bool summaryAutoSaved;
  final GenerationCheckpoint? pendingCheckpoint;
  final VoidCallback? onRestoreCheckpoint;
  final VoidCallback? onDismissCheckpoint;
  final Widget? findBar;
  final VoidCallback onAdopt;
  final VoidCallback onInsert;
  final VoidCallback onRetry;
  final VoidCallback onContinue;
  final VoidCallback onDiscard;
  final VoidCallback onStop;
  final VoidCallback onAiTitle;
  final VoidCallback onOpenSynopsis;
  final VoidCallback onQuickSummarize;
  final VoidCallback onContinueFromPrev;
  final VoidCallback onNextChapter;

  Widget _buildDividerLabel(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 10),
    child: Row(
      children: [
        Text(
          label,
          style: AppTextStyle.caption2
              .of(context)
              .copyWith(color: context.inkTertiary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 0.5,
            color: context.scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ],
    ),
  );

  Widget _buildReviewCard(AiSuggestion review) => KeyedSubtree(
    key: reviewCardKey,
    child: DiffReviewCard(
      suggestion: review,
      summaryAutoSaved: summaryAutoSaved,
      showModelSwitch: true,
      onAdopt: onAdopt,
      onInsert: onInsert,
      onRetry: onRetry,
      onContinue: onContinue,
      onDiscard: onDiscard,
      onStop: onStop,
      onEditSummary: onOpenSynopsis,
      onNextChapter: onNextChapter,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final style = ParagraphStyleScope.of(context);
    final review = this.review;
    final hasBody = controller.text.trim().isNotEmpty;
    final chapter = this.chapter;
    final prev = prevChapter;
    final hasPrevSummary = prev != null && prev.summary.trim().isNotEmpty;
    final reviewAfterBody =
        review != null &&
        hasBody &&
        (review.kind == AiTaskKind.continueWriting ||
            (review.kind == AiTaskKind.custom && review.target.isEmpty));

    return Stack(
      fit: StackFit.expand,
      children: [
        ScrollBackToTopOverlay(
          controller: scroll,
          child: Scrollbar(
            key: const ValueKey('chapter-editor-write-scrollbar'),
            controller: scroll,
            thumbVisibility: true,
            padding: const EdgeInsets.only(top: 4, bottom: 56),
            child: SingleChildScrollView(
              controller: scroll,
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding,
                pageTopInset(context),
                context.pageHorizontalPadding,
                pageBottomInset(context) + 120,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (findBar != null) ...[findBar!, const SizedBox(height: 10)],
                  if (pendingCheckpoint != null && review == null) ...[
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                      decoration: ShapeDecoration(
                        color: context.accent.withValues(alpha: 0.1),
                        shape: AppShape.all(context.corner(AppCorner.lg)),
                      ),
                      child: Row(
                        children: [
                          GlyphIcon(
                            FotextGlyphs.history,
                            size: 15,
                            color: context.accent,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              pendingCheckpoint!.interrupted
                                  ? '发现上次中断的 AI 草稿（${countWords(pendingCheckpoint!.text)} 字）'
                                  : '发现上次未采纳的 AI 草稿（${countWords(pendingCheckpoint!.text)} 字）',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: context.accent),
                            ),
                          ),
                          TextButton(
                            onPressed: onRestoreCheckpoint,
                            child: const Text('恢复'),
                          ),
                          TextButton(
                            onPressed: onDismissCheckpoint,
                            child: const Text('丢弃'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  // 整章生成 / 润色 / 总结仍置顶展示；续写与文末自由写作紧跟前一段正文之后出现。
                  if (review != null && !reviewAfterBody) ...[
                    _buildReviewCard(review),
                    if (hasBody) _buildDividerLabel(context, '当前原稿'),
                  ] else if (chapter != null) ...[
                    _ChapterMetaStrip(
                      chapter: chapter,
                      hasBody: hasBody,
                      hasNextChapter: hasNextChapter,
                      onAiTitle: onAiTitle,
                      onOpenSynopsis: onOpenSynopsis,
                      onQuickSummarize: onQuickSummarize,
                      onNextChapter: onNextChapter,
                    ),
                    if (!hasBody && hasPrevSummary) ...[
                      const SizedBox(height: 8),
                      _PrevSynopsisBridgeCard(
                        prevChapter: prev,
                        onContinue: onContinueFromPrev,
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                  if (review == null || hasBody)
                    TextField(
                      controller: controller,
                      focusNode: focus,
                      undoController: undo,
                      expands: false,
                      minLines: reviewAfterBody
                          ? 1
                          : (review != null ? 4 : 12),
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      style: style.bodyStyle(context),
                      decoration: InputDecoration.collapsed(
                        hintText: hasPrevSummary
                            ? '已接入上一章梗概：点击上方「按上章续写」或下方任意 AI 功能，输入要求与字数即可开写本章…'
                            : '纯 AI 写作模式：点击下方任意 AI 功能，输入你的写作要求并限定字数即可生成正文…',
                      ),
                    ),
                  if (review != null && reviewAfterBody) ...[
                    _buildDividerLabel(context, '接续上文生成'),
                    _buildReviewCard(review),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (review == null)
          Positioned(
            right: context.pageHorizontalPadding,
            bottom: pageBottomInset(context) + 8,
            child: ValueListenableBuilder<int>(
              valueListenable: words,
              builder: (context, value, _) =>
                  _WordPill(words: value, delta: value - baseWords),
            ),
          ),
      ],
    );
  }
}

/// 本章正文内联查找与替换条。
class _FindReplaceBar extends StatelessWidget {
  const _FindReplaceBar({
    required this.findCtrl,
    required this.replaceCtrl,
    required this.hitIndex,
    required this.hitCount,
    required this.onPrev,
    required this.onNext,
    required this.onReplace,
    required this.onReplaceAll,
    required this.onClose,
  });

  final TextEditingController findCtrl;
  final TextEditingController replaceCtrl;
  final int hitIndex;
  final int hitCount;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onReplace;
  final VoidCallback onReplaceAll;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final counter = findCtrl.text.isEmpty
        ? ''
        : (hitCount == 0 ? '0/0' : '${hitIndex + 1}/$hitCount');
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: findCtrl,
                  autofocus: findCtrl.text.isEmpty,
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    hintText: '查找本章正文…',
                  ),
                ),
              ),
              if (counter.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    counter,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                ),
              IconButton(
                icon: const GlyphIcon(FotextGlyphs.chevronUp, size: 16),
                onPressed: hitCount > 0 ? onPrev : null,
                tooltip: '上一处',
              ),
              IconButton(
                icon: const GlyphIcon(Glyphs.chevronDown, size: 16),
                onPressed: hitCount > 0 ? onNext : null,
                tooltip: '下一处',
              ),
              IconButton(
                icon: const GlyphIcon(Glyphs.close, size: 17),
                onPressed: onClose,
                tooltip: '关闭查找',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: replaceCtrl,
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    hintText: '替换为…',
                  ),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: hitCount > 0 ? onReplace : null,
                child: const Text('替换'),
              ),
              TextButton(
                onPressed: hitCount > 0 ? onReplaceAll : null,
                child: const Text('全部'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 写作页顶部的紧凑章节属性卡：本章梗概 + AI 标题 + AI 总结 + 写下一章。
class _ChapterMetaStrip extends StatelessWidget {
  const _ChapterMetaStrip({
    required this.chapter,
    required this.hasBody,
    required this.hasNextChapter,
    required this.onAiTitle,
    required this.onOpenSynopsis,
    required this.onQuickSummarize,
    required this.onNextChapter,
  });

  final Chapter chapter;
  final bool hasBody;
  final bool hasNextChapter;
  final VoidCallback onAiTitle;
  final VoidCallback onOpenSynopsis;
  final VoidCallback onQuickSummarize;
  final VoidCallback onNextChapter;

  @override
  Widget build(BuildContext context) {
    final summary = chapter.summary.trim();
    final showNext = hasBody || summary.isNotEmpty || hasNextChapter;
    return FrostedCard(
      onPressed: onOpenSynopsis,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(FotextGlyphs.lore, size: 14, color: context.accent),
              const SizedBox(width: 5),
              Text(
                '本章梗概',
                style: AppTextStyle.caption1.of(context, emphasized: true),
              ),
              if (summary.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  '${countWords(summary)} 字',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkTertiary),
                ),
              ],
              const Spacer(),
              Text(
                summary.isEmpty ? '点击编辑' : '查看 / 编辑',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkTertiary),
              ),
              const SizedBox(width: 2),
              GlyphIcon(
                Glyphs.chevronForward,
                size: 12,
                color: context.inkTertiary,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            summary.isEmpty
                ? '尚未写入本章梗概 · 点「AI 总结梗概」自动总结并写入，续写下一章时自动带入'
                : summary,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  color: summary.isEmpty
                      ? context.inkTertiary
                      : context.inkSecondary,
                  height: 1.45,
                ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _miniChip(
                context,
                label: 'AI 生成标题',
                glyph: FotextGlyphs.spark,
                onTap: onAiTitle,
              ),
              _miniChip(
                context,
                label: summary.isEmpty ? 'AI 总结梗概' : '重新总结梗概',
                glyph: FotextGlyphs.ai,
                accent: summary.isEmpty && hasBody,
                onTap: onQuickSummarize,
              ),
              if (showNext)
                _miniChip(
                  context,
                  label: hasNextChapter ? '写下一章 →' : '新建下一章 →',
                  accent: summary.isNotEmpty,
                  onTap: onNextChapter,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniChip(
    BuildContext context, {
    required String label,
    Glyph? glyph,
    bool accent = false,
    required VoidCallback onTap,
  }) {
    final fg = accent ? context.accent : context.inkSecondary;
    return FrostedTapSurface(
      pill: true,
      fill: accent
          ? context.accent.withValues(alpha: 0.14)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (glyph != null) ...[
              GlyphIcon(glyph, size: 11, color: fg),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(
                    color: fg,
                    fontWeight: accent ? FontWeight.w600 : FontWeight.w500,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空新章顶部的「承接上一章梗概」桥接卡：一眼看见前情并一键续写。
class _PrevSynopsisBridgeCard extends StatelessWidget {
  const _PrevSynopsisBridgeCard({
    required this.prevChapter,
    required this.onContinue,
  });

  final Chapter prevChapter;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 10),
      decoration: ShapeDecoration(
        color: context.accent.withValues(alpha: 0.08),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(context.corner(AppCorner.lg)),
          side: BorderSide(
            color: context.accent.withValues(alpha: 0.22),
            width: 0.6,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '已承接上章梗概 · ${prevChapter.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(
                        color: context.accent,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              const SizedBox(width: 8),
              FrostedTapSurface(
                pill: true,
                fill: context.accent,
                onPressed: onContinue,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  child: Text(
                    '按上章续写',
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(
                          color: context.scheme.onPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            prevChapter.summary.trim(),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _WordPill extends StatelessWidget {
  const _WordPill({required this.words, required this.delta});

  final int words;
  final int delta;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: ShapeDecoration(
          color: context.scheme.surfaceContainerHighest.withValues(alpha: 0.72),
          shape: AppShape.all(context.corner(AppCorner.full)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${formatCount(words)} 字',
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.inkSecondary),
            ),
            if (delta != 0) ...[
              const SizedBox(width: 6),
              Text(
                delta > 0 ? '+$delta' : '$delta',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(
                      color: delta > 0 ? context.accent : context.inkTertiary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReadView extends StatelessWidget {
  const _ReadView({
    required this.text,
    required this.scroll,
    required this.chromeHidden,
    required this.sentences,
    required this.paragraphKeys,
    required this.appended,
    required this.nextChapters,
    required this.onLongPress,
    required this.onOpenNext,
    required this.onTapCenter,
    required this.onPageUp,
    required this.onPageDown,
    required this.onReachEnd,
  });

  final String text;
  final ScrollController scroll;
  final ValueListenable<bool> chromeHidden;
  final List<Annotation> sentences;
  final Map<int, GlobalKey> paragraphKeys;
  final List<Chapter> appended;
  final List<Chapter> nextChapters;
  final void Function(int index, String paragraph) onLongPress;
  final void Function(Chapter chapter) onOpenNext;
  final VoidCallback onTapCenter;
  final VoidCallback onPageUp;
  final VoidCallback onPageDown;
  final VoidCallback onReachEnd;

  @override
  Widget build(BuildContext context) {
    final style = ParagraphStyleScope.of(context);
    final paragraphs = splitParagraphs(text);
    final notes = <int, List<Annotation>>{};
    for (final note in sentences) {
      if (note.resolved) continue;
      notes.putIfAbsent(note.paragraphIndex, () => []).add(note);
    }
    return ScrollBackToTopOverlay(
      controller: scroll,
      hiddenChromeListenable: chromeHidden,
      child: LayoutBuilder(
        builder: (context, constraints) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 左 28% 向上快翻、右 28% 向下快翻、中间 44% 显隐顶栏与快速翻页底栏。
          onTapUp: (details) {
            final width = constraints.maxWidth;
            final dx = details.localPosition.dx;
            if (width > 0 && dx < width * 0.28) {
              onPageUp();
            } else if (width > 0 && dx > width * 0.72) {
              onPageDown();
            } else {
              onTapCenter();
            }
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.extentAfter < 200) onReachEnd();
              return false;
            },
            child: ListView(
            controller: scroll,
            padding: EdgeInsets.fromLTRB(
              context.pageHorizontalPadding + 4,
              context.appBarInset + 12,
              context.pageHorizontalPadding + 4,
              pageBottomInset(context) + 120,
            ),
            children: [
              if (paragraphs.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 48),
                  child: Text(
                    '这一章还没有正文，点右上角「阅读」切回纯 AI 写作态即可生成。',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: context.inkTertiary),
                  ),
                ),
              for (var index = 0; index < paragraphs.length; index++)
                GestureDetector(
                  key: paragraphKeys.putIfAbsent(index, GlobalKey.new),
                  behavior: HitTestBehavior.opaque,
                  onLongPress: () => onLongPress(index, paragraphs[index]),
                  child: Padding(
                    padding: EdgeInsets.only(bottom: style.paragraphSpacing + 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          style.firstLineIndent
                              ? '　　${paragraphs[index]}'
                              : paragraphs[index],
                          style: style.bodyStyle(context),
                        ),
                        if (notes[index] case final list? when list.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final note in list)
                                  FrostedTag(
                                    label:
                                        '${note.kind == AnnotationKind.foreshadow ? '⚡' : '🔧'} ${note.body}',
                                    color: note.kind == AnnotationKind.foreshadow
                                        ? context.scheme.tertiary
                                        : context.scheme.error,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              for (final chapter in appended) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 18, bottom: 10),
                  child: Text(chapter.title, style: style.headingStyle(context)),
                ),
                for (final paragraph in splitParagraphs(chapter.content))
                  Padding(
                    padding: EdgeInsets.only(bottom: style.paragraphSpacing + 4),
                    child: Text(
                      style.firstLineIndent ? '　　$paragraph' : paragraph,
                      style: style.bodyStyle(context),
                    ),
                  ),
              ],
              if (nextChapters.isNotEmpty)
                FrostedCard(
                  onPressed: () => onOpenNext(nextChapters.first),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '下一章',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: context.inkSecondary),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              nextChapters.first.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.headline.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlyphIcon(
                        Glyphs.chevronForward,
                        size: 18,
                        color: context.inkTertiary,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}
