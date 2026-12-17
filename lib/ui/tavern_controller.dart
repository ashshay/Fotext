import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/context_packer.dart' show estimateTokens;
import '../core/llm/llm_client.dart';
import '../core/llm/provider_models.dart';
import '../core/st/macro_engine.dart';
import '../core/st/prompt_assembler.dart';
import '../core/st/regex_pipeline.dart';
import '../core/st/slash_commands.dart';
import '../data/draft_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../data/st_models.dart';
import '../data/tavern_repo.dart';

/// 酒馆聊天室状态控制器：驱动流式回复、Swipes 切换、续写/代写、斜杠命令、
/// 群聊发言调度、分支、滚动摘要与实时 Prompt 检视。
class TavernChatController extends ChangeNotifier {
  TavernChatController({
    required this.repo,
    required this.llm,
    required this.settings,
    this.idleTimeout = defaultLlmIdleTimeout,
  });

  final TavernRepo repo;
  final LlmClient llm;
  final FotextSettings settings;
  final Duration idleTimeout;

  StChat? _chat;
  StCharacter? _character;
  StGroup? _group;
  List<StCharacter> _groupMembers = const [];
  StPersona _persona = const StPersona(id: 'default-persona', name: '旅人');
  StPreset _preset = builtinStPresets.first;
  List<StMessage> _messages = const [];
  List<StRegexScript> _regexScripts = const [];
  List<StQuickReply> _quickReplies = const [];
  AssembledPrompt? _lastPrompt;

  LlmCancelToken? _cancel;
  bool _loading = true;
  bool _busy = false;
  String _streamingMessageId = '';
  String _error = '';
  String _toastMessage = '';
  String _activeExpressionPath = '';
  LlmChunk _lastUsage = const LlmChunk();
  GenerationCheckpoint? _pendingCheckpoint;
  DateTime _lastCheckpointAt = DateTime.fromMillisecondsSinceEpoch(0);

  StChat? get chat => _chat;
  StCharacter? get character => _character;
  StGroup? get group => _group;
  List<StCharacter> get groupMembers => _groupMembers;
  StPersona get persona => _persona;
  StPreset get preset => _preset;
  List<StMessage> get messages => _messages;
  List<StRegexScript> get regexScripts => _regexScripts;
  List<StQuickReply> get quickReplies => _quickReplies;
  AssembledPrompt? get lastPrompt => _lastPrompt;
  bool get loading => _loading;
  bool get busy => _busy;
  String get streamingMessageId => _streamingMessageId;
  String get error => _error;
  String get activeExpressionPath => _activeExpressionPath;
  LlmChunk get lastUsage => _lastUsage;
  GenerationCheckpoint? get pendingCheckpoint => _pendingCheckpoint;

  bool get isGroup => _group != null;

  /// 消费一次性提示文案（给 UI 弹 Toast）。
  String consumeToast() {
    final msg = _toastMessage;
    _toastMessage = '';
    return msg;
  }

  void _emitToast(String msg) {
    _toastMessage = msg;
    notifyListeners();
  }

  Future<void> loadChat(String chatId) async {
    _loading = true;
    _error = '';
    notifyListeners();

    final chat = await repo.chat(chatId);
    if (chat == null) {
      _chat = null;
      _loading = false;
      _error = '找不到这条对话记录';
      notifyListeners();
      return;
    }

    _chat = chat;
    if (chat.isGroup) {
      _group = await repo.group(chat.groupId);
      final allChars = await repo.characters();
      final byId = {for (final c in allChars) c.id: c};
      _groupMembers = [
        for (final id in _group?.memberIds ?? const <String>[])
          if (byId.containsKey(id)) byId[id]!,
      ];
      _character = _groupMembers.isNotEmpty ? _groupMembers.first : null;
    } else {
      _group = null;
      _groupMembers = const [];
      _character = await repo.character(chat.characterId);
    }

    _persona = await repo.resolvePersona(
      personaId: chat.personaId,
      characterId: _character?.id,
      globalDefaultId: settings.tavernPersonaId,
    );
    _preset = await repo.resolvePreset(
      chatPresetId: chat.presetId,
      globalId: settings.tavernPresetId,
    );
    _messages = await repo.messages(chat.id);
    _pendingCheckpoint = settings.drafts.readCheckpoint('tavern:${chat.id}');
    _regexScripts = await repo.activeRegexFor(_character?.id ?? '');
    _quickReplies = (await repo.quickReplies())
        .where((q) => q.enabled)
        .toList(growable: false);
    _loading = false;
    notifyListeners();
  }

