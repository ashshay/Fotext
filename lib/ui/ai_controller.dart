import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/context_packer.dart';
import '../core/llm/llm_client.dart';
import '../core/llm/provider_models.dart';
import '../core/st/regex_pipeline.dart';
import '../core/text_diff.dart';
import '../data/book_repo.dart';
import '../data/draft_store.dart';
import '../data/settings.dart';

/// 一次 AI 动作的类型：决定提示词、默认字数档位、是否要思维链、以及结果落在哪里。
enum AiTaskKind {
  fullChapter('写全章'),
  continueWriting('续写'),
  custom('自由写作'),
  polish('润色'),
  expand('扩写'),
  condense('精简'),
  dialogue('润色对白'),
  brainstorm('给走向'),
  review('整章审稿'),
  summary('总结梗概'),
  generateTitle('生成标题');

  const AiTaskKind(this.label);

  final String label;

  /// 该写作任务对应的模型路由槽位（均可在设置或弹窗内独立分选）。
  ModelRouteSlot get routeSlot => switch (this) {
    AiTaskKind.polish ||
    AiTaskKind.expand ||
    AiTaskKind.condense ||
    AiTaskKind.dialogue => ModelRouteSlot.polish,
    AiTaskKind.brainstorm || AiTaskKind.review => ModelRouteSlot.reasoning,
    AiTaskKind.summary => ModelRouteSlot.summary,
    AiTaskKind.generateTitle => ModelRouteSlot.title,
    AiTaskKind.fullChapter ||
    AiTaskKind.continueWriting ||
    AiTaskKind.custom => ModelRouteSlot.text,
  };

  static AiTaskKind byName(String name) => AiTaskKind.values.firstWhere(
    (k) => k.name == name,
    orElse: () => AiTaskKind.continueWriting,
  );

  /// 是否要整章替换（而不是「处理选中段 / 顺接」）。
  bool get replacesChapter => this == AiTaskKind.fullChapter;

  /// 该动作默认推荐字数；`0` 表示不限（跟随原篇幅或模型自然收尾）。
  int get defaultTargetWords => switch (this) {
    AiTaskKind.fullChapter => 2500,
    AiTaskKind.continueWriting => 800,
    AiTaskKind.custom => 1000,
    AiTaskKind.expand => 600,
    AiTaskKind.condense => 300,
    AiTaskKind.brainstorm => 600,
    AiTaskKind.review => 600,
    AiTaskKind.summary => 250,
    AiTaskKind.polish || AiTaskKind.dialogue || AiTaskKind.generateTitle => 0,
  };

  /// 弹窗里展示的 4 个快捷字数档位。
  List<int> get wordPresets => switch (this) {
    AiTaskKind.fullChapter => const [1000, 2000, 3000, 5000],
    AiTaskKind.continueWriting ||
    AiTaskKind.custom => const [300, 800, 1500, 3000],
    AiTaskKind.expand => const [300, 600, 1000, 2000],
    AiTaskKind.condense => const [150, 300, 500, 800],
    AiTaskKind.summary => const [150, 250, 400, 600],
    AiTaskKind.polish ||
    AiTaskKind.dialogue ||
    AiTaskKind.brainstorm ||
    AiTaskKind.review ||
    AiTaskKind.generateTitle => const [300, 600, 1000, 2000],
  };

