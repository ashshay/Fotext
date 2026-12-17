import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/context_packer.dart';
import '../core/llm/llm_client.dart';
import '../core/llm/provider_models.dart';
import '../core/st/regex_pipeline.dart';
import '../data/draft_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../data/store.dart';

/// 跟书走的写作共创多轮对话控制器。
///
/// * 持久化到 [FotextStore.bookChatMessages]，切章不丢失；
/// * 按 `chapterId` 供 UI 分组折叠，默认展开当前所在章、收起历史章并记住手动状态；
/// * 发送给模型时仅携带每条消息的当前生效候选 [BookChatMessage.activeText]，
///   重新生成不会导致上下文堆积；
/// * 稳定书籍前缀以 `cacheable: true` 的 system 消息发送，便于 Anthropic 等命中缓存；
/// * 复用 0.5s 本地断流检查点、3 分钟无有效输出超时与非流式接收设置。
class BookChatController extends ChangeNotifier {
  BookChatController({
    required this.store,
    required this.llm,
    required this.settings,
    this.idleTimeout = defaultLlmIdleTimeout,
    this.checkpointInterval = const Duration(milliseconds: 500),
    this.maxHistoryMessages = 24,
  });

  final FotextStore store;
  final LlmClient llm;
  final FotextSettings settings;
  final Duration idleTimeout;
  final Duration checkpointInterval;
  final int maxHistoryMessages;

  String _bookId = '';
  String _activeChapterId = '';
  List<BookChatMessage> _messages = const [];
  final Map<String, bool> _manualCollapse = <String, bool>{};
  List<ContextBlock> _lastBlocks = const [];
  GenerationCheckpoint? _pendingCheckpoint;
  LlmCancelToken? _cancel;
  DateTime _lastCheckpointAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _loading = false;
  bool _busy = false;
  String _streamingMessageId = '';
  String _error = '';

  String get bookId => _bookId;
  String get activeChapterId => _activeChapterId;
  List<BookChatMessage> get messages => _messages;
  List<ContextBlock> get lastBlocks => _lastBlocks;
  GenerationCheckpoint? get pendingCheckpoint => _pendingCheckpoint;
  bool get loading => _loading;
  bool get busy => _busy;
  String get streamingMessageId => _streamingMessageId;
  String get error => _error;

  String get _ckptScope => _bookId.isEmpty ? '' : 'book_chat:$_bookId';

  /// 该章节分组是否处于收起状态（默认：非当前章收起，当前章展开）。
  bool isGroupCollapsed(String chapterId) {
    final override = _manualCollapse[chapterId];
    if (override != null) return override;
    return chapterId != _activeChapterId;
  }

  void toggleGroup(String chapterId) {
    _manualCollapse[chapterId] = !isGroupCollapsed(chapterId);
    notifyListeners();
  }

  void focusChapter(String chapterId) {
    if (_activeChapterId == chapterId) return;
    _activeChapterId = chapterId;
    // 切到新章时若用户未手动收起，则默认展开。
    if (_manualCollapse[chapterId] == true) {
      _manualCollapse.remove(chapterId);
    }
    notifyListeners();
  }

  Future<void> load(String bookId, {String? activeChapterId}) async {
    _bookId = bookId;
    if (activeChapterId != null) _activeChapterId = activeChapterId;
    _loading = true;
    _error = '';
    notifyListeners();
    final loaded = await store.bookChatMessages(bookId);
    if (_bookId != bookId) return;
    _messages = loaded;
    _pendingCheckpoint = _ckptScope.isEmpty
        ? null
        : settings.drafts.readCheckpoint(_ckptScope);
    _loading = false;
    notifyListeners();
  }

  int _nextSeq() => _messages.isEmpty ? 0 : _messages.last.seq + 1;