  Future<void> refreshMeta() async {
    final c = _chat;
    if (c == null) return;
    await loadChat(c.id);
  }

  /// 发送用户输入（自动拦截并执行斜杠指令）。
  ///
  /// 返回可选需要回填进输入框的文本（如 `/impersonate` 代写结果）。
  Future<String?> sendUserMessage(String raw) async {
    final chat = _chat;
    if (chat == null || _busy) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // 1. 尝试解析斜杠指令
    final cmd = SlashCommandParser.parse(trimmed);
    if (cmd != null) {
      return _executeSlashCommand(cmd);
    }

    // 2. 应用落盘级用户输入正则
    final macro = _buildMacroContext();
    final cleaned = RegexPipeline.apply(
      trimmed,
      _regexScripts,
      placement: StRegexScript.placementUserInput,
      mode: RegexRunMode.storage,
      macroContext: macro,
      depth: 0,
    ).trim();
    if (cleaned.isEmpty) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    final msg = StMessage(
      id: newId('msg'),
      chatId: chat.id,
      seq: _nextSeq(),
      role: LlmRole.user,
      speakerName: _persona.name,
      swipes: [cleaned],
      swipeIndex: 0,
      tokenCount: estimateTokens(cleaned),
      createdAt: now,
      updatedAt: now,
    );
    await repo.saveMessage(msg);
    _messages = [..._messages, msg];
    await _syncChatCount();
    notifyListeners();

    await triggerReply();
    return null;
  }

  Future<String?> _executeSlashCommand(SlashCommand cmd) async {
    final chat = _chat!;
    final now = DateTime.now().millisecondsSinceEpoch;
    switch (cmd) {
      case HelpCommand():
        _emitToast(SlashCommandParser.helpText);
        return null;
      case SysMessageCommand(:final text):
        final msg = StMessage(
          id: newId('msg'),
          chatId: chat.id,
          seq: _nextSeq(),
          role: LlmRole.system,
          speakerName: '旁白',
          swipes: [text],
          swipeIndex: 0,
          tokenCount: estimateTokens(text),
          createdAt: now,
          updatedAt: now,
        );
        await repo.saveMessage(msg);
        _messages = [..._messages, msg];
        await _syncChatCount();
        notifyListeners();
        return null;
      case RollDiceCommand(:final resultText):
        final msg = StMessage(
          id: newId('msg'),
          chatId: chat.id,
          seq: _nextSeq(),
          role: LlmRole.system,
          speakerName: '系统掷骰',
          swipes: [resultText],
          swipeIndex: 0,
          tokenCount: estimateTokens(resultText),
          createdAt: now,
          updatedAt: now,
        );
        await repo.saveMessage(msg);
        _messages = [..._messages, msg];
        await _syncChatCount();
        notifyListeners();
        return null;
      case SendAsCommand(:final speaker, :final text):
        String charId = '';
        for (final m in _groupMembers) {
          if (m.name == speaker || m.effectiveName == speaker) {
            charId = m.id;
            break;
          }
        }
        final msg = StMessage(
          id: newId('msg'),
          chatId: chat.id,
          seq: _nextSeq(),
          role: LlmRole.assistant,
          speakerName: speaker,
          speakerCharId: charId,
          swipes: [text],
          swipeIndex: 0,
          tokenCount: estimateTokens(text),
          createdAt: now,
          updatedAt: now,
        );
        await repo.saveMessage(msg);
        _messages = [..._messages, msg];
        await _syncChatCount();
        notifyListeners();
        return null;
      case SetVarCommand(:final key, :final value, :final global):
        if (global) {
          settings.setTavernGlobalVar(key, value);
          _emitToast('已设全局变量 $key = $value');
        } else {
          final vars = Map<String, String>.of(chat.variables)..[key] = value;
          _chat = chat.copyWith(variables: vars);
          await repo.saveChat(_chat!);
          _emitToast('已设变量 $key = $value');
        }
        return null;
      case GetVarCommand(:final key, :final global):
        final val = global
            ? (settings.tavernGlobalVars[key] ?? '（未设置）')
            : (chat.variables[key] ?? '（未设置）');
        _emitToast('$key = $val');
        return null;
      case AuthorsNoteCommand(:final text):
        await updateAuthorsNote(chat.authorsNote.copyWith(content: text));
        _emitToast(text.isEmpty ? '已清空作者注释' : '已更新作者注释');
        return null;
      case ContinueCommand():
        await continueLast();
        return null;
      case ImpersonateCommand(:final hint):
        return await impersonate(hint: hint);
    }
  }