  /// 弹窗要求输入框的占位引导文案。
  String get inputHint => switch (this) {
    AiTaskKind.fullChapter => '输入本章梗概与要求：谁要什么、发生什么冲突、最后停在哪（已有上章梗概时可留空直接续推）…',
    AiTaskKind.continueWriting => '输入接下来的情节方向、氛围或想写出的画面（可留空按上文/上章梗概自然续写）…',
    AiTaskKind.custom => '直接告诉 AI 这一段怎么写：剧情、视角、情绪、必须出现的细节…',
    AiTaskKind.polish => '输入润色方向，例如：更冷峻克制、去掉翻译腔、增强画面感…',
    AiTaskKind.expand => '输入想扩写的重点，例如：环境氛围、动作细节、人物心理波动…',
    AiTaskKind.condense => '输入精简要求，例如：删去水字与重复心理，只留关键推进…',
    AiTaskKind.dialogue => '输入对白调整要求，例如：更有锋芒、体现身份差、加潜台词…',
    AiTaskKind.brainstorm => '输入当前卡点或限制条件，让 AI 给出多个后续剧情走向…',
    AiTaskKind.review => '输入审稿侧重点，例如：逻辑漏洞、人物动机、节奏拖沓处…',
    AiTaskKind.summary => '可补充希望重点保留的伏笔、人物状态或下章衔接点（留空自动总结本章梗概并写入）…',
    AiTaskKind.generateTitle => '输入标题风格偏好，例如：四字古风、带悬疑钩子、突出某个角色…',
  };

  /// 根据字数目标与用户硬性设置决定是否传 `maxTokens`。
  ///
  /// 默认返回 `null`（不发硬性截断上限，完全通过提示词控制篇幅），避免
  /// Gemini 2.5/3、DeepSeek-R1 等推理模型的思考 token 吃光配额导致正文截断。
  static int? recommendedMaxTokens(
    int targetWords, {
    int configuredMaxTokens = 0,
  }) {
    if (configuredMaxTokens <= 0) return null;
    if (targetWords <= 0) return configuredMaxTokens;
    final floor = (targetWords * 4).clamp(4096, 65536);
    return configuredMaxTokens > floor ? configuredMaxTokens : floor;
  }

  /// 统一组装本次 AI 动作的写作要求与字数硬约束。
  String buildPrompt({
    required String requirement,
    required int targetWords,
    required bool hasSelection,
    bool isNewChapterWithPrev = false,
  }) {
    final req = requirement.trim();
    final scope = hasSelection ? '用户选中的段落' : '当前章节正文';
    final baseInstruction = switch (this) {
      AiTaskKind.fullChapter =>
        isNewChapterWithPrev
            ? '这一章是承接前情的新一章：请结合前序章节梗概与上一章末尾衔接锚点从第一句开始写，'
                  '**不要复用旧稿也不要重复上一章已写过的桥段**，不要写章节标题，不要用列表或小标题，段落之间空一行，人物与设定严格一致。'
            : '这一章是全新的稿子：请从第一句开始写，**不要复用上下文里出现过的任何一句旧稿**，'
                  '不要写章节标题，不要用列表或小标题，段落之间空一行，人物与设定严格一致。',
      AiTaskKind.continueWriting =>
        isNewChapterWithPrev
            ? '当前为新一章开头，请紧密承接前序章节梗概与上一章末尾的剧情状态，自然展开本章正文，不要复述上一章内容，不要写章节标题。'
            : '请顺着当前上下文自然续写正文，直接输出新增正文，不要复述前文，不要写章节标题。',
      AiTaskKind.custom => '请严格按照下方作者要求创作正文，保持与作品设定、人物性格及前文语气一致，直接输出正文。',
      AiTaskKind.polish => '请润色改写$scope：提升文笔、节奏与画面感，不擅自改变核心情节与人物设定，直接输出改写后的正文。',
      AiTaskKind.expand => '请扩写$scope：补充环境、动作与心理细节，增强沉浸感，不偏离原有剧情主线，直接输出扩写后的正文。',
      AiTaskKind.condense => '请精简$scope：去掉水字、冗余形容与重复表达，保留关键信息与推进节奏，直接输出精简后的正文。',
      AiTaskKind.dialogue =>
        '请重点润色$scope的人物对白：让每个人的口吻有区分度、富有潜台词，保留动作衔接，直接输出修改后的正文。',
      AiTaskKind.brainstorm => '请结合前情与设定，为当前剧情给出 3 个各有张力的后续走向，每个走向写出冲突点与推进方式。',
      AiTaskKind.review => '请以专业编辑的眼光审阅本章：指出逻辑漏洞、人物动机不足、节奏问题与吃书风险，并给出具体修改建议。',
      AiTaskKind.summary =>
        '请客观总结本章剧情梗概：涵括核心事件、人物关系与状态变化、章末时间地点落点及留待下一章承接的伏笔，直接输出连贯精炼的梗概正文。',
      AiTaskKind.generateTitle =>
        '请为本章生成 5 个风格各异、简洁有力的中文小说章节标题，每行一个，不带「第X章」编号和多余说明。',
    };

    final parts = <String>[baseInstruction];
    if (req.isNotEmpty) {
      parts.add(
        this == AiTaskKind.fullChapter ? '【本章梗概与写作要求】\n$req' : '【作者具体要求】\n$req',
      );
    }
    if (targetWords > 0) {
      parts.add(
        '【字数要求】请将输出篇幅严格控制在约 $targetWords 字左右（允许上下浮动约 10%），'
        '合理铺排叙事节奏，确保完整收束、不要明显偏短或中途草草结束。',
      );
    }
    return parts.join('\n\n');
  }
}

