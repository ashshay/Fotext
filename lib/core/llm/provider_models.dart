/// 三大底层流式协议。所有服务商最终都走这三种之一。
enum LlmProtocol {
  openai('OpenAI 兼容'),
  anthropic('Anthropic Messages'),
  gemini('Google Gemini');

  const LlmProtocol(this.label);

  final String label;

  static LlmProtocol byName(String name) => LlmProtocol.values.firstWhere(
    (p) => p.name == name,
    orElse: () => LlmProtocol.openai,
  );
}

/// 内置服务商的分类，只用于配置页分组展示。
enum ProviderGroup {
  global('国际旗舰'),
  domestic('国内主力'),
  aggregator('聚合路由'),
  local('本地推理'),
  custom('自定义');

  const ProviderGroup(this.label);

  final String label;

  static ProviderGroup byName(String name) => ProviderGroup.values.firstWhere(
    (g) => g.name == name,
    orElse: () => ProviderGroup.custom,
  );
}

/// 一条服务商配置：预设与用户新增的自定义渠道是同一个模型，只有 [presetId] 不同。
class ProviderConfig {
  const ProviderConfig({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    this.apiKey = '',
    this.models = const [],
    this.headers = const {},
    this.extraBody = const {},
    this.group = ProviderGroup.custom,
    this.presetId = '',
    this.enabled = true,
    this.sortIndex = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final LlmProtocol protocol;

  /// 不含尾部斜杠的根地址，例如 `https://api.deepseek.com/v1`。
  final String baseUrl;
  final String apiKey;

  /// 已知模型清单；空表示靠 `/models` 拉取或手填。
  final List<String> models;

  /// 额外请求头（OpenRouter 的 HTTP-Referer / X-Title 之类）。
  final Map<String, String> headers;

  /// 额外请求体字段（temperature / top_p / thinking 开关），合并在默认体上。
  final Map<String, Object?> extraBody;

  final ProviderGroup group;

  /// 命中内置预设时记下预设 id（用于「恢复默认」与模型清单同步）；自定义为空。
  final String presetId;
  final bool enabled;
  final int sortIndex;
  final int updatedAt;

  bool get isConfigured =>
      apiKey.trim().isNotEmpty || group == ProviderGroup.local;

  String get displayHost {
    final uri = Uri.tryParse(baseUrl);
    return uri?.host ?? baseUrl;
  }

  ProviderConfig copyWith({
    String? name,
    LlmProtocol? protocol,
    String? baseUrl,
    String? apiKey,
    List<String>? models,
    Map<String, String>? headers,
    Map<String, Object?>? extraBody,
    ProviderGroup? group,
    String? presetId,
    bool? enabled,
    int? sortIndex,
    int? updatedAt,
  }) => ProviderConfig(
    id: id,
    name: name ?? this.name,
    protocol: protocol ?? this.protocol,
    baseUrl: baseUrl ?? this.baseUrl,
    apiKey: apiKey ?? this.apiKey,
    models: models ?? this.models,
    headers: headers ?? this.headers,
    extraBody: extraBody ?? this.extraBody,
    group: group ?? this.group,
    presetId: presetId ?? this.presetId,
    enabled: enabled ?? this.enabled,
    sortIndex: sortIndex ?? this.sortIndex,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'protocol': protocol.name,
    'baseUrl': baseUrl,
    'apiKey': apiKey,
    'models': models,
    'headers': headers,
    'extraBody': extraBody,
    'group': group.name,
    'presetId': presetId,
    'enabled': enabled,
    'sortIndex': sortIndex,
    'updatedAt': updatedAt,
  };

  static ProviderConfig fromJson(Map<String, Object?> json) => ProviderConfig(
    id: '${json['id']}',
    name: '${json['name'] ?? ''}',
    protocol: LlmProtocol.byName('${json['protocol'] ?? 'openai'}'),
    baseUrl: '${json['baseUrl'] ?? ''}',
    apiKey: '${json['apiKey'] ?? ''}',
    models: [for (final m in (json['models'] as List?) ?? const []) '$m'],
    headers: {
      for (final e in ((json['headers'] as Map?) ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
    extraBody: {
      for (final e in ((json['extraBody'] as Map?) ?? const {}).entries)
        '${e.key}': e.value,
    },
    group: ProviderGroup.byName('${json['group'] ?? 'custom'}'),
    presetId: '${json['presetId'] ?? ''}',
    enabled: json['enabled'] == true,
    sortIndex: (json['sortIndex'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 按任务细分的模型路由槽位：让写作、润色、推理、共创对话、章节梗概、
/// 章节标题、酒馆对话与酒馆摘要均可独立选模型，留空时自动沿回退链跟随。
enum ModelRouteSlot {
  text('正文模型', '正文', '写全章 / 续写 / 自由写作（也是其他槽位留空时的默认兜底）'),
  polish('润色改写模型', '润色', '润色 / 扩写 / 精简 / 润色对白 / 酒馆对话改写落章'),
  reasoning('推理模型', '推理', '给走向 / 整章审稿；留空跟随正文模型'),
  chat('共创对话模型', '对话', '编辑器侧边跟书 AI 多轮对话；留空跟随正文模型'),
  summary('章节梗概模型', '梗概', '章节梗概总结与写前静默生成梗概；留空跟随正文模型'),
  title('章节标题模型', '标题', 'AI 生成章节候选标题；留空跟随梗概 / 正文模型'),
  tavern('酒馆模型', '酒馆', '酒馆角色扮演回复 / 续写 / 代写；留空跟随正文模型'),
  tavernSummary('酒馆摘要模型', '酒馆摘要', '酒馆长对话滚动摘要；留空跟随梗概 / 酒馆模型');

  const ModelRouteSlot(this.label, this.shortLabel, this.description);

  final String label;
  final String shortLabel;
  final String description;
}

/// 按任务分工的模型路由：仅填正文模型即可全站可用，其余槽位按需单独覆盖。
class ModelRoute {
  const ModelRoute({
    this.text = '',
    this.polish = '',
    this.reasoning = '',
    this.chat = '',
    this.summary = '',
    this.title = '',
    this.tavern = '',
    this.tavernSummary = '',
  });

  /// `providerId::model`；空表示还没有配置（将按槽位回退链跟随）。
  final String text;
  final String polish;
  final String reasoning;
  final String chat;
  final String summary;
  final String title;

  /// 酒馆角色扮演主力路由；空时回退到 [text]。
  final String tavern;
  final String tavernSummary;

  bool get isEmpty =>
      text.isEmpty &&
      polish.isEmpty &&
      reasoning.isEmpty &&
      chat.isEmpty &&
      summary.isEmpty &&
      title.isEmpty &&
      tavern.isEmpty &&
      tavernSummary.isEmpty;

  /// 实际用于酒馆对话的路由：没单配时自动借用正文模型。
  String get effectiveTavern => tavern.isNotEmpty ? tavern : text;

  /// 读取某槽位显式保存的原始路由（未单独指定时为空串）。
  String rawFor(ModelRouteSlot slot) => switch (slot) {
    ModelRouteSlot.text => text.trim(),
    ModelRouteSlot.polish => polish.trim(),
    ModelRouteSlot.reasoning => reasoning.trim(),
    ModelRouteSlot.chat => chat.trim(),
    ModelRouteSlot.summary => summary.trim(),
    ModelRouteSlot.title => title.trim(),
    ModelRouteSlot.tavern => tavern.trim(),
    ModelRouteSlot.tavernSummary => tavernSummary.trim(),
  };

  List<ModelRouteSlot> _fallbackChain(ModelRouteSlot slot) => switch (slot) {
    ModelRouteSlot.text => const [
      ModelRouteSlot.text,
      ModelRouteSlot.reasoning,
      ModelRouteSlot.summary,
      ModelRouteSlot.tavern,
    ],
    ModelRouteSlot.polish => const [
      ModelRouteSlot.polish,
      ModelRouteSlot.text,
      ModelRouteSlot.reasoning,
      ModelRouteSlot.summary,
      ModelRouteSlot.tavern,
    ],
    ModelRouteSlot.reasoning => const [
      ModelRouteSlot.reasoning,
      ModelRouteSlot.text,
      ModelRouteSlot.summary,
      ModelRouteSlot.tavern,
    ],
    ModelRouteSlot.chat => const [
      ModelRouteSlot.chat,
      ModelRouteSlot.text,
      ModelRouteSlot.reasoning,
      ModelRouteSlot.summary,
      ModelRouteSlot.tavern,
    ],
    ModelRouteSlot.summary => const [
      ModelRouteSlot.summary,
      ModelRouteSlot.text,
      ModelRouteSlot.reasoning,
      ModelRouteSlot.tavern,
    ],
    ModelRouteSlot.title => const [
      ModelRouteSlot.title,
      ModelRouteSlot.summary,
      ModelRouteSlot.text,
      ModelRouteSlot.reasoning,
      ModelRouteSlot.tavern,
    ],
    ModelRouteSlot.tavern => const [ModelRouteSlot.tavern, ModelRouteSlot.text],
    ModelRouteSlot.tavernSummary => const [
      ModelRouteSlot.tavernSummary,
      ModelRouteSlot.summary,
      ModelRouteSlot.tavern,
      ModelRouteSlot.text,
    ],
  };

  /// 按各业务入口的真实回退顺序解析某槽位实际生效的路由。
  String effectiveFor(ModelRouteSlot slot) {
    for (final candidate in _fallbackChain(slot)) {
      final value = rawFor(candidate);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// 当前槽位实际借用的是哪一个上游槽位；若已单独指定或整链为空则返回 null。
  ModelRouteSlot? fallbackSourceFor(ModelRouteSlot slot) {
    if (rawFor(slot).isNotEmpty) return null;
    for (final candidate in _fallbackChain(slot).skip(1)) {
      if (rawFor(candidate).isNotEmpty) return candidate;
    }
    return null;
  }

  /// 若清除 [slot] 的单独指定，是否仍有上游兜底路由可用。
  bool hasFallbackWithout(ModelRouteSlot slot) {
    if (slot == ModelRouteSlot.text) return false;
    for (final candidate in _fallbackChain(slot).skip(1)) {
      if (rawFor(candidate).isNotEmpty) return true;
    }
    return false;
  }

  /// 当前槽位是否未单独指定而正在借用其他槽位。
  bool isFallbackFor(ModelRouteSlot slot) => fallbackSourceFor(slot) != null;

  /// 返回更新指定槽位后的新 [ModelRoute]。
  ModelRoute withSlot(ModelRouteSlot slot, String route) => switch (slot) {
    ModelRouteSlot.text => copyWith(text: route),
    ModelRouteSlot.polish => copyWith(polish: route),
    ModelRouteSlot.reasoning => copyWith(reasoning: route),
    ModelRouteSlot.chat => copyWith(chat: route),
    ModelRouteSlot.summary => copyWith(summary: route),
    ModelRouteSlot.title => copyWith(title: route),
    ModelRouteSlot.tavern => copyWith(tavern: route),
    ModelRouteSlot.tavernSummary => copyWith(tavernSummary: route),
  };

  ModelRoute copyWith({
    String? text,
    String? polish,
    String? reasoning,
    String? chat,
    String? summary,
    String? title,
    String? tavern,
    String? tavernSummary,
  }) => ModelRoute(
    text: text ?? this.text,
    polish: polish ?? this.polish,
    reasoning: reasoning ?? this.reasoning,
    chat: chat ?? this.chat,
    summary: summary ?? this.summary,
    title: title ?? this.title,
    tavern: tavern ?? this.tavern,
    tavernSummary: tavernSummary ?? this.tavernSummary,
  );

  Map<String, Object?> toJson() => {
    'text': text,
    'polish': polish,
    'reasoning': reasoning,
    'chat': chat,
    'summary': summary,
    'title': title,
    'tavern': tavern,
    'tavernSummary': tavernSummary,
  };

  static ModelRoute fromJson(Map<String, Object?>? json) => ModelRoute(
    text: '${json?['text'] ?? ''}',
    polish: '${json?['polish'] ?? ''}',
    reasoning: '${json?['reasoning'] ?? ''}',
    chat: '${json?['chat'] ?? ''}',
    summary: '${json?['summary'] ?? ''}',
    title: '${json?['title'] ?? ''}',
    tavern: '${json?['tavern'] ?? ''}',
    tavernSummary: '${json?['tavernSummary'] ?? ''}',
  );
}

/// 一条「providerId::model」拆开后的选择。
class RouteTarget {
  const RouteTarget({required this.providerId, required this.model});

  final String providerId;
  final String model;

  static RouteTarget? parse(String raw) {
    final at = raw.indexOf('::');
    if (at <= 0) return null;
    final provider = raw.substring(0, at);
    final model = raw.substring(at + 2);
    if (provider.isEmpty || model.isEmpty) return null;
    return RouteTarget(providerId: provider, model: model);
  }

  @override
  String toString() => '$providerId::$model';
}

/// 一次流式回复里冒出来的东西：正文增量、思维链增量、用量与结束原因。
class LlmChunk {
  const LlmChunk({
    this.delta = '',
    this.reasoning = '',
    this.done = false,
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.cachedTokens = 0,
    this.finishReason = '',
    this.error,
  });

  final String delta;
  final String reasoning;
  final bool done;
  final int promptTokens;
  final int completionTokens;

  /// 命中服务端提示缓存的 token 数（DeepSeek 硬盘缓存 / Anthropic cache_read）。
  final int cachedTokens;
  final String finishReason;
  final String? error;

  bool get hasUsage => promptTokens > 0 || completionTokens > 0;

  /// 是否包含有效生成内容（用于流式无输出空闲超时重置；心跳与纯用量块不算）。
  bool get hasOutput => delta.isNotEmpty || reasoning.isNotEmpty;

  /// 服务端提示缓存命中率（0.0–1.0）；未上报输入或无命中时返回 null。
  double? get cacheHitRatio => (promptTokens > 0 && cachedTokens > 0)
      ? (cachedTokens / promptTokens).clamp(0.0, 1.0)
      : null;

  /// 是否因为达到 `max_tokens` 长度上限而被模型截断（兼容 OpenAI / Anthropic / Gemini）。
  bool get isTruncated {
    final r = finishReason.trim().toLowerCase();
    return r == 'length' || r == 'max_tokens';
  }

  /// 是否被模型内容安全 / 版权 / 拒答策略中途拦停。
  bool get isContentBlocked {
    final r = finishReason.trim().toLowerCase();
    return r == 'content_filter' ||
        r == 'safety' ||
        r == 'recitation' ||
        r == 'prohibited_content' ||
        r == 'blocklist' ||
        r == 'spii' ||
        r == 'refusal';
  }

  /// 异常结束原因（正常收尾 `stop` / `end_turn` 返回空串）。
  String get abnormalFinishWarning {
    final raw = finishReason.trim();
    if (raw.isEmpty) return '';
    if (isTruncated) {
      return '输出已达长度上限被截断（$raw），可点「继续补完」接着写，或调高限定字数 / 最大回复 Token';
    }
    if (isContentBlocked) {
      return '生成被模型安全或审核策略中途拦停（$raw）';
    }
    final lower = raw.toLowerCase();
    if (lower == 'stop' || lower == 'end_turn' || lower == 'stop_sequence') {
      return '';
    }
    return '生成异常结束（$raw）';
  }

  LlmChunk merge(LlmChunk other) => LlmChunk(
    delta: '$delta${other.delta}',
    reasoning: '$reasoning${other.reasoning}',
    done: done || other.done,
    promptTokens: promptTokens + other.promptTokens,
    completionTokens: completionTokens + other.completionTokens,
    cachedTokens: cachedTokens + other.cachedTokens,
    finishReason: other.finishReason.isEmpty
        ? finishReason
        : other.finishReason,
    error: other.error ?? error,
  );
}

/// 模型思考强度：设置页统一选一档，三家协议再各自换算成原生参数。
enum ThinkingLevel {
  auto('自动', ''),
  off('关闭', 'none'),
  low('低', 'low'),
  medium('中', 'medium'),
  high('高', 'high');

  const ThinkingLevel(this.label, this.effort);

  final String label;

  /// OpenAI 兼容请求的 `reasoning_effort` 取值。
  final String effort;

  bool get isExplicit => this != ThinkingLevel.auto;

  /// 是否要开启思考（auto 交给调用方按任务默认处理）。
  bool get enabled =>
      this == ThinkingLevel.low ||
      this == ThinkingLevel.medium ||
      this == ThinkingLevel.high;

  /// Claude / Gemini 的思考预算（token）；关闭与自动由适配器另行处理。
  int? get budgetTokens => switch (this) {
    ThinkingLevel.low => 1024,
    ThinkingLevel.medium => 4096,
    ThinkingLevel.high => 8192,
    ThinkingLevel.auto || ThinkingLevel.off => null,
  };

  /// 宽松解析：设置持久化、酒馆预设的 `reasoning_effort` 与外部 JSON 都走这里。
  static ThinkingLevel parse(String? raw) {
    final value = (raw ?? '').trim().toLowerCase();
    return switch (value) {
      '' || 'auto' || 'default' => ThinkingLevel.auto,
      'off' || 'none' || 'disabled' => ThinkingLevel.off,
      'low' || 'minimal' => ThinkingLevel.low,
      'medium' || 'med' => ThinkingLevel.medium,
      'high' || 'xhigh' || 'max' => ThinkingLevel.high,
      _ => ThinkingLevel.auto,
    };
  }
}

/// 提示词消息后处理策略（对齐 SillyTavern Prompt Post-Processing）。
enum PromptPostProcessing {
  none('原样发送'),
  merge('合并连续同角色'),
  semiStrict('半严格交替'),
  strict('严格交替（首条须为 user）'),
  singleUser('压平为单条 user');

  const PromptPostProcessing(this.label);

  final String label;

  static PromptPostProcessing byName(String name) =>
      PromptPostProcessing.values.firstWhere(
        (v) => v.name == name,
        orElse: () => PromptPostProcessing.none,
      );
}

/// 完整采样参数包：支持 SillyTavern 预设透传，未指定的项不写入请求体。
class LlmSamplingParams {
  const LlmSamplingParams({
    this.temperature,
    this.topP,
    this.topK,
    this.minP,
    this.frequencyPenalty,
    this.presencePenalty,
    this.repetitionPenalty,
    this.stopSequences = const [],
    this.seed,
    this.reasoningEffort = '',
    this.geminiSafetyOff = false,
  });

  final double? temperature;
  final double? topP;
  final int? topK;
  final double? minP;
  final double? frequencyPenalty;
  final double? presencePenalty;
  final double? repetitionPenalty;
  final List<String> stopSequences;
  final int? seed;

  /// OpenAI / 聚合路由推理强度：'' / 'low' / 'medium' / 'high'。
  final String reasoningEffort;

  /// Gemini 是否附带 `BLOCK_NONE` 安全阈值（由用户显式开启）。
  final bool geminiSafetyOff;

  LlmSamplingParams copyWith({
    double? temperature,
    bool clearTemperature = false,
    double? topP,
    bool clearTopP = false,
    int? topK,
    bool clearTopK = false,
    double? minP,
    bool clearMinP = false,
    double? frequencyPenalty,
    bool clearFrequencyPenalty = false,
    double? presencePenalty,
    bool clearPresencePenalty = false,
    double? repetitionPenalty,
    bool clearRepetitionPenalty = false,
    List<String>? stopSequences,
    int? seed,
    bool clearSeed = false,
    String? reasoningEffort,
    bool? geminiSafetyOff,
  }) => LlmSamplingParams(
    temperature: clearTemperature ? null : (temperature ?? this.temperature),
    topP: clearTopP ? null : (topP ?? this.topP),
    topK: clearTopK ? null : (topK ?? this.topK),
    minP: clearMinP ? null : (minP ?? this.minP),
    frequencyPenalty: clearFrequencyPenalty
        ? null
        : (frequencyPenalty ?? this.frequencyPenalty),
    presencePenalty: clearPresencePenalty
        ? null
        : (presencePenalty ?? this.presencePenalty),
    repetitionPenalty: clearRepetitionPenalty
        ? null
        : (repetitionPenalty ?? this.repetitionPenalty),
    stopSequences: stopSequences ?? this.stopSequences,
    seed: clearSeed ? null : (seed ?? this.seed),
    reasoningEffort: reasoningEffort ?? this.reasoningEffort,
    geminiSafetyOff: geminiSafetyOff ?? this.geminiSafetyOff,
  );

  Map<String, Object?> toJson() => {
    if (temperature != null) 'temperature': temperature,
    if (topP != null) 'topP': topP,
    if (topK != null) 'topK': topK,
    if (minP != null) 'minP': minP,
    if (frequencyPenalty != null) 'frequencyPenalty': frequencyPenalty,
    if (presencePenalty != null) 'presencePenalty': presencePenalty,
    if (repetitionPenalty != null) 'repetitionPenalty': repetitionPenalty,
    if (stopSequences.isNotEmpty) 'stopSequences': stopSequences,
    if (seed != null) 'seed': seed,
    if (reasoningEffort.isNotEmpty) 'reasoningEffort': reasoningEffort,
    if (geminiSafetyOff) 'geminiSafetyOff': true,
  };

  static LlmSamplingParams fromJson(Map<String, Object?>? json) {
    if (json == null) return const LlmSamplingParams();
    double? d(String k) => (json[k] as num?)?.toDouble();
    int? i(String k) => (json[k] as num?)?.toInt();
    return LlmSamplingParams(
      temperature: d('temperature'),
      topP: d('topP') ?? d('top_p'),
      topK: i('topK') ?? i('top_k'),
      minP: d('minP') ?? d('min_p'),
      frequencyPenalty: d('frequencyPenalty') ?? d('frequency_penalty'),
      presencePenalty: d('presencePenalty') ?? d('presence_penalty'),
      repetitionPenalty: d('repetitionPenalty') ?? d('repetition_penalty'),
      stopSequences: [
        for (final s in (json['stopSequences'] as List?) ?? const [])
          if ('$s'.isNotEmpty) '$s',
      ],
      seed: i('seed'),
      reasoningEffort: '${json['reasoningEffort'] ?? ''}',
      geminiSafetyOff: json['geminiSafetyOff'] == true,
    );
  }
}

/// 一次请求要发给模型的输入。
class LlmRequest {
  const LlmRequest({
    required this.provider,
    required this.model,
    required this.messages,
    this.system = '',
    this.temperature,
    this.maxTokens,
    this.thinking = false,
    this.thinkingBudget,
    this.thinkingLevel = ThinkingLevel.auto,
    this.sampling = const LlmSamplingParams(),
    this.postProcessing = PromptPostProcessing.none,
    this.stream = true,
  });

  final ProviderConfig provider;
  final String model;
  final List<LlmMessage> messages;

  /// 系统提示；Anthropic 走顶层 `system` 字段，Gemini 走 `systemInstruction`。
  final String system;
  final double? temperature;
  final int? maxTokens;

  /// 旧调用点的开关与预算；[thinkingLevel] 为显式档位时以档位为准。
  final bool thinking;
  final int? thinkingBudget;
  final ThinkingLevel thinkingLevel;
  final LlmSamplingParams sampling;
  final PromptPostProcessing postProcessing;

  /// 为 false 时改走非流式完整 JSON 响应（适合不稳定的中转站或代理）。
  final bool stream;

  /// 兼容旧调用点：优先 `temperature` 字段，否则退回 `sampling.temperature`。
  double? get effectiveTemperature => temperature ?? sampling.temperature;

  /// 实际生效的思考档位：
  /// 1. 请求上显式的 [thinkingLevel] 优先；
  /// 2. 否则兼容 SillyTavern 预设带来的 `sampling.reasoningEffort`；
  /// 3. 都没有时保持 [ThinkingLevel.auto]，由各任务以 [thinking] 为准。
  ThinkingLevel get effectiveThinkingLevel {
    if (thinkingLevel.isExplicit) return thinkingLevel;
    final fromPreset = ThinkingLevel.parse(sampling.reasoningEffort);
    return fromPreset.isExplicit ? fromPreset : ThinkingLevel.auto;
  }
}

enum LlmRole {
  system,
  user,
  assistant;

  static LlmRole byName(String name) => LlmRole.values.firstWhere(
    (r) => r.name == name.toLowerCase(),
    orElse: () => LlmRole.system,
  );
}

class LlmMessage {
  const LlmMessage(
    this.role,
    this.content, {
    this.cacheable = false,
    this.name = '',
  });

  final LlmRole role;
  final String content;

  /// Anthropic 的 `cache_control` 断点：长篇固定设定集与酒馆稳定前缀挂一次缓存省八成费用。
  final bool cacheable;

  /// 可选发言者名（OpenAI `name` 或群聊内部标记）。
  final String name;
}