  /// 触发一次 AI 回复（单聊默认当前角色，群聊自动按策略或指定 `forcedCharId` 调度）。
  Future<void> triggerReply({
    String? forcedCharId,
    StMessage? appendSwipeTo,
  }) async {
    final chat = _chat;
    if (chat == null || _busy) return;

    StCharacter? speaker = _character;
    if (_group != null) {
      speaker = GroupTurnScheduler.pickNext(
        group: _group!,
        members: _groupMembers,
        messages: _messages,
        forcedCharId: forcedCharId,
      );
    }
    if (speaker == null) {
      _error = '当前对话没有可用角色';
      notifyListeners();
      return;
    }

    final route = settings.modelRoute.effectiveTavern;
    if (route.isEmpty) {
      _error = '还没有选择模型：请点顶栏模型胶囊或前往「我的 → AI 服务商与模型」填一个 Key';
      notifyListeners();
      return;
    }

    _error = '';
    _busy = true;
    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;

    // 重载正则（群聊切换发言者时启用对应角色的专属正则）
    final activeRegex = await repo.activeRegexFor(speaker.id);
    _regexScripts = activeRegex;

    final lore = await repo.collectActiveLore(
      chat: chat,
      character: speaker,
      group: _group,
      groupMembers: _groupMembers,
    );

    final historyInput = appendSwipeTo == null
        ? _messages
        : _messages.where((m) => m.id != appendSwipeTo.id).toList();

    final assembled = PromptAssembler.assemble(
      PromptAssembleRequest(
        preset: _preset,
        character: speaker,
        persona: _persona,
        chat: chat,
        messages: historyInput,
        group: _group,
        groupMembers: _groupMembers,
        loreEntries: lore.entries,
        loreTokenBudget: lore.budget,
        loreScanDepth: lore.scanDepth,
        loreRecursive: lore.recursive,
        loreMaxRecursion: lore.maxRec,
        regexScripts: activeRegex,
        globalVars: settings.tavernGlobalVars,
        mode: TavernGenMode.normal,
      ),
    );
    _lastPrompt = assembled;

    // 落盘更新后的变量与世界书时序状态
    _chat = chat.copyWith(
      variables: assembled.updatedChatVars,
      timedEffects: assembled.worldInfo.nextTimedEffects,
    );
    await repo.saveChat(_chat!);
    if (!_mapEquals(assembled.updatedGlobalVars, settings.tavernGlobalVars)) {
      settings.setTavernGlobalVars(assembled.updatedGlobalVars);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    StMessage targetMsg;
    if (appendSwipeTo != null) {
      targetMsg = appendSwipeTo.appendSwipe('', reasoning: '');
      _messages = [
        for (final m in _messages) m.id == targetMsg.id ? targetMsg : m,
      ];
    } else {
      targetMsg = StMessage(
        id: newId('msg'),
        chatId: chat.id,
        seq: _nextSeq(),
        role: LlmRole.assistant,
        speakerName: speaker.effectiveName,
        speakerCharId: speaker.id,
        swipes: const [''],
        swipeIndex: 0,
        reasoningSwipes: const [''],
        createdAt: now,
        updatedAt: now,
      );
      _messages = [..._messages, targetMsg];
    }
    _streamingMessageId = targetMsg.id;
    notifyListeners();

    final textBuf = StringBuffer();
    final reasonBuf = StringBuffer();
    var usage = const LlmChunk();
    final ckptScope = 'tavern:${chat.id}';
    _pendingCheckpoint = null;
    var timedOut = false;

    void maybeCheckpoint(String body, String reasoning, {bool force = false}) {
      if (body.trim().isEmpty && reasoning.trim().isEmpty) return;
      final nowTs = DateTime.now();
      if (!force &&
          nowTs.difference(_lastCheckpointAt) <
              const Duration(milliseconds: 500)) {
        return;
      }
      _lastCheckpointAt = nowTs;
      unawaited(
        settings.drafts.saveCheckpoint(
          GenerationCheckpoint(
            scopeKey: ckptScope,
            kind: 'tavern',
            text: body,
            reasoning: reasoning,
            model: RouteTarget.parse(route)?.model ?? route,
            interrupted: true,
            updatedAt: nowTs.millisecondsSinceEpoch,
          ),
        ),
      );
    }

    try {
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            messages: assembled.messages,
            maxTokens: _preset.maxTokens > 0 ? _preset.maxTokens : null,
            thinkingLevel: settings.thinkingLevel,
            sampling: _preset.sampling,
            postProcessing: _preset.postProcessing,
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
          break;
        }
        if (chunk.delta.isNotEmpty) textBuf.write(chunk.delta);
        if (chunk.reasoning.isNotEmpty) reasonBuf.write(chunk.reasoning);
        usage = usage.merge(chunk);

        final split = RegexPipeline.extractThinkingTags(
          textBuf.toString(),
          streaming: true,
        );
        final combinedReason = _joinReasoning(
          reasonBuf.toString(),
          split.thinking,
        );
        targetMsg = targetMsg.withActiveText(
          split.body,
          reasoning: combinedReason,
        );
        _messages = [
          for (final m in _messages) m.id == targetMsg.id ? targetMsg : m,
        ];
        maybeCheckpoint(split.body, combinedReason);
        notifyListeners();
      }
    } on Object catch (err) {
      _error = '$err';
    }