/// 一次生成的结果，含原文、生成文与字词级差异，供审阅卡直接渲染。
class AiSuggestion {
  const AiSuggestion({
    required this.kind,
    required this.target,
    required this.text,
    required this.reasoning,
    required this.start,
    required this.end,
    this.usage = const LlmChunk(done: true),
    this.streaming = false,
    this.cancelled = false,
    this.timedOut = false,
    this.error = '',
    this.blocks = const [],
    this.model = '',
    this.systemSent = '',
    this.userSent = '',
    this.autoContinueRound = 0,
    this.maxAutoContinueRounds = 0,
    this.restoredFromCheckpoint = false,
  });

  final AiTaskKind kind;

  /// 被处理的原文（续写时为空）。
  final String target;

  /// 生成出来的文本。
  final String text;
  final String reasoning;

  /// 替换区间：`[start, end)` 在章节正文里。
  final int start;
  final int end;
  final LlmChunk usage;
  final bool streaming;

  /// 是否由用户手动点「停止」中止。
  final bool cancelled;

  /// 是否因长时间无有效输出被自动中止。
  final bool timedOut;
  final String error;

  /// 这次实际喂进去的上下文块（「上下文 6.4k」胶囊用它）。
  final List<ContextBlock> blocks;

  /// 本次实际调用的模型标识。
  final String model;

  /// 本次实际发送的系统提示词与用户提示词（供三级「提交日志」检视）。
  final String systemSent;
  final String userSent;

  /// 当前处于自动抗截断第几轮续接（0 表示首轮）。
  final int autoContinueRound;
  final int maxAutoContinueRounds;

  /// 是否从本地断流检查点恢复。
  final bool restoredFromCheckpoint;

  bool get isEmpty => text.trim().isEmpty;
  bool get hasReasoning => reasoning.trim().isNotEmpty;
  bool get isTruncated => !streaming && !cancelled && usage.isTruncated;

  /// 供 UI 直接展示的截断 / 异常中断提醒（正常完成、手动停止或流式进行中返回空串）。
  String get abnormalWarning {
    if (streaming || cancelled || timedOut || error.isNotEmpty) return '';
    final fromReason = usage.abnormalFinishWarning;
    if (fromReason.isNotEmpty) return fromReason;
    // 流在未收到任何 finishReason 时就断开且已有部分正文，提示可能断流截断。
    if (!isEmpty && usage.finishReason.trim().isEmpty) {
      return '模型流在未返回结束标记前断开，末尾可能不完整，可点「继续补完」检查续接';
    }
    return '';
  }

  List<DiffSpan> get diff => diffForReview(target, text);

  ({int added, int removed}) get stats => diffStats(target, text);