  Future<void> send(
    String rawText, {
    required Chapter chapter,
    required ContextPack pack,
  }) async {
    final text = rawText.trim();
    if (text.isEmpty || _busy || _bookId.isEmpty) return;
    _activeChapterId = chapter.id;
    _manualCollapse.remove(chapter.id);
    _error = '';
    final now = DateTime.now().millisecondsSinceEpoch;
    final userMsg = BookChatMessage(
      id: newId('bcm'),
      bookId: _bookId,
      chapterId: chapter.id,
      chapterTitle: chapter.title,
      seq: _nextSeq(),
      role: 'user',
      swipes: [text],
      swipeIndex: 0,
      reasoningSwipes: const [''],
      createdAt: now,
      updatedAt: now,
    );
    await store.saveBookChatMessage(userMsg);
    _messages = [..._messages, userMsg];
    notifyListeners();
    await _runAssistant(chapter: chapter, pack: pack, historyEndSeq: userMsg.seq);
  }

  /// 编辑某条用户消息并截断其后楼层后重新发送。
  Future<void> editAndResend(
    BookChatMessage userMsg,
    String newText, {
    required Chapter chapter,
    required ContextPack pack,
  }) async {
    final clean = newText.trim();
    if (clean.isEmpty || _busy || !userMsg.isUser) return;
    _error = '';
    await store.deleteBookChatMessagesFromSeq(_bookId, userMsg.seq + 1);
    final updated = userMsg
        .withActiveText(clean)
        .copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch);
    await store.saveBookChatMessage(updated);
    _messages = [
      for (final m in _messages)
        if (m.seq < userMsg.seq) m else if (m.id == userMsg.id) updated,
    ];
    notifyListeners();
    await _runAssistant(chapter: chapter, pack: pack, historyEndSeq: updated.seq);
  }

  /// 为某条助手回复追加一个新候选（Swipe）；失败且无输出时保留原生效版本。
  Future<void> regenerate(
    BookChatMessage assistantMsg, {
    required Chapter chapter,
    required ContextPack pack,
  }) async {
    if (_busy || assistantMsg.isUser) return;
    _error = '';
    await _runAssistant(
      chapter: chapter,
      pack: pack,
      historyEndSeq: assistantMsg.seq - 1,
      appendSwipeTo: assistantMsg,
    );
  }

  Future<void> swipe(BookChatMessage msg, int targetIndex) async {
    if (_busy || msg.isUser) return;
    final clamped = targetIndex.clamp(0, msg.swipeCount - 1);
    if (clamped == msg.safeSwipeIndex) return;
    final updated = msg.copyWith(
      swipeIndex: clamped,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveBookChatMessage(updated);
    _messages = [for (final m in _messages) m.id == updated.id ? updated : m];
    notifyListeners();
  }

  Future<void> deleteMessage(BookChatMessage msg) async {
    if (_busy) return;
    await store.deleteBookChatMessage(msg.id);
    _messages = _messages.where((m) => m.id != msg.id).toList();
    notifyListeners();
  }

  Future<void> clearAll() async {
    stop();
    if (_bookId.isEmpty) return;
    await store.clearBookChat(_bookId);
    if (_ckptScope.isNotEmpty) {
      await settings.drafts.removeCheckpoint(_ckptScope);
    }
    _messages = const [];
    _manualCollapse.clear();
    _pendingCheckpoint = null;
    _error = '';
    notifyListeners();
  }

  Future<void> restoreCheckpoint(Chapter chapter) async {
    final ckpt = _pendingCheckpoint;
    if (ckpt == null || _bookId.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final restored = BookChatMessage(
      id: newId('bcm'),
      bookId: _bookId,
      chapterId: chapter.id,
      chapterTitle: chapter.title,
      seq: _nextSeq(),
      role: 'assistant',
      swipes: [ckpt.text],
      swipeIndex: 0,
      reasoningSwipes: [ckpt.reasoning],
      model: ckpt.model,
      interrupted: true,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveBookChatMessage(restored);
    await settings.drafts.removeCheckpoint(_ckptScope);
    _messages = [..._messages, restored];
    _pendingCheckpoint = null;
    notifyListeners();
  }

  Future<void> discardCheckpoint() async {
    _pendingCheckpoint = null;
    if (_ckptScope.isNotEmpty) {
      await settings.drafts.removeCheckpoint(_ckptScope);
    }
    notifyListeners();
  }

  void stop() {
    _cancel?.cancel('user');
  }

  Future<void> _runAssistant({
    required Chapter chapter,
    required ContextPack pack,
    required int historyEndSeq,
    BookChatMessage? appendSwipeTo,
  }) async {
    final route = settings.modelRoute.effectiveFor(ModelRouteSlot.chat);
    if (route.isEmpty) {
      _error = '还没有配置${ModelRouteSlot.chat.label}：请点击上方模型胶囊或在「我的 → AI 服务商与模型」填 Key';
      notifyListeners();
      return;
    }

    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;
    _busy = true;
    _error = '';
    _pendingCheckpoint = null;
    _lastBlocks = pack.blocks;
    final modelName = RouteTarget.parse(route)?.model ?? route;

    // 仅携带历史消息的当前生效候选，避免废弃候选堆积膨胀 token。
    final history = _messages
        .where((m) => m.seq <= historyEndSeq && m.activeText.trim().isNotEmpty)
        .toList(growable: false);
    final recent = history.length > maxHistoryMessages
        ? history.sublist(history.length - maxHistoryMessages)
        : history;

    final systemPrompt =
        '${pack.system}\n\n'
        '## 对话协作模式\n'
        '你正在「跟书走的写作共创对话」中与作者讨论小说《${_bookTitleHint(pack)}》与当前章节「${chapter.title}」。\n'
        '可以讨论剧情走向、人物动机、查吃书漏洞、起梗概或直接起草正文；如果作者要求直接写正文或梗概，请直接输出干净内容便于一键写入章节。';

    final llmMessages = <LlmMessage>[
      // 挂上 cacheable 标记，让 Anthropic 等协议缓存稳定书籍设定前缀。
      LlmMessage(LlmRole.system, systemPrompt, cacheable: true),
      for (final m in recent)
        LlmMessage(
          m.isUser ? LlmRole.user : LlmRole.assistant,
          m.activeText,
        ),
    ];
    final lastUserText = recent.isNotEmpty && recent.last.isUser
        ? recent.last.activeText
        : '';

    final now = DateTime.now().millisecondsSinceEpoch;
    BookChatMessage targetMsg;
    if (appendSwipeTo != null) {
      targetMsg = appendSwipeTo.appendSwipe('', reasoning: '');
      _messages = [
        for (final m in _messages) m.id == targetMsg.id ? targetMsg : m,
      ];
    } else {
      targetMsg = BookChatMessage(
        id: newId('bcm'),
        bookId: _bookId,
        chapterId: chapter.id,
        chapterTitle: chapter.title,
        seq: _nextSeq(),
        role: 'assistant',
        swipes: const [''],
        swipeIndex: 0,
        reasoningSwipes: const [''],
        model: modelName,
        createdAt: now,
        updatedAt: now,
      );
      _messages = [..._messages, targetMsg];
    }
    _streamingMessageId = targetMsg.id;
    notifyListeners();

    final rawDelta = StringBuffer();
    final rawReason = StringBuffer();
    var usage = const LlmChunk();
    var timedOut = false;

    void maybeCheckpoint(String body, String reasoning, {bool force = false}) {
      if (_ckptScope.isEmpty) return;
      if (body.trim().isEmpty && reasoning.trim().isEmpty) return;
      final ts = DateTime.now();
      if (!force && ts.difference(_lastCheckpointAt) < checkpointInterval) {
        return;
      }
      _lastCheckpointAt = ts;
      unawaited(
        settings.drafts.saveCheckpoint(
          GenerationCheckpoint(
            scopeKey: _ckptScope,
            kind: 'book_chat',
            text: body,
            reasoning: reasoning,
            model: modelName,
            interrupted: true,
            updatedAt: ts.millisecondsSinceEpoch,
          ),
        ),
      );
    }

    try {
      final level = settings.thinkingLevel;
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            messages: llmMessages,
            temperature: level.enabled ? null : settings.temperature,
            maxTokens: settings.maxTokens > 0 ? settings.maxTokens : null,
            thinkingLevel: level,
            sampling: const LlmSamplingParams(geminiSafetyOff: true),
            stream: !settings.aiNonStreaming,
          ),
          cancelToken: cancel,
        ),
        timeout: idleTimeout,
        cancelToken: cancel,
        onTimeout: () => timedOut = true,
      );
      await for (final chunk in stream) {
        if (cancel.isCancelled && !timedOut) break;
        if (chunk.error != null) {
          _error = chunk.error!;
          usage = usage.merge(chunk);
          break;
        }
        if (chunk.delta.isNotEmpty) rawDelta.write(chunk.delta);
        if (chunk.reasoning.isNotEmpty) rawReason.write(chunk.reasoning);
        usage = usage.merge(chunk);
        final split = RegexPipeline.extractThinkingTags(
          rawDelta.toString(),
          streaming: !chunk.done,
        );
        final reason = _join(rawReason.toString(), split.thinking);
        targetMsg = targetMsg.withActiveText(split.body, reasoning: reason);
        _messages = [
          for (final m in _messages) m.id == targetMsg.id ? targetMsg : m,
        ];
        maybeCheckpoint(split.body, reason);
        notifyListeners();
      }
    } on Object catch (err) {
      _error = '$err';
    }

    final finalSplit = RegexPipeline.extractThinkingTags(
      rawDelta.toString(),
      streaming: false,
    );
    final finalText = finalSplit.body;
    final finalReason = _join(rawReason.toString(), finalSplit.thinking);
    final interrupted = cancel.isCancelled || timedOut || _error.isNotEmpty;
    final hasAny = finalText.trim().isNotEmpty || finalReason.trim().isNotEmpty;
    if (_ckptScope.isNotEmpty) {
      unawaited(settings.drafts.removeCheckpoint(_ckptScope));
    }

    if (!hasAny && interrupted) {
      if (appendSwipeTo != null) {
        _messages = [
          for (final m in _messages) m.id == appendSwipeTo.id ? appendSwipeTo : m,
        ];
      } else {
        _messages = _messages.where((m) => m.id != targetMsg.id).toList();
      }
    } else {
      targetMsg = targetMsg
          .withActiveText(finalText, reasoning: finalReason)
          .copyWith(
            model: modelName,
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            cachedTokens: usage.cachedTokens,
            systemSent: systemPrompt,
            userSent: lastUserText,
            interrupted: interrupted,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          );
      await store.saveBookChatMessage(targetMsg);
      _messages = [
        for (final m in _messages) m.id == targetMsg.id ? targetMsg : m,
      ];
    }
    _busy = false;
    _streamingMessageId = '';
    notifyListeners();
  }

  static String _join(String a, String b) {
    final ta = a.trim();
    final tb = b.trim();
    if (ta.isEmpty) return tb;
    if (tb.isEmpty) return ta;
    return '$ta\n\n$tb';
  }

  static String _bookTitleHint(ContextPack pack) {
    for (final b in pack.blocks) {
      if (b.kind == ContextBlockKind.bookMeta) {
        final match = RegExp(r'书名：(.+)').firstMatch(b.content);
        if (match != null) return match.group(1)!.trim();
      }
    }
    return '当前作品';
  }

  @override
  void dispose() {
    if (_busy && _ckptScope.isNotEmpty && _streamingMessageId.isNotEmpty) {
      final current = _messages
          .where((m) => m.id == _streamingMessageId)
          .firstOrNull;
      if (current != null &&
          (current.activeText.trim().isNotEmpty ||
              current.activeReasoning.trim().isNotEmpty)) {
        unawaited(
          settings.drafts.saveCheckpoint(
            GenerationCheckpoint(
              scopeKey: _ckptScope,
              kind: 'book_chat',
              text: current.activeText,
              reasoning: current.activeReasoning,
              model: current.model,
              interrupted: true,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );
      }
    }
    _cancel?.cancel('dispose');
    super.dispose();
  }
}