    // 收尾：清理思维链标签、应用落盘级正则、识别立绘表情并持久化
    final finalSplit = RegexPipeline.extractThinkingTags(
      textBuf.toString(),
      streaming: false,
    );
    var finalText = finalSplit.body;
    final finalReason = _joinReasoning(
      reasonBuf.toString(),
      finalSplit.thinking,
    );
    final macroAfter = _buildMacroContext();
    finalText = RegexPipeline.apply(
      finalText,
      activeRegex,
      placement: StRegexScript.placementAiOutput,
      mode: RegexRunMode.storage,
      macroContext: macroAfter,
      depth: 0,
    );

    unawaited(settings.drafts.removeCheckpoint(ckptScope));
    final hasAnyOutput =
        finalText.trim().isNotEmpty || finalReason.trim().isNotEmpty;
    if (!hasAnyOutput && (_error.isNotEmpty || cancel.isCancelled)) {
      if (appendSwipeTo != null) {
        // 重新生成失败/中止且无输出时保留原有效版本，不留下空白候选。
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
            tokenCount: usage.completionTokens > 0
                ? usage.completionTokens
                : estimateTokens(finalText),
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          );
      await repo.saveMessage(targetMsg);
      _messages = [
        for (final m in _messages) m.id == targetMsg.id ? targetMsg : m,
      ];
      await _syncChatCount();
      _detectExpression(speaker, finalText);
    }

    _lastUsage = usage;
    _busy = false;
    _streamingMessageId = '';
    if (_error.isEmpty && !cancel.isCancelled) {
      final warn = usage.abnormalFinishWarning;
      if (warn.isNotEmpty) {
        _emitToast(warn);
      }
    }
    notifyListeners();