  AiSuggestion copyWith({
    String? text,
    String? reasoning,
    bool? streaming,
    bool? cancelled,
    bool? timedOut,
    String? error,
    LlmChunk? usage,
    String? model,
    String? systemSent,
    String? userSent,
    int? autoContinueRound,
    int? maxAutoContinueRounds,
    bool? restoredFromCheckpoint,
  }) => AiSuggestion(
    kind: kind,
    target: target,
    text: text ?? this.text,
    reasoning: reasoning ?? this.reasoning,
    start: start,
    end: end,
    usage: usage ?? this.usage,
    streaming: streaming ?? this.streaming,
    cancelled: cancelled ?? this.cancelled,
    timedOut: timedOut ?? this.timedOut,
    error: error ?? this.error,
    blocks: blocks,
    model: model ?? this.model,
    systemSent: systemSent ?? this.systemSent,
    userSent: userSent ?? this.userSent,
    autoContinueRound: autoContinueRound ?? this.autoContinueRound,
    maxAutoContinueRounds:
        maxAutoContinueRounds ?? this.maxAutoContinueRounds,
    restoredFromCheckpoint:
        restoredFromCheckpoint ?? this.restoredFromCheckpoint,
  );
}

/// 编辑器与右栏共用的 AI 会话：发起流式请求、累积文本、算好差异、给出采纳动作。
///
/// 它不做上下文拼装——拼装是 [packContext] 的活，调用方把拼好的 [ContextPack]
/// 递进来。这样同一个控制器既能服务划词润色，也能服务右栏的整章审稿。
class AiController extends ChangeNotifier {
  AiController({
    required this.llm,
    required this.settings,
    required this.repo,
    this.idleTimeout = defaultLlmIdleTimeout,
    this.checkpointInterval = const Duration(milliseconds: 500),
    this.maxAutoContinueRounds = 2,
  });

  final LlmClient llm;
  final FotextSettings settings;
  final BookRepo repo;
  final Duration idleTimeout;
  final Duration checkpointInterval;
  final int maxAutoContinueRounds;

  AiSuggestion? _current;
  LlmCancelToken? _cancel;
  String _route = '';
  String _checkpointScope = '';
  DateTime _lastCheckpointAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastPromptOverride = '';
  String _lastSystemOverride = '';
  String _lastUserOverride = '';
  int? _lastMaxTokens;
  bool _lastThinking = false;

  AiSuggestion? get current => _current;
  bool get busy => _current?.streaming ?? false;
  String get route => _route;

  /// 右栏对话的完整记录（每轮的 suggestion 摘要）。
  final List<AiSuggestion> history = [];

  void setRoute(String route) {
    _route = route;
    notifyListeners();
  }

  /// 四路分工里挑一条：没配就依次兜底，避免只配了单路模型时报错。
  String routeFor(AiTaskKind kind) {
    final resolved = settings.modelRoute.effectiveFor(kind.routeSlot);
    return resolved.isNotEmpty ? resolved : _route;
  }

  bool get hasRoute => !settings.modelRoute.isEmpty;

  /// 读取某作用域（如 `chapter:<id>`）尚未处理的 AI 生成检查点。
  GenerationCheckpoint? readCheckpoint(String scopeKey) =>
      settings.drafts.readCheckpoint(scopeKey);

  /// 恢复本地检查点到当前审阅卡，供用户采纳、插入、继续补完或放弃（不重调模型）。
  bool restoreCheckpoint(String scopeKey, {required int insertAt}) {
    final ckpt = settings.drafts.readCheckpoint(scopeKey);
    if (ckpt == null) return false;
    _cancel?.cancel();
    _checkpointScope = scopeKey;
    final kind = AiTaskKind.byName(ckpt.kind);
    final at = insertAt < 0 ? 0 : insertAt;
    _current = AiSuggestion(
      kind: kind,
      target: '',
      text: ckpt.text,
      reasoning: ckpt.reasoning,
      start: kind.replacesChapter ? 0 : at,
      end: at,
      streaming: false,
      cancelled: ckpt.interrupted && ckpt.reason.isEmpty,
      error: ckpt.reason,
      model: ckpt.model,
      restoredFromCheckpoint: true,
    );
    notifyListeners();
    return true;
  }

  /// 丢弃某作用域的本地检查点。
  Future<void> dismissCheckpoint(String scopeKey) =>
      settings.drafts.removeCheckpoint(scopeKey);

  void _maybeSaveCheckpoint(
    AiSuggestion suggestion, {
    required bool force,
    required bool interrupted,
    String reason = '',
  }) {
    final scope = _checkpointScope;
    if (scope.isEmpty) return;
    if (suggestion.text.trim().isEmpty && suggestion.reasoning.trim().isEmpty) {
      return;
    }
    final now = DateTime.now();
    if (!force && now.difference(_lastCheckpointAt) < checkpointInterval) {
      return;
    }
    _lastCheckpointAt = now;
    unawaited(
      settings.drafts.saveCheckpoint(
        GenerationCheckpoint(
          scopeKey: scope,
          kind: suggestion.kind.name,
          text: suggestion.text,
          reasoning: suggestion.reasoning,
          model: suggestion.model,
          interrupted: interrupted,
          reason: reason,
          updatedAt: now.millisecondsSinceEpoch,
        ),
      ),
    );
  }

  /// 发一次请求。流式期间每来一块就 notify，UI 直接重建审阅卡。
  ///
  /// [maxTokens] 不传就用设置里的默认值；[systemOverride]/[userOverride] 用于
  /// 梗概总结等编辑整理任务，避免长篇正文写作系统提示词干扰客观总结。
  Future<void> generate({
    required AiTaskKind kind,
    required ContextPack pack,
    required String target,
    required int start,
    required int end,
    String promptOverride = '',
    String systemOverride = '',
    String userOverride = '',
    bool thinking = false,
    int? maxTokens,
    String? checkpointScope,
  }) async {
    final route = routeFor(kind);
    if (route.isEmpty) {
      _current = AiSuggestion(
        kind: kind,
        target: target,
        text: '',
        reasoning: '',
        start: start,
        end: end,
        streaming: false,
        error: '还没有选择${kind.routeSlot.label}：去「我的 → AI 服务商与模型」填一个 Key',
        blocks: pack.blocks,
      );
      notifyListeners();
      return;
    }
    _route = route;
    if (checkpointScope != null) _checkpointScope = checkpointScope;
    _lastPromptOverride = promptOverride;
    _lastSystemOverride = systemOverride;
    _lastUserOverride = userOverride;
    _lastMaxTokens = maxTokens;
    _lastThinking = thinking;
    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;
    final modelName = RouteTarget.parse(route)?.model ?? route;
    final system = systemOverride.trim().isNotEmpty
        ? systemOverride.trim()
        : (promptOverride.isEmpty
              ? pack.system
              : '${pack.system}\n\n## 本次指令\n$promptOverride');
    final userMsg = userOverride.trim().isNotEmpty
        ? userOverride.trim()
        : pack.userMessage;
    var base = AiSuggestion(
      kind: kind,
      target: target,
      text: '',
      reasoning: '',
      start: start,
      end: end,
      usage: const LlmChunk(),
      streaming: true,
      cancelled: false,
      timedOut: false,
      blocks: pack.blocks,
      model: modelName,
      systemSent: system,
      userSent: userMsg,
      autoContinueRound: 0,
      maxAutoContinueRounds: settings.aiAutoContinue
          ? maxAutoContinueRounds
          : 0,
    );
    _current = base;
    notifyListeners();

    final effectiveMax = (maxTokens != null && maxTokens > 0)
        ? maxTokens
        : (settings.maxTokens > 0 ? settings.maxTokens : null);
    final level = settings.thinkingLevel;
    final effectiveThinking = level.isExplicit ? level.enabled : thinking;
    final rawDelta = StringBuffer();
    final rawReason = StringBuffer();
    var timedOut = false;
    try {
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            messages: [LlmMessage(LlmRole.user, userMsg)],
            system: system,
            temperature: effectiveThinking ? null : settings.temperature,
            maxTokens: effectiveMax,
            thinking: thinking,
            thinkingBudget: thinking ? 4096 : null,
            thinkingLevel: level,
            // 小说创作默认放宽 Gemini 安全阈值，避免打斗/悬疑桥段中途 SAFETY 截断。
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
          base = base.copyWith(
            error: chunk.error,
            usage: base.usage.merge(chunk),
            streaming: false,
            timedOut: timedOut,
          );
          break;
        }
        if (chunk.delta.isNotEmpty) rawDelta.write(chunk.delta);
        if (chunk.reasoning.isNotEmpty) rawReason.write(chunk.reasoning);
        final split = RegexPipeline.extractThinkingTags(
          rawDelta.toString(),
          streaming: !chunk.done,
        );
        final mergedReason = _joinThinking(
          rawReason.toString(),
          split.thinking,
        );
        base = base.copyWith(
          text: split.body,
          reasoning: mergedReason,
          usage: base.usage.merge(chunk),
          streaming: !chunk.done,
        );
        _current = base;
        _maybeSaveCheckpoint(base, force: false, interrupted: true);
        notifyListeners();
      }
    } on Object catch (error) {
      base = base.copyWith(error: '$error', streaming: false);
    }
    if (cancel.isCancelled && !timedOut) {
      base = base.copyWith(streaming: false, cancelled: true);
    } else if (base.streaming) {
      base = base.copyWith(streaming: false, timedOut: timedOut);
    }
    _current = base;
    final interrupted =
        base.cancelled || base.timedOut || base.error.isNotEmpty;
    _maybeSaveCheckpoint(
      base,
      force: true,
      interrupted: interrupted,
      reason: base.error,
    );
    notifyListeners();

    // 自动抗截断：被长度上限截断或未收结束标记断流时，无缝续接最多 maxAutoContinueRounds 轮。
    if (!interrupted &&
        settings.aiAutoContinue &&
        !base.isEmpty &&
        maxAutoContinueRounds > 0 &&
        (base.isTruncated || base.usage.finishReason.trim().isEmpty)) {
      await _continueInternal(
        pack,
        nextAutoRound: 1,
        autoChain: true,
      );
      return;
    }

    if (!base.isEmpty) history.add(base);
  }

  /// 被截断或断流后「继续补完」：保留已生成的正文作为前缀，从断点处流式续接。
  Future<void> continueGenerating(ContextPack pack) =>
      _continueInternal(pack, nextAutoRound: 0, autoChain: false);

  Future<void> _continueInternal(
    ContextPack pack, {
    required int nextAutoRound,
    required bool autoChain,
  }) async {
    final current = _current;
    if (current == null || current.streaming) return;
    final route = routeFor(current.kind);
    if (route.isEmpty) return;

    _cancel?.cancel();
    final cancel = LlmCancelToken();
    _cancel = cancel;

    final prefix = current.text;
    final prevUsage = current.usage;
    var base = current.copyWith(
      streaming: true,
      cancelled: false,
      timedOut: false,
      error: '',
      usage: LlmChunk(
        promptTokens: prevUsage.promptTokens,
        completionTokens: prevUsage.completionTokens,
        cachedTokens: prevUsage.cachedTokens,
      ),
      autoContinueRound: nextAutoRound,
      maxAutoContinueRounds: autoChain ? maxAutoContinueRounds : 0,
    );
    _current = base;
    notifyListeners();

    final system = _lastSystemOverride.trim().isNotEmpty
        ? _lastSystemOverride.trim()
        : (_lastPromptOverride.isEmpty
              ? pack.system
              : '${pack.system}\n\n## 本次指令\n$_lastPromptOverride');
    final userMsg = _lastUserOverride.trim().isNotEmpty
        ? _lastUserOverride.trim()
        : pack.userMessage;
    final appendDelta = StringBuffer();
    final rawReason = StringBuffer(current.reasoning);
    final level = settings.thinkingLevel;
    final effectiveThinking = level.isExplicit ? level.enabled : _lastThinking;
    var timedOut = false;

    try {
      final stream = watchStreamIdleTimeout(
        llm.streamRoute(
          route,
          (provider, model) => LlmRequest(
            provider: provider,
            model: model,
            system: system,
            messages: [
              LlmMessage(LlmRole.user, userMsg),
              LlmMessage(LlmRole.assistant, prefix),
              const LlmMessage(
                LlmRole.user,
                '上一条输出被截断了，请从最后一个字之后无缝继续写完剩余部分，不要重复前面已经写出的内容。',
              ),
            ],
            temperature: effectiveThinking ? null : settings.temperature,
            maxTokens: (_lastMaxTokens != null && _lastMaxTokens! > 0)
                ? _lastMaxTokens
                : (settings.maxTokens > 0 ? settings.maxTokens : null),
            thinking: _lastThinking,
            thinkingBudget: _lastThinking ? 4096 : null,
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
          base = base.copyWith(
            error: chunk.error,
            usage: base.usage.merge(chunk),
            streaming: false,
            timedOut: timedOut,
          );
          break;
        }
        if (chunk.delta.isNotEmpty) appendDelta.write(chunk.delta);
        if (chunk.reasoning.isNotEmpty) rawReason.write(chunk.reasoning);
        final split = RegexPipeline.extractThinkingTags(
          appendDelta.toString(),
          streaming: !chunk.done,
        );
        base = base.copyWith(
          text: '$prefix${split.body}',
          reasoning: _joinThinking(rawReason.toString(), split.thinking),
          usage: base.usage.merge(chunk),
          streaming: !chunk.done,
        );
        _current = base;
        _maybeSaveCheckpoint(base, force: false, interrupted: true);
        notifyListeners();
      }
    } on Object catch (error) {
      base = base.copyWith(error: '$error', streaming: false);
    }
    if (cancel.isCancelled && !timedOut) {
      base = base.copyWith(streaming: false, cancelled: true);
    } else if (base.streaming) {
      base = base.copyWith(streaming: false, timedOut: timedOut);
    }
    _current = base;
    final interrupted =
        base.cancelled || base.timedOut || base.error.isNotEmpty;
    _maybeSaveCheckpoint(
      base,
      force: true,
      interrupted: interrupted,
      reason: base.error,
    );
    notifyListeners();

    if (autoChain &&
        !interrupted &&
        appendDelta.isNotEmpty &&
        nextAutoRound < maxAutoContinueRounds &&
        (base.isTruncated || base.usage.finishReason.trim().isEmpty)) {
      await _continueInternal(
        pack,
        nextAutoRound: nextAutoRound + 1,
        autoChain: true,
      );
      return;
    }
    if (autoChain && !base.isEmpty) {
      history.add(base);
    }
  }

  static String _joinThinking(String a, String b) {
    final ta = a.trim();
    final tb = b.trim();
    if (ta.isEmpty) return tb;
    if (tb.isEmpty) return ta;
    return '$ta\n\n$tb';
  }

  void cancel() {
    _cancel?.cancel();
    final current = _current;
    if (current != null) {
      _current = current.copyWith(streaming: false, cancelled: true);
      notifyListeners();
    }
  }

  void discard() {
    _cancel?.cancel();
    _current = null;
    if (_checkpointScope.isNotEmpty) {
      unawaited(settings.drafts.removeCheckpoint(_checkpointScope));
    }
    notifyListeners();
  }

  /// 重来一次：把上一次的区间、类型、要求与字数上限原样再发一遍。
  Future<void> retry(
    ContextPack pack, {
    required String target,
    bool thinking = false,
  }) async {
    final current = _current;
    if (current == null) return;
    await generate(
      kind: current.kind,
      pack: pack,
      target: target,
      start: current.start,
      end: current.end,
      promptOverride: _lastPromptOverride,
      systemOverride: _lastSystemOverride,
      userOverride: _lastUserOverride,
      maxTokens: _lastMaxTokens,
      thinking: thinking,
    );
  }

  /// 把当前建议落成历史（采纳/插入之后调用）。
  void settle() {
    final current = _current;
    if (current == null) return;
    history.add(current);
    _current = null;
    if (_checkpointScope.isNotEmpty) {
      unawaited(settings.drafts.removeCheckpoint(_checkpointScope));
    }
    notifyListeners();
  }

  @override
  void dispose() {
    final current = _current;
    if (current != null && current.streaming) {
      _maybeSaveCheckpoint(current, force: true, interrupted: true);
    }
    _cancel?.cancel();
    super.dispose();
  }
}