    // 自动滚动摘要检查
    final autoEvery = settings.tavernAutoSummaryEvery;
    if (autoEvery > 0 &&
        _error.isEmpty &&
        _messages.length - (_chat?.summaryUpToSeq ?? 0) >= autoEvery) {
      unawaited(summarizeChat(silent: true));
    }
  }

  /// 续写最后一条消息（Continue）。
  Future<void> continueLast() async {
    final chat = _chat;
    if (chat == null || _busy || _messages.isEmpty) return;
    final last = _messages.last;
    final speaker = _resolveSpeakerFor(last) ?? _character;
    if (speaker == null) return;
    final route = settings.modelRoute.effectiveTavern;
    if (route.isEmpty) {
      _error = '还没有选择模型';
      notifyListeners();
      return;
    }

    _error = '';
    _busy = true;
    _streamingMessageId = last.id;
    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;
    notifyListeners();

    final lore = await repo.collectActiveLore(
      chat: chat,
      character: speaker,
      group: _group,
      groupMembers: _groupMembers,
    );
    final assembled = PromptAssembler.assemble(
      PromptAssembleRequest(
        preset: _preset,
        character: speaker,
        persona: _persona,
        chat: chat,
        messages: _messages,
        group: _group,
        groupMembers: _groupMembers,
        loreEntries: lore.entries,
        loreTokenBudget: lore.budget,
        loreScanDepth: lore.scanDepth,
        loreRecursive: lore.recursive,
        loreMaxRecursion: lore.maxRec,
        regexScripts: _regexScripts,
        globalVars: settings.tavernGlobalVars,
        mode: TavernGenMode.continueLast,
      ),
    );
    _lastPrompt = assembled;

    final prefix = last.activeText;
    final appendBuf = StringBuffer();
    var target = last;

    try {
      var timedOut = false;
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            messages: assembled.messages,
            maxTokens: _preset.maxTokens > 0 ? _preset.maxTokens : null,
            thinkingLevel: settings.thinkingLevel,
            sampling: _preset.sampling,
            postProcessing: _preset.postProcessing,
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
          break;
        }
        if (chunk.delta.isEmpty) continue;
        appendBuf.write(chunk.delta);
        target = target.withActiveText('$prefix$appendBuf');
        _messages = [for (final m in _messages) m.id == target.id ? target : m];
        notifyListeners();
      }
    } on Object catch (err) {
      _error = '$err';
    }

    target = target.copyWith(
      tokenCount: estimateTokens(target.activeText),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await repo.saveMessage(target);
    _messages = [for (final m in _messages) m.id == target.id ? target : m];
    _busy = false;
    _streamingMessageId = '';
    notifyListeners();
  }

  /// 代写（Impersonate）：以 `{{user}}` 视角生成一段回复并返给输入框。
  Future<String?> impersonate({String hint = ''}) async {
    final chat = _chat;
    final speaker = _character;
    if (chat == null || speaker == null || _busy) return null;
    final route = settings.modelRoute.effectiveTavern;
    if (route.isEmpty) {
      _error = '还没有选择模型';
      notifyListeners();
      return null;
    }

    _error = '';
    _busy = true;
    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;
    notifyListeners();

    final lore = await repo.collectActiveLore(
      chat: chat,
      character: speaker,
      group: _group,
      groupMembers: _groupMembers,
    );
    final customPreset = hint.trim().isEmpty
        ? _preset
        : _preset.copyWith(
            impersonationPrompt:
                '${_preset.impersonationPrompt}\n附加方向：${hint.trim()}',
          );
    final assembled = PromptAssembler.assemble(
      PromptAssembleRequest(
        preset: customPreset,
        character: speaker,
        persona: _persona,
        chat: chat,
        messages: _messages,
        group: _group,
        groupMembers: _groupMembers,
        loreEntries: lore.entries,
        loreTokenBudget: lore.budget,
        loreScanDepth: lore.scanDepth,
        loreRecursive: lore.recursive,
        loreMaxRecursion: lore.maxRec,
        regexScripts: _regexScripts,
        globalVars: settings.tavernGlobalVars,
        mode: TavernGenMode.impersonate,
      ),
    );
    _lastPrompt = assembled;

    final out = StringBuffer();
    try {
      var timedOut = false;
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            messages: assembled.messages,
            maxTokens: _preset.maxTokens > 0
                ? _preset.maxTokens.clamp(256, 2048)
                : null,
            thinkingLevel: settings.thinkingLevel,
            sampling: _preset.sampling,
            postProcessing: _preset.postProcessing,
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
          break;
        }
        if (chunk.delta.isNotEmpty) out.write(chunk.delta);
      }
    } on Object catch (err) {
      _error = '$err';
    }

    _busy = false;
    notifyListeners();
    final result = RegexPipeline.extractThinkingTags(
      out.toString(),
    ).body.trim();
    return result.isEmpty ? null : result;
  }

  /// 切换指定消息的 Swipe 候选；如果对末条 AI 消息往右滑超界则触发生成新候选。
  Future<void> swipeMessage(StMessage msg, int targetIndex) async {
    if (_busy) return;
    if (targetIndex < 0) return;
    if (targetIndex >= msg.swipeCount) {
      if (_messages.isNotEmpty &&
          _messages.last.id == msg.id &&
          msg.role == LlmRole.assistant) {
        await triggerReply(
          forcedCharId: msg.speakerCharId.isEmpty ? null : msg.speakerCharId,
          appendSwipeTo: msg,
        );
      }
      return;
    }
    final updated = msg.copyWith(
      swipeIndex: targetIndex,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await repo.saveMessage(updated);
    _messages = [for (final m in _messages) m.id == updated.id ? updated : m];
    notifyListeners();
  }

  Future<void> regenerateLast() async {
    if (_busy || _messages.isEmpty) return;
    final last = _messages.last;
    if (last.role == LlmRole.assistant) {
      await triggerReply(
        forcedCharId: last.speakerCharId.isEmpty ? null : last.speakerCharId,
        appendSwipeTo: last,
      );
    } else {
      await triggerReply();
    }
  }

  Future<void> editMessage(StMessage msg, String newText) async {
    final placement = msg.role == LlmRole.user
        ? StRegexScript.placementUserInput
        : StRegexScript.placementAiOutput;
    final processed = RegexPipeline.apply(
      newText,
      _regexScripts,
      placement: placement,
      mode: RegexRunMode.storage,
      macroContext: _buildMacroContext(),
      isEdit: true,
    );
    final updated = msg
        .withActiveText(processed)
        .copyWith(
          tokenCount: estimateTokens(processed),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
    await repo.saveMessage(updated);
    _messages = [for (final m in _messages) m.id == updated.id ? updated : m];
    notifyListeners();
  }

  Future<void> toggleHideMessage(StMessage msg) async {
    final updated = msg.copyWith(isHidden: !msg.isHidden);
    await repo.saveMessage(updated);
    _messages = [for (final m in _messages) m.id == updated.id ? updated : m];
    notifyListeners();
  }

  Future<void> deleteMessage(StMessage msg) async {
    await repo.deleteMessage(msg.id);
    _messages = _messages.where((m) => m.id != msg.id).toList();
    await _syncChatCount();
    notifyListeners();
  }

  Future<void> truncateFrom(StMessage msg) async {
    final chat = _chat;
    if (chat == null) return;
    await repo.deleteMessagesFromSeq(chat.id, msg.seq);
    _messages = _messages.where((m) => m.seq < msg.seq).toList();
    await _syncChatCount();
    notifyListeners();
  }

  Future<StChat?> forkFrom(StMessage msg, {String? title}) async {
    final chat = _chat;
    if (chat == null) return null;
    final forked = await repo.branchChat(chat, _messages, msg, title: title);
    await loadChat(forked.id);
    _emitToast('已切到新分支「${forked.title}」');
    return forked;
  }

  /// 把意外中断遗留的本地检查点恢复为一条助手楼层（不重调模型）。
  Future<void> restoreCheckpoint() async {
    final chat = _chat;
    final ckpt = _pendingCheckpoint;
    if (chat == null || ckpt == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final speaker = _character;
    final msg = StMessage(
      id: newId('msg'),
      chatId: chat.id,
      seq: _nextSeq(),
      role: LlmRole.assistant,
      speakerName: speaker?.effectiveName ?? '角色',
      speakerCharId: speaker?.id ?? '',
      swipes: [ckpt.text],
      swipeIndex: 0,
      reasoningSwipes: [ckpt.reasoning],
      tokenCount: estimateTokens(ckpt.text),
      createdAt: now,
      updatedAt: now,
    );
    await repo.saveMessage(msg);
    await settings.drafts.removeCheckpoint('tavern:${chat.id}');
    _messages = [..._messages, msg];
    _pendingCheckpoint = null;
    await _syncChatCount();
    _emitToast('已恢复上次未完成的回复草稿');
    notifyListeners();
  }

  Future<void> discardCheckpoint() async {
    final chat = _chat;
    _pendingCheckpoint = null;
    if (chat != null) {
      await settings.drafts.removeCheckpoint('tavern:${chat.id}');
    }
    notifyListeners();
  }

  /// 长对话滚动摘要（走独立的 `ModelRouteSlot.tavernSummary`，留空自动回退梗概 / 酒馆模型）。
  Future<void> summarizeChat({bool silent = false}) async {
    final chat = _chat;
    if (chat == null) return;
    final route = settings.modelRoute.effectiveFor(
      ModelRouteSlot.tavernSummary,
    );
    if (route.isEmpty) {
      if (!silent) _emitToast('请先配置酒馆摘要或酒馆模型');
      return;
    }
    final transcript = [
      for (final m in _messages)
        if (!m.isHidden)
          '${m.speakerName.isNotEmpty ? m.speakerName : m.role.name}：${m.activeText}',
    ].join('\n');
    if (transcript.trim().isEmpty) return;

    try {
      final buffer = StringBuffer();
      final cancel = LlmCancelToken();
      var timedOut = false;
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            system:
                '请将下面的角色扮演对话提炼成客观、精炼的前情记忆摘要（300–600 字中文）：'
                '保留关键事件、人物关系变化、承诺、物品与当前场景位置，不要遗漏未解伏笔。',
            messages: [
              if (chat.summary.trim().isNotEmpty)
                LlmMessage(LlmRole.user, '已有前情摘要：\n${chat.summary}'),
              LlmMessage(LlmRole.user, '对话记录：\n$transcript'),
            ],
            maxTokens: 1024,
            temperature: 0.3,
            thinkingLevel: settings.thinkingLevel,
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
          if (!silent) _emitToast('摘要失败：${chunk.error}');
          return;
        }
        if (chunk.delta.isNotEmpty) buffer.write(chunk.delta);
      }
      final summary = buffer.toString().trim();
      if (summary.isEmpty) return;
      _chat = chat.copyWith(summary: summary, summaryUpToSeq: _messages.length);
      await repo.saveChat(_chat!);
      if (!silent) _emitToast('已更新前情摘要');
      notifyListeners();
    } on Object catch (err) {
      if (!silent) _emitToast('摘要失败：$err');
    }
  }

  Future<void> updateAuthorsNote(StAuthorsNote note) async {
    final chat = _chat;
    if (chat == null) return;
    _chat = chat.copyWith(authorsNote: note);
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  /// 当前预设的主系统提示词内容。
  String get presetMainPrompt {
    for (final b in _preset.prompts) {
      if (b.identifier == 'main') return b.content;
    }
    return '';
  }

  /// 当前预设的后置指令内容。
  String get presetPostHistoryPrompt {
    for (final b in _preset.prompts) {
      if (b.identifier == 'jailbreak' ||
          b.identifier == 'postHistoryInstructions') {
        return b.content;
      }
    }
    return '';
  }

  /// 当前预设是否禁止角色卡覆盖主系统提示词。
  bool get presetForbidCharOverride {
    for (final b in _preset.prompts) {
      if (b.identifier == 'main') return b.forbidOverrides;
    }
    return false;
  }

  /// 当前生效系统提示词的来源标签（会话专属 / 角色卡覆写 / 预设主提示）。
  String get activeSystemPromptSource {
    if ((_chat?.systemPromptOverride.trim() ?? '').isNotEmpty) return '本对话覆写';
    if ((_character?.systemPrompt.trim() ?? '').isNotEmpty &&
        !presetForbidCharOverride) {
      return '角色卡覆写';
    }
    return '预设·${_preset.name}';
  }

  /// 更新单会话专属系统提示词（留空即恢复走预设/角色卡）。
  Future<void> updateChatSystemPrompt(String text) async {
    final chat = _chat;
    if (chat == null) return;
    _chat = chat.copyWith(systemPromptOverride: text.trim());
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  /// 直接更新当前预设的主系统提示词 / 后置指令 / 角色卡覆写开关。
  Future<void> updatePresetSystemPrompts({
    String? mainPrompt,
    String? postHistory,
    bool? forbidCharOverride,
  }) async {
    final nextPrompts = List<StPromptBlock>.of(_preset.prompts);
    final nextOrder = List<StPromptOrderItem>.of(_preset.promptOrder);

    void upsertBlock(
      String id,
      String fallbackName,
      String? content, {
      bool? forbid,
    }) {
      final idx = nextPrompts.indexWhere((b) => b.identifier == id);
      if (idx >= 0) {
        nextPrompts[idx] = nextPrompts[idx].copyWith(
          content: content,
          forbidOverrides: forbid,
        );
      } else if (content != null || forbid != null) {
        nextPrompts.add(
          StPromptBlock(
            identifier: id,
            name: fallbackName,
            role: LlmRole.system,
            content: content ?? '',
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

    if (mainPrompt != null || forbidCharOverride != null) {
      upsertBlock(
        'main',
        '主系统提示词 (Main)',
        mainPrompt,
        forbid: forbidCharOverride,
      );
    }
    if (postHistory != null) {
      final hasPhi = nextPrompts.any(
        (b) => b.identifier == 'postHistoryInstructions',
      );
      upsertBlock(
        hasPhi ? 'postHistoryInstructions' : 'jailbreak',
        '后置指令 (Post-History)',
        postHistory,
      );
    }

    _preset = _preset.copyWith(prompts: nextPrompts, promptOrder: nextOrder);
    await repo.savePreset(_preset);
    notifyListeners();
  }

  Future<void> updateSummaryManual(String text) async {
    final chat = _chat;
    if (chat == null) return;
    _chat = chat.copyWith(summary: text.trim());
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  Future<void> switchPersona(String personaId) async {
    final chat = _chat;
    if (chat == null) return;
    _persona = await repo.resolvePersona(personaId: personaId);
    _chat = chat.copyWith(personaId: _persona.id);
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  Future<void> switchPreset(String presetId) async {
    final chat = _chat;
    if (chat == null) return;
    _preset = await repo.resolvePreset(chatPresetId: presetId);
    _chat = chat.copyWith(presetId: _preset.id);
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  Future<void> toggleLinkedLorebook(String lorebookId) async {
    final chat = _chat;
    if (chat == null) return;
    final next = List<String>.of(chat.linkedLorebookIds);
    if (next.contains(lorebookId)) {
      next.remove(lorebookId);
    } else {
      next.add(lorebookId);
    }
    _chat = chat.copyWith(linkedLorebookIds: next);
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  Future<void> setChatBackground(String path) async {
    final chat = _chat;
    if (chat == null) return;
    _chat = chat.copyWith(backgroundPath: path);
    await repo.saveChat(_chat!);
    notifyListeners();
  }

  /// 为 UI 渲染准备展示文本（宏展开 + `markdownOnly` 展示正则 + 深度过滤）。
  String renderForDisplay(StMessage msg, int index) {
    final depth = (_messages.length - 1 - index).clamp(0, 99999);
    final placement = msg.role == LlmRole.user
        ? StRegexScript.placementUserInput
        : StRegexScript.placementAiOutput;
    final ctx = _buildMacroContext();
    var text = MacroEngine.expand(msg.activeText, ctx);
    text = RegexPipeline.apply(
      text,
      _regexScripts,
      placement: placement,
      mode: RegexRunMode.display,
      macroContext: ctx,
      depth: depth,
    );
    return text;
  }

  void stop() {
    _cancel?.cancel();
    if (_busy) {
      _busy = false;
      _streamingMessageId = '';
      notifyListeners();
    }
  }

  int _nextSeq() => _messages.isEmpty ? 0 : _messages.last.seq + 1;

  Future<void> _syncChatCount() async {
    final chat = _chat;
    if (chat == null) return;
    _chat = chat.copyWith(messageCount: _messages.length);
    await repo.saveChat(_chat!);
  }

  StCharacter? _resolveSpeakerFor(StMessage msg) {
    if (msg.speakerCharId.isEmpty) return _character;
    for (final m in _groupMembers) {
      if (m.id == msg.speakerCharId) return m;
    }
    return _character;
  }

  MacroContext _buildMacroContext() => MacroContext(
    charName: _character?.effectiveName ?? '',
    userName: _persona.name,
    persona: _persona.description,
    description: _character?.description ?? '',
    personality: _character?.personality ?? '',
    scenario: _character?.scenario ?? '',
    groupMembers: [for (final m in _groupMembers) m.effectiveName],
    chatVars: _chat?.variables,
    globalVars: settings.tavernGlobalVars,
  );

  void _detectExpression(StCharacter speaker, String text) {
    if (speaker.expressions.isEmpty) return;
    final lower = text.toLowerCase();
    for (final e in speaker.expressions.entries) {
      final key = e.key.toLowerCase();
      if (key.isEmpty) continue;
      if (lower.contains(key)) {
        _activeExpressionPath = e.value;
        return;
      }
    }
  }

  static String _joinReasoning(String a, String b) {
    final ta = a.trim();
    final tb = b.trim();
    if (ta.isEmpty) return tb;
    if (tb.isEmpty) return ta;
    return '$ta\n\n$tb';
  }

  static bool _mapEquals(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }
}
