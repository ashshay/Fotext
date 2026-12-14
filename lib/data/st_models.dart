import '../core/llm/provider_models.dart';

/// SillyTavern 角色卡模型（兼容 Character Card Spec V1 / V2 / V3）。
///
/// 大体积头像与表情图存于 `<appDocumentsDir>/tavern_assets/`，数据库只记相对路径。
class StCharacter {
  const StCharacter({
    required this.id,
    required this.name,
    this.nickname = '',
    this.avatarPath = '',
    this.description = '',
    this.personality = '',
    this.scenario = '',
    this.firstMes = '',
    this.mesExample = '',
    this.systemPrompt = '',
    this.postHistoryInstructions = '',
    this.alternateGreetings = const [],
    this.groupOnlyGreetings = const [],
    this.tags = const [],
    this.creator = '',
    this.creatorNotes = '',
    this.characterVersion = '',
    this.linkedLorebookId = '',
    this.extensions = const {},
    this.expressions = const {},
    this.favorite = false,
    this.talkativeness = 0.5,
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String name;

  /// V3 `nickname`：非空时替换 `{{char}}`。
  final String nickname;
  final String avatarPath;
  final String description;
  final String personality;
  final String scenario;
  final String firstMes;
  final String mesExample;
  final String systemPrompt;
  final String postHistoryInstructions;
  final List<String> alternateGreetings;
  final List<String> groupOnlyGreetings;
  final List<String> tags;
  final String creator;
  final String creatorNotes;
  final String characterVersion;

  /// 嵌入式 `character_book` 解出后对应的世界书 id。
  final String linkedLorebookId;

  /// 无损透传第三方扩展字段（如 `depth_prompt`、`regex_scripts`、`fav`）。
  final Map<String, Object?> extensions;

  /// 表情名（如 `happy` / `angry`）→ 本地图片路径映射（V3 assets 或手动绑定）。
  final Map<String, String> expressions;
  final bool favorite;

  /// 群聊发言积极度（0.0–1.0）。
  final double talkativeness;
  final int createdAt;
  final int updatedAt;

  /// 实际参与 `{{char}}` 替换的称呼。
  String get effectiveName => nickname.trim().isNotEmpty ? nickname.trim() : name;

  /// 单聊可用的全部开场白列表（含主开场白与备选开场白）。
  List<String> get allGreetings => <String>[
    if (firstMes.trim().isNotEmpty) firstMes,
    for (final g in alternateGreetings)
      if (g.trim().isNotEmpty) g,
  ];

  /// 角色卡扩展里附带的深度提示词（SillyTavern `extensions.depth_prompt`）。
  ({String prompt, int depth, LlmRole role})? get depthPrompt {
    final raw = extensions['depth_prompt'];
    if (raw is! Map) return null;
    final prompt = '${raw['prompt'] ?? ''}'.trim();
    if (prompt.isEmpty) return null;
    final depth = (raw['depth'] as num?)?.toInt() ?? 4;
    final roleRaw = raw['role'];
    final role = switch (roleRaw) {
      'user' || 1 => LlmRole.user,
      'assistant' || 2 => LlmRole.assistant,
      _ => LlmRole.system,
    };
    return (prompt: prompt, depth: depth.clamp(0, 999), role: role);
  }

  StCharacter copyWith({
    String? name,
    String? nickname,
    String? avatarPath,
    String? description,
    String? personality,
    String? scenario,
    String? firstMes,
    String? mesExample,
    String? systemPrompt,
    String? postHistoryInstructions,
    List<String>? alternateGreetings,
    List<String>? groupOnlyGreetings,
    List<String>? tags,
    String? creator,
    String? creatorNotes,
    String? characterVersion,
    String? linkedLorebookId,
    Map<String, Object?>? extensions,
    Map<String, String>? expressions,
    bool? favorite,
    double? talkativeness,
    int? createdAt,
    int? updatedAt,
  }) => StCharacter(
    id: id,
    name: name ?? this.name,
    nickname: nickname ?? this.nickname,
    avatarPath: avatarPath ?? this.avatarPath,
    description: description ?? this.description,
    personality: personality ?? this.personality,
    scenario: scenario ?? this.scenario,
    firstMes: firstMes ?? this.firstMes,
    mesExample: mesExample ?? this.mesExample,
    systemPrompt: systemPrompt ?? this.systemPrompt,
    postHistoryInstructions:
        postHistoryInstructions ?? this.postHistoryInstructions,
    alternateGreetings: alternateGreetings ?? this.alternateGreetings,
    groupOnlyGreetings: groupOnlyGreetings ?? this.groupOnlyGreetings,
    tags: tags ?? this.tags,
    creator: creator ?? this.creator,
    creatorNotes: creatorNotes ?? this.creatorNotes,
    characterVersion: characterVersion ?? this.characterVersion,
    linkedLorebookId: linkedLorebookId ?? this.linkedLorebookId,
    extensions: extensions ?? this.extensions,
    expressions: expressions ?? this.expressions,
    favorite: favorite ?? this.favorite,
    talkativeness: talkativeness ?? this.talkativeness,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'nickname': nickname,
    'avatarPath': avatarPath,
    'description': description,
    'personality': personality,
    'scenario': scenario,
    'firstMes': firstMes,
    'mesExample': mesExample,
    'systemPrompt': systemPrompt,
    'postHistoryInstructions': postHistoryInstructions,
    'alternateGreetings': alternateGreetings,
    'groupOnlyGreetings': groupOnlyGreetings,
    'tags': tags,
    'creator': creator,
    'creatorNotes': creatorNotes,
    'characterVersion': characterVersion,
    'linkedLorebookId': linkedLorebookId,
    'extensions': extensions,
    'expressions': expressions,
    'favorite': favorite,
    'talkativeness': talkativeness,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static StCharacter fromJson(Map<String, Object?> json) => StCharacter(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    nickname: '${json['nickname'] ?? ''}',
    avatarPath: '${json['avatarPath'] ?? ''}',
    description: '${json['description'] ?? ''}',
    personality: '${json['personality'] ?? ''}',
    scenario: '${json['scenario'] ?? ''}',
    firstMes: '${json['firstMes'] ?? ''}',
    mesExample: '${json['mesExample'] ?? ''}',
    systemPrompt: '${json['systemPrompt'] ?? ''}',
    postHistoryInstructions: '${json['postHistoryInstructions'] ?? ''}',
    alternateGreetings: _stringList(json['alternateGreetings']),
    groupOnlyGreetings: _stringList(json['groupOnlyGreetings']),
    tags: _stringList(json['tags']),
    creator: '${json['creator'] ?? ''}',
    creatorNotes: '${json['creatorNotes'] ?? ''}',
    characterVersion: '${json['characterVersion'] ?? ''}',
    linkedLorebookId: '${json['linkedLorebookId'] ?? ''}',
    extensions: _objectMap(json['extensions']),
    expressions: _stringMap(json['expressions']),
    favorite: json['favorite'] == true,
    talkativeness: ((json['talkativeness'] as num?)?.toDouble() ?? 0.5).clamp(
      0.0,
      1.0,
    ),
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 用户人设注入位置。
enum StPersonaPosition {
  inPrompt('按预设位置'),
  topOfAn('作者注释上方'),
  bottomOfAn('作者注释下方'),
  atDepth('对话深度注入');

  const StPersonaPosition(this.label);

  final String label;

  static StPersonaPosition byName(String name) =>
      StPersonaPosition.values.firstWhere(
        (v) => v.name == name,
        orElse: () => StPersonaPosition.inPrompt,
      );
}

/// 用户人设（Persona）：支持多套身份、默认人设与按角色绑定。
class StPersona {
  const StPersona({
    required this.id,
    required this.name,
    this.avatarPath = '',
    this.description = '',
    this.injectionPosition = StPersonaPosition.inPrompt,
    this.injectionDepth = 2,
    this.injectionRole = LlmRole.system,
    this.isDefault = false,
    this.boundCharacterIds = const [],
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final String avatarPath;
  final String description;
  final StPersonaPosition injectionPosition;
  final int injectionDepth;
  final LlmRole injectionRole;
  final bool isDefault;
  final List<String> boundCharacterIds;
  final int updatedAt;

  StPersona copyWith({
    String? name,
    String? avatarPath,
    String? description,
    StPersonaPosition? injectionPosition,
    int? injectionDepth,
    LlmRole? injectionRole,
    bool? isDefault,
    List<String>? boundCharacterIds,
    int? updatedAt,
  }) => StPersona(
    id: id,
    name: name ?? this.name,
    avatarPath: avatarPath ?? this.avatarPath,
    description: description ?? this.description,
    injectionPosition: injectionPosition ?? this.injectionPosition,
    injectionDepth: injectionDepth ?? this.injectionDepth,
    injectionRole: injectionRole ?? this.injectionRole,
    isDefault: isDefault ?? this.isDefault,
    boundCharacterIds: boundCharacterIds ?? this.boundCharacterIds,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'avatarPath': avatarPath,
    'description': description,
    'injectionPosition': injectionPosition.name,
    'injectionDepth': injectionDepth,
    'injectionRole': injectionRole.name,
    'isDefault': isDefault,
    'boundCharacterIds': boundCharacterIds,
    'updatedAt': updatedAt,
  };

  static StPersona fromJson(Map<String, Object?> json) => StPersona(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? '你'}',
    avatarPath: '${json['avatarPath'] ?? ''}',
    description: '${json['description'] ?? ''}',
    injectionPosition: StPersonaPosition.byName(
      '${json['injectionPosition'] ?? 'inPrompt'}',
    ),
    injectionDepth: (json['injectionDepth'] as num?)?.toInt() ?? 2,
    injectionRole: LlmRole.byName('${json['injectionRole'] ?? 'system'}'),
    isDefault: json['isDefault'] == true,
    boundCharacterIds: _stringList(json['boundCharacterIds']),
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 世界书归属范围。
enum StLorebookScope {
  global('全局世界书'),
  character('角色绑定'),
  chat('对话绑定'),
  book('小说绑定');

  const StLorebookScope(this.label);

  final String label;

  static StLorebookScope byName(String name) =>
      StLorebookScope.values.firstWhere(
        (v) => v.name == name,
        orElse: () => StLorebookScope.global,
      );
}

/// SillyTavern World Info 世界书容器。
class StLorebook {
  const StLorebook({
    required this.id,
    required this.name,
    this.description = '',
    this.scope = StLorebookScope.global,
    this.scanDepth = 4,
    this.tokenBudget = 2048,
    this.recursiveScanning = true,
    this.maxRecursionSteps = 3,
    this.globalEnabled = false,
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final String description;
  final StLorebookScope scope;
  final int scanDepth;
  final int tokenBudget;
  final bool recursiveScanning;
  final int maxRecursionSteps;
  final bool globalEnabled;
  final int updatedAt;

  StLorebook copyWith({
    String? name,
    String? description,
    StLorebookScope? scope,
    int? scanDepth,
    int? tokenBudget,
    bool? recursiveScanning,
    int? maxRecursionSteps,
    bool? globalEnabled,
    int? updatedAt,
  }) => StLorebook(
    id: id,
    name: name ?? this.name,
    description: description ?? this.description,
    scope: scope ?? this.scope,
    scanDepth: scanDepth ?? this.scanDepth,
    tokenBudget: tokenBudget ?? this.tokenBudget,
    recursiveScanning: recursiveScanning ?? this.recursiveScanning,
    maxRecursionSteps: maxRecursionSteps ?? this.maxRecursionSteps,
    globalEnabled: globalEnabled ?? this.globalEnabled,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'scope': scope.name,
    'scanDepth': scanDepth,
    'tokenBudget': tokenBudget,
    'recursiveScanning': recursiveScanning,
    'maxRecursionSteps': maxRecursionSteps,
    'globalEnabled': globalEnabled,
    'updatedAt': updatedAt,
  };

  static StLorebook fromJson(Map<String, Object?> json) => StLorebook(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? '未命名世界书'}',
    description: '${json['description'] ?? ''}',
    scope: StLorebookScope.byName('${json['scope'] ?? 'global'}'),
    scanDepth: (json['scanDepth'] as num?)?.toInt() ?? 4,
    tokenBudget: (json['tokenBudget'] as num?)?.toInt() ?? 2048,
    recursiveScanning: json['recursiveScanning'] != false,
    maxRecursionSteps: (json['maxRecursionSteps'] as num?)?.toInt() ?? 3,
    globalEnabled: json['globalEnabled'] == true,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 次关键词选择逻辑（与 SillyTavern `selectiveLogic` 数值对齐）。
enum StSelectiveLogic {
  andAny(0, '任一次词命中 (AND ANY)'),
  notAll(1, '非全次词命中 (NOT ALL)'),
  notAny(2, '次词全不命中 (NOT ANY)'),
  andAll(3, '全部次词命中 (AND ALL)');

  const StSelectiveLogic(this.stCode, this.label);

  final int stCode;
  final String label;

  static StSelectiveLogic byCode(int? code) =>
      StSelectiveLogic.values.firstWhere(
        (v) => v.stCode == code,
        orElse: () => StSelectiveLogic.andAny,
      );

  static StSelectiveLogic byName(String name) =>
      StSelectiveLogic.values.firstWhere(
        (v) => v.name == name,
        orElse: () => StSelectiveLogic.andAny,
      );
}

/// 世界书条目的注入位置（与 SillyTavern `position` 数值对齐）。
enum StLorePosition {
  beforeChar(0, '角色定义前'),
  afterChar(1, '角色定义后'),
  beforeAn(2, '作者注释前'),
  afterAn(3, '作者注释后'),
  atDepth(4, '按深度注入 @D'),
  beforeEm(5, '示例对话前'),
  afterEm(6, '示例对话后');

  const StLorePosition(this.stCode, this.label);

  final int stCode;
  final String label;

  static StLorePosition byCode(int? code) => StLorePosition.values.firstWhere(
    (v) => v.stCode == code,
    orElse: () => StLorePosition.beforeChar,
  );

  static StLorePosition byName(String name) => StLorePosition.values.firstWhere(
    (v) => v.name == name,
    orElse: () => StLorePosition.beforeChar,
  );
}

/// 世界书单条条目（完整对标 SillyTavern World Info Entry）。
class StLoreEntry {
  const StLoreEntry({
    required this.id,
    required this.lorebookId,
    this.uid = 0,
    this.name = '',
    this.keys = const [],
    this.secondaryKeys = const [],
    this.selective = true,
    this.selectiveLogic = StSelectiveLogic.andAny,
    this.content = '',
    this.constant = false,
    this.enabled = true,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.useRegex = false,
    this.probability = 100,
    this.useProbability = true,
    this.position = StLorePosition.beforeChar,
    this.depth = 4,
    this.role = LlmRole.system,
    this.insertionOrder = 100,
    this.scanDepthOverride,
    this.sticky = 0,
    this.cooldown = 0,
    this.delay = 0,
    this.excludeRecursion = false,
    this.preventRecursion = false,
    this.ignoreBudget = false,
    this.extra = const {},
  });

  final String id;
  final String lorebookId;
  final int uid;
  final String name;
  final List<String> keys;
  final List<String> secondaryKeys;
  final bool selective;
  final StSelectiveLogic selectiveLogic;
  final String content;

  /// 常驻蓝灯：无视关键词直接注入。
  final bool constant;
  final bool enabled;
  final bool caseSensitive;
  final bool matchWholeWords;
  final bool useRegex;

  /// 0–100 触发概率。
  final int probability;
  final bool useProbability;
  final StLorePosition position;
  final int depth;
  final LlmRole role;
  final int insertionOrder;
  final int? scanDepthOverride;

  /// 触发后持续保持激活 N 轮。
  final int sticky;

  /// 触发后冷却 N 轮不再触发。
  final int cooldown;

  /// 至少经过 N 条消息后才允许激活。
  final int delay;

  /// 不被其他条目的正文递归激活。
  final bool excludeRecursion;

  /// 本条目正文不参与下一轮递归扫描。
  final bool preventRecursion;

  /// 不受世界书 token 预算裁剪。
  final bool ignoreBudget;
  final Map<String, Object?> extra;

  StLoreEntry copyWith({
    int? uid,
    String? name,
    List<String>? keys,
    List<String>? secondaryKeys,
    bool? selective,
    StSelectiveLogic? selectiveLogic,
    String? content,
    bool? constant,
    bool? enabled,
    bool? caseSensitive,
    bool? matchWholeWords,
    bool? useRegex,
    int? probability,
    bool? useProbability,
    StLorePosition? position,
    int? depth,
    LlmRole? role,
    int? insertionOrder,
    int? scanDepthOverride,
    bool clearScanDepthOverride = false,
    int? sticky,
    int? cooldown,
    int? delay,
    bool? excludeRecursion,
    bool? preventRecursion,
    bool? ignoreBudget,
    Map<String, Object?>? extra,
  }) => StLoreEntry(
    id: id,
    lorebookId: lorebookId,
    uid: uid ?? this.uid,
    name: name ?? this.name,
    keys: keys ?? this.keys,
    secondaryKeys: secondaryKeys ?? this.secondaryKeys,
    selective: selective ?? this.selective,
    selectiveLogic: selectiveLogic ?? this.selectiveLogic,
    content: content ?? this.content,
    constant: constant ?? this.constant,
    enabled: enabled ?? this.enabled,
    caseSensitive: caseSensitive ?? this.caseSensitive,
    matchWholeWords: matchWholeWords ?? this.matchWholeWords,
    useRegex: useRegex ?? this.useRegex,
    probability: probability ?? this.probability,
    useProbability: useProbability ?? this.useProbability,
    position: position ?? this.position,
    depth: depth ?? this.depth,
    role: role ?? this.role,
    insertionOrder: insertionOrder ?? this.insertionOrder,
    scanDepthOverride: clearScanDepthOverride
        ? null
        : (scanDepthOverride ?? this.scanDepthOverride),
    sticky: sticky ?? this.sticky,
    cooldown: cooldown ?? this.cooldown,
    delay: delay ?? this.delay,
    excludeRecursion: excludeRecursion ?? this.excludeRecursion,
    preventRecursion: preventRecursion ?? this.preventRecursion,
    ignoreBudget: ignoreBudget ?? this.ignoreBudget,
    extra: extra ?? this.extra,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'lorebookId': lorebookId,
    'uid': uid,
    'name': name,
    'keys': keys,
    'secondaryKeys': secondaryKeys,
    'selective': selective,
    'selectiveLogic': selectiveLogic.stCode,
    'content': content,
    'constant': constant,
    'enabled': enabled,
    'caseSensitive': caseSensitive,
    'matchWholeWords': matchWholeWords,
    'useRegex': useRegex,
    'probability': probability,
    'useProbability': useProbability,
    'position': position.stCode,
    'depth': depth,
    'role': role.name,
    'insertionOrder': insertionOrder,
    if (scanDepthOverride != null) 'scanDepthOverride': scanDepthOverride,
    'sticky': sticky,
    'cooldown': cooldown,
    'delay': delay,
    'excludeRecursion': excludeRecursion,
    'preventRecursion': preventRecursion,
    'ignoreBudget': ignoreBudget,
    'extra': extra,
  };

  static StLoreEntry fromJson(Map<String, Object?> json) => StLoreEntry(
    id: '${json['id'] ?? ''}',
    lorebookId: '${json['lorebookId'] ?? ''}',
    uid: (json['uid'] as num?)?.toInt() ?? 0,
    name: '${json['name'] ?? ''}',
    keys: _stringList(json['keys']),
    secondaryKeys: _stringList(json['secondaryKeys']),
    selective: json['selective'] != false,
    selectiveLogic: json['selectiveLogic'] is num
        ? StSelectiveLogic.byCode((json['selectiveLogic'] as num).toInt())
        : StSelectiveLogic.byName('${json['selectiveLogic'] ?? ''}'),
    content: '${json['content'] ?? ''}',
    constant: json['constant'] == true,
    enabled: json['enabled'] != false,
    caseSensitive: json['caseSensitive'] == true,
    matchWholeWords: json['matchWholeWords'] == true,
    useRegex: json['useRegex'] == true,
    probability: ((json['probability'] as num?)?.toInt() ?? 100).clamp(0, 100),
    useProbability: json['useProbability'] != false,
    position: json['position'] is num
        ? StLorePosition.byCode((json['position'] as num).toInt())
        : StLorePosition.byName('${json['position'] ?? ''}'),
    depth: (json['depth'] as num?)?.toInt() ?? 4,
    role: LlmRole.byName('${json['role'] ?? 'system'}'),
    insertionOrder: (json['insertionOrder'] as num?)?.toInt() ?? 100,
    scanDepthOverride: (json['scanDepthOverride'] as num?)?.toInt(),
    sticky: (json['sticky'] as num?)?.toInt() ?? 0,
    cooldown: (json['cooldown'] as num?)?.toInt() ?? 0,
    delay: (json['delay'] as num?)?.toInt() ?? 0,
    excludeRecursion: json['excludeRecursion'] == true,
    preventRecursion: json['preventRecursion'] == true,
    ignoreBudget: json['ignoreBudget'] == true,
    extra: _objectMap(json['extra']),
  );
}

/// Prompt Manager 单条提示词块（支持内置 Marker 与自定义提示词）。
class StPromptBlock {
  const StPromptBlock({
    required this.identifier,
    required this.name,
    this.role = LlmRole.system,
    this.content = '',
    this.systemPrompt = false,
    this.marker = false,
    this.injectionPosition = 0,
    this.injectionDepth = 4,
    this.injectionOrder = 100,
    this.forbidOverrides = false,
  });

  final String identifier;
  final String name;
  final LlmRole role;
  final String content;
  final bool systemPrompt;

  /// 是否动态占位符（如 `chatHistory` / `worldInfoBefore` / `charDescription`）。
  final bool marker;

  /// `0 = relative`（按编排列表顺序），`1 = inChat`（按深度注入聊天历史）。
  final int injectionPosition;
  final int injectionDepth;
  final int injectionOrder;
  final bool forbidOverrides;

  bool get isInChat => injectionPosition == 1;

  StPromptBlock copyWith({
    String? name,
    LlmRole? role,
    String? content,
    bool? systemPrompt,
    bool? marker,
    int? injectionPosition,
    int? injectionDepth,
    int? injectionOrder,
    bool? forbidOverrides,
  }) => StPromptBlock(
    identifier: identifier,
    name: name ?? this.name,
    role: role ?? this.role,
    content: content ?? this.content,
    systemPrompt: systemPrompt ?? this.systemPrompt,
    marker: marker ?? this.marker,
    injectionPosition: injectionPosition ?? this.injectionPosition,
    injectionDepth: injectionDepth ?? this.injectionDepth,
    injectionOrder: injectionOrder ?? this.injectionOrder,
    forbidOverrides: forbidOverrides ?? this.forbidOverrides,
  );

  Map<String, Object?> toJson() => {
    'identifier': identifier,
    'name': name,
    'role': role.name,
    'content': content,
    'system_prompt': systemPrompt,
    'marker': marker,
    'injection_position': injectionPosition,
    'injection_depth': injectionDepth,
    'injection_order': injectionOrder,
    'forbid_overrides': forbidOverrides,
  };

  static StPromptBlock fromJson(Map<String, Object?> json) => StPromptBlock(
    identifier: '${json['identifier'] ?? ''}',
    name: '${json['name'] ?? json['identifier'] ?? ''}',
    role: LlmRole.byName('${json['role'] ?? 'system'}'),
    content: '${json['content'] ?? ''}',
    systemPrompt: json['system_prompt'] == true || json['systemPrompt'] == true,
    marker: json['marker'] == true,
    injectionPosition:
        (json['injection_position'] as num?)?.toInt() ??
        (json['injectionPosition'] as num?)?.toInt() ??
        0,
    injectionDepth:
        (json['injection_depth'] as num?)?.toInt() ??
        (json['injectionDepth'] as num?)?.toInt() ??
        4,
    injectionOrder:
        (json['injection_order'] as num?)?.toInt() ??
        (json['injectionOrder'] as num?)?.toInt() ??
        100,
    forbidOverrides:
        json['forbid_overrides'] == true || json['forbidOverrides'] == true,
  );
}

/// Prompt Manager 排序与开关条目。
class StPromptOrderItem {
  const StPromptOrderItem({required this.identifier, this.enabled = true});

  final String identifier;
  final bool enabled;

  StPromptOrderItem copyWith({bool? enabled}) =>
      StPromptOrderItem(identifier: identifier, enabled: enabled ?? this.enabled);

  Map<String, Object?> toJson() => {
    'identifier': identifier,
    'enabled': enabled,
  };

  static StPromptOrderItem fromJson(Map<String, Object?> json) =>
      StPromptOrderItem(
        identifier: '${json['identifier'] ?? ''}',
        enabled: json['enabled'] != false,
      );
}

/// Chat Completion 预设：采样参数 + Prompt Manager 编排 + 辅助指令。
class StPreset {
  const StPreset({
    required this.id,
    required this.name,
    this.builtin = false,
    this.sampling = const LlmSamplingParams(temperature: 1.0, topP: 0.95),
    this.prompts = const [],
    this.promptOrder = const [],
    this.postProcessing = PromptPostProcessing.merge,
    this.contextSize = 16384,
    this.maxTokens = 2048,
    this.prefill = '',
    this.wiFormat = '{0}',
    this.scenarioFormat = '[Scenario: {{scenario}}]',
    this.personalityFormat = '[{{char}}\'s personality: {{personality}}]',
    this.impersonationPrompt =
        '[请以 {{user}} 的第一人称视角写一段自然的下一句回复，直接输出正文，不要替 {{char}} 发言。]',
    this.continueNudgePrompt =
        '[请从上一条消息中断的地方无缝续写，不要重复已写内容。]',
    this.groupNudgePrompt = '[请以 {{char}} 的身份自然接续当前群聊对话。]',
    this.newChatPrompt = '[开始一段新的故事]',
    this.wiScanDepth = 4,
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final bool builtin;
  final LlmSamplingParams sampling;
  final List<StPromptBlock> prompts;
  final List<StPromptOrderItem> promptOrder;
  final PromptPostProcessing postProcessing;
  final int contextSize;
  final int maxTokens;

  /// 尾条 assistant 预填文本（支持 Claude 等模型的 Prefill）。
  final String prefill;
  final String wiFormat;
  final String scenarioFormat;
  final String personalityFormat;
  final String impersonationPrompt;
  final String continueNudgePrompt;
  final String groupNudgePrompt;
  final String newChatPrompt;
  final int wiScanDepth;
  final int updatedAt;

  StPreset copyWith({
    String? name,
    bool? builtin,
    LlmSamplingParams? sampling,
    List<StPromptBlock>? prompts,
    List<StPromptOrderItem>? promptOrder,
    PromptPostProcessing? postProcessing,
    int? contextSize,
    int? maxTokens,
    String? prefill,
    String? wiFormat,
    String? scenarioFormat,
    String? personalityFormat,
    String? impersonationPrompt,
    String? continueNudgePrompt,
    String? groupNudgePrompt,
    String? newChatPrompt,
    int? wiScanDepth,
    int? updatedAt,
  }) => StPreset(
    id: id,
    name: name ?? this.name,
    builtin: builtin ?? this.builtin,
    sampling: sampling ?? this.sampling,
    prompts: prompts ?? this.prompts,
    promptOrder: promptOrder ?? this.promptOrder,
    postProcessing: postProcessing ?? this.postProcessing,
    contextSize: contextSize ?? this.contextSize,
    maxTokens: maxTokens ?? this.maxTokens,
    prefill: prefill ?? this.prefill,
    wiFormat: wiFormat ?? this.wiFormat,
    scenarioFormat: scenarioFormat ?? this.scenarioFormat,
    personalityFormat: personalityFormat ?? this.personalityFormat,
    impersonationPrompt: impersonationPrompt ?? this.impersonationPrompt,
    continueNudgePrompt: continueNudgePrompt ?? this.continueNudgePrompt,
    groupNudgePrompt: groupNudgePrompt ?? this.groupNudgePrompt,
    newChatPrompt: newChatPrompt ?? this.newChatPrompt,
    wiScanDepth: wiScanDepth ?? this.wiScanDepth,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'builtin': builtin,
    'sampling': sampling.toJson(),
    'prompts': [for (final p in prompts) p.toJson()],
    'promptOrder': [for (final o in promptOrder) o.toJson()],
    'postProcessing': postProcessing.name,
    'contextSize': contextSize,
    'maxTokens': maxTokens,
    'prefill': prefill,
    'wiFormat': wiFormat,
    'scenarioFormat': scenarioFormat,
    'personalityFormat': personalityFormat,
    'impersonationPrompt': impersonationPrompt,
    'continueNudgePrompt': continueNudgePrompt,
    'groupNudgePrompt': groupNudgePrompt,
    'newChatPrompt': newChatPrompt,
    'wiScanDepth': wiScanDepth,
    'updatedAt': updatedAt,
  };

  static StPreset fromJson(Map<String, Object?> json) => StPreset(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? '未命名预设'}',
    builtin: json['builtin'] == true,
    sampling: LlmSamplingParams.fromJson(_objectMap(json['sampling'])),
    prompts: [
      for (final item in (json['prompts'] as List?) ?? const [])
        if (item is Map)
          StPromptBlock.fromJson(item.cast<String, Object?>()),
    ],
    promptOrder: [
      for (final item in (json['promptOrder'] as List?) ?? const [])
        if (item is Map)
          StPromptOrderItem.fromJson(item.cast<String, Object?>()),
    ],
    postProcessing: PromptPostProcessing.byName(
      '${json['postProcessing'] ?? 'merge'}',
    ),
    contextSize: (json['contextSize'] as num?)?.toInt() ?? 16384,
    maxTokens: (json['maxTokens'] as num?)?.toInt() ?? 2048,
    prefill: '${json['prefill'] ?? ''}',
    wiFormat: '${json['wiFormat'] ?? '{0}'}',
    scenarioFormat: '${json['scenarioFormat'] ?? '[Scenario: {{scenario}}]'}',
    personalityFormat:
        '${json['personalityFormat'] ?? '[{{char}}\'s personality: {{personality}}]'}',
    impersonationPrompt:
        '${json['impersonationPrompt'] ?? '[请以 {{user}} 的第一人称视角写一段自然的下一句回复，直接输出正文，不要替 {{char}} 发言。]'}',
    continueNudgePrompt:
        '${json['continueNudgePrompt'] ?? '[请从上一条消息中断的地方无缝续写，不要重复已写内容。]'}',
    groupNudgePrompt:
        '${json['groupNudgePrompt'] ?? '[请以 {{char}} 的身份自然接续当前群聊对话。]'}',
    newChatPrompt: '${json['newChatPrompt'] ?? '[开始一段新的故事]'}',
    wiScanDepth: (json['wiScanDepth'] as num?)?.toInt() ?? 4,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 正则脚本作用域。
enum StRegexScope {
  global('全局正则'),
  character('角色专属'),
  preset('预设绑定');

  const StRegexScope(this.label);

  final String label;

  static StRegexScope byName(String name) => StRegexScope.values.firstWhere(
    (v) => v.name == name,
    orElse: () => StRegexScope.global,
  );
}

/// SillyTavern Regex 脚本（兼容 placement / markdownOnly / promptOnly / depth）。
class StRegexScript {
  const StRegexScript({
    required this.id,
    required this.name,
    this.scope = StRegexScope.global,
    this.characterId = '',
    this.findRegex = '',
    this.replaceString = '',
    this.trimStrings = const [],
    this.placement = const [placementAiOutput],
    this.disabled = false,
    this.markdownOnly = false,
    this.promptOnly = false,
    this.runOnEdit = false,
    this.substituteRegex = 0,
    this.minDepth,
    this.maxDepth,
    this.sortIndex = 0,
  });

  static const int placementUserInput = 1;
  static const int placementAiOutput = 2;
  static const int placementSlashCommand = 3;
  static const int placementWorldInfo = 5;
  static const int placementReasoning = 6;

  final String id;
  final String name;
  final StRegexScope scope;
  final String characterId;
  final String findRegex;
  final String replaceString;
  final List<String> trimStrings;
  final List<int> placement;
  final bool disabled;

  /// 仅影响 UI 展示，不改存储与提示词。
  final bool markdownOnly;

  /// 仅影响发往 AI 的提示词，不改存储与 UI 展示。
  final bool promptOnly;
  final bool runOnEdit;

  /// `0 = 不替换宏`，`1 = 原样替换宏`，`2 = 宏展开后正则转义`。
  final int substituteRegex;
  final int? minDepth;
  final int? maxDepth;
  final int sortIndex;

  StRegexScript copyWith({
    String? name,
    StRegexScope? scope,
    String? characterId,
    String? findRegex,
    String? replaceString,
    List<String>? trimStrings,
    List<int>? placement,
    bool? disabled,
    bool? markdownOnly,
    bool? promptOnly,
    bool? runOnEdit,
    int? substituteRegex,
    int? minDepth,
    bool clearMinDepth = false,
    int? maxDepth,
    bool clearMaxDepth = false,
    int? sortIndex,
  }) => StRegexScript(
    id: id,
    name: name ?? this.name,
    scope: scope ?? this.scope,
    characterId: characterId ?? this.characterId,
    findRegex: findRegex ?? this.findRegex,
    replaceString: replaceString ?? this.replaceString,
    trimStrings: trimStrings ?? this.trimStrings,
    placement: placement ?? this.placement,
    disabled: disabled ?? this.disabled,
    markdownOnly: markdownOnly ?? this.markdownOnly,
    promptOnly: promptOnly ?? this.promptOnly,
    runOnEdit: runOnEdit ?? this.runOnEdit,
    substituteRegex: substituteRegex ?? this.substituteRegex,
    minDepth: clearMinDepth ? null : (minDepth ?? this.minDepth),
    maxDepth: clearMaxDepth ? null : (maxDepth ?? this.maxDepth),
    sortIndex: sortIndex ?? this.sortIndex,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'scriptName': name,
    'scope': scope.name,
    'characterId': characterId,
    'findRegex': findRegex,
    'replaceString': replaceString,
    'trimStrings': trimStrings,
    'placement': placement,
    'disabled': disabled,
    'markdownOnly': markdownOnly,
    'promptOnly': promptOnly,
    'runOnEdit': runOnEdit,
    'substituteRegex': substituteRegex,
    'minDepth': minDepth,
    'maxDepth': maxDepth,
    'sortIndex': sortIndex,
  };

  static StRegexScript fromJson(Map<String, Object?> json) => StRegexScript(
    id: '${json['id'] ?? ''}',
    name: '${json['scriptName'] ?? json['name'] ?? '未命名正则'}',
    scope: StRegexScope.byName('${json['scope'] ?? 'global'}'),
    characterId: '${json['characterId'] ?? ''}',
    findRegex: '${json['findRegex'] ?? ''}',
    replaceString: '${json['replaceString'] ?? ''}',
    trimStrings: _stringList(json['trimStrings']),
    placement: [
      for (final p in (json['placement'] as List?) ?? const [2])
        if (p is num) p.toInt(),
    ],
    disabled: json['disabled'] == true,
    markdownOnly: json['markdownOnly'] == true,
    promptOnly: json['promptOnly'] == true,
    runOnEdit: json['runOnEdit'] == true,
    substituteRegex: (json['substituteRegex'] as num?)?.toInt() ?? 0,
    minDepth: (json['minDepth'] as num?)?.toInt(),
    maxDepth: (json['maxDepth'] as num?)?.toInt(),
    sortIndex: (json['sortIndex'] as num?)?.toInt() ?? 0,
  );
}

/// 群聊发言策略（对齐 SillyTavern Activation Strategy）。
enum StGroupStrategy {
  natural(0, '自然点名'),
  list(1, '顺序轮流'),
  pooled(2, '随机池'),
  manual(3, '手动点名');

  const StGroupStrategy(this.stCode, this.label);

  final int stCode;
  final String label;

  static StGroupStrategy byCode(int? code) => StGroupStrategy.values.firstWhere(
    (v) => v.stCode == code,
    orElse: () => StGroupStrategy.natural,
  );

  static StGroupStrategy byName(String name) =>
      StGroupStrategy.values.firstWhere(
        (v) => v.name == name,
        orElse: () => StGroupStrategy.natural,
      );
}

/// 多角色群聊房间。
class StGroup {
  const StGroup({
    required this.id,
    required this.name,
    this.avatarPath = '',
    this.description = '',
    this.memberIds = const [],
    this.disabledMemberIds = const [],
    this.strategy = StGroupStrategy.natural,
    this.allowSelfResponse = false,
    this.autoMode = false,
    this.linkedLorebookIds = const [],
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final String avatarPath;
  final String description;
  final List<String> memberIds;
  final List<String> disabledMemberIds;
  final StGroupStrategy strategy;
  final bool allowSelfResponse;
  final bool autoMode;
  final List<String> linkedLorebookIds;
  final int createdAt;
  final int updatedAt;

  List<String> get activeMemberIds => [
    for (final m in memberIds)
      if (!disabledMemberIds.contains(m)) m,
  ];

  StGroup copyWith({
    String? name,
    String? avatarPath,
    String? description,
    List<String>? memberIds,
    List<String>? disabledMemberIds,
    StGroupStrategy? strategy,
    bool? allowSelfResponse,
    bool? autoMode,
    List<String>? linkedLorebookIds,
    int? createdAt,
    int? updatedAt,
  }) => StGroup(
    id: id,
    name: name ?? this.name,
    avatarPath: avatarPath ?? this.avatarPath,
    description: description ?? this.description,
    memberIds: memberIds ?? this.memberIds,
    disabledMemberIds: disabledMemberIds ?? this.disabledMemberIds,
    strategy: strategy ?? this.strategy,
    allowSelfResponse: allowSelfResponse ?? this.allowSelfResponse,
    autoMode: autoMode ?? this.autoMode,
    linkedLorebookIds: linkedLorebookIds ?? this.linkedLorebookIds,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'avatarPath': avatarPath,
    'description': description,
    'memberIds': memberIds,
    'disabledMemberIds': disabledMemberIds,
    'strategy': strategy.name,
    'allowSelfResponse': allowSelfResponse,
    'autoMode': autoMode,
    'linkedLorebookIds': linkedLorebookIds,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static StGroup fromJson(Map<String, Object?> json) => StGroup(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? '未命名群聊'}',
    avatarPath: '${json['avatarPath'] ?? ''}',
    description: '${json['description'] ?? ''}',
    memberIds: _stringList(json['memberIds']),
    disabledMemberIds: _stringList(json['disabledMemberIds']),
    strategy: StGroupStrategy.byName('${json['strategy'] ?? 'natural'}'),
    allowSelfResponse: json['allowSelfResponse'] == true,
    autoMode: json['autoMode'] == true,
    linkedLorebookIds: _stringList(json['linkedLorebookIds']),
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 作者注释（Author's Note）：会话级场景备忘与导演指令。
class StAuthorsNote {
  const StAuthorsNote({
    this.content = '',
    this.depth = 4,
    this.role = LlmRole.system,
    this.interval = 1,
    this.position = 0,
  });

  final String content;
  final int depth;
  final LlmRole role;

  /// `0` = 暂停注入，`1` = 每轮注入，`N` = 每 N 条消息注入一次。
  final int interval;

  /// `0 = inChat @D`，`1 = beforeScenario`，`2 = afterScenario`。
  final int position;

  bool get isActive => content.trim().isNotEmpty && interval > 0;

  StAuthorsNote copyWith({
    String? content,
    int? depth,
    LlmRole? role,
    int? interval,
    int? position,
  }) => StAuthorsNote(
    content: content ?? this.content,
    depth: depth ?? this.depth,
    role: role ?? this.role,
    interval: interval ?? this.interval,
    position: position ?? this.position,
  );

  Map<String, Object?> toJson() => {
    'content': content,
    'depth': depth,
    'role': role.name,
    'interval': interval,
    'position': position,
  };

  static StAuthorsNote fromJson(Map<String, Object?>? json) {
    if (json == null) return const StAuthorsNote();
    return StAuthorsNote(
      content: '${json['content'] ?? ''}',
      depth: (json['depth'] as num?)?.toInt() ?? 4,
      role: LlmRole.byName('${json['role'] ?? 'system'}'),
      interval: (json['interval'] as num?)?.toInt() ?? 1,
      position: (json['position'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 世界书条目的时序状态（Sticky / Cooldown），随聊天记录持久化。
class StTimedEffectState {
  const StTimedEffectState({
    this.stickyRemaining = const {},
    this.cooldownRemaining = const {},
  });

  final Map<String, int> stickyRemaining;
  final Map<String, int> cooldownRemaining;

  Map<String, Object?> toJson() => {
    'sticky': stickyRemaining,
    'cooldown': cooldownRemaining,
  };

  static StTimedEffectState fromJson(Map<String, Object?>? json) {
    if (json == null) return const StTimedEffectState();
    Map<String, int> intMap(Object? raw) {
      if (raw is! Map) return const {};
      return {
        for (final e in raw.entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
      };
    }

    return StTimedEffectState(
      stickyRemaining: intMap(json['sticky']),
      cooldownRemaining: intMap(json['cooldown']),
    );
  }
}

/// 酒馆对话会话（支持单聊、群聊、分支、作者注释、滚动摘要、局部变量）。
class StChat {
  const StChat({
    required this.id,
    required this.title,
    this.characterId = '',
    this.groupId = '',
    this.personaId = '',
    this.presetId = '',
    this.parentChatId = '',
    this.branchFromMessageId = '',
    this.authorsNote = const StAuthorsNote(),
    this.systemPromptOverride = '',
    this.summary = '',
    this.summaryUpToSeq = 0,
    this.variables = const {},
    this.linkedLorebookIds = const [],
    this.timedEffects = const StTimedEffectState(),
    this.backgroundPath = '',
    this.messageCount = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String title;
  final String characterId;
  final String groupId;
  final String personaId;
  final String presetId;
  final String parentChatId;
  final String branchFromMessageId;
  final StAuthorsNote authorsNote;

  /// 单会话专属系统提示词覆写；留空则使用预设/角色卡主提示，支持 `{{original}}` 追加。
  final String systemPromptOverride;
  final String summary;
  final int summaryUpToSeq;
  final Map<String, String> variables;
  final List<String> linkedLorebookIds;
  final StTimedEffectState timedEffects;
  final String backgroundPath;
  final int messageCount;
  final int createdAt;
  final int updatedAt;

  bool get isGroup => groupId.isNotEmpty;
  bool get isBranch => parentChatId.isNotEmpty;

  StChat copyWith({
    String? title,
    String? characterId,
    String? groupId,
    String? personaId,
    String? presetId,
    String? parentChatId,
    String? branchFromMessageId,
    StAuthorsNote? authorsNote,
    String? systemPromptOverride,
    String? summary,
    int? summaryUpToSeq,
    Map<String, String>? variables,
    List<String>? linkedLorebookIds,
    StTimedEffectState? timedEffects,
    String? backgroundPath,
    int? messageCount,
    int? createdAt,
    int? updatedAt,
  }) => StChat(
    id: id,
    title: title ?? this.title,
    characterId: characterId ?? this.characterId,
    groupId: groupId ?? this.groupId,
    personaId: personaId ?? this.personaId,
    presetId: presetId ?? this.presetId,
    parentChatId: parentChatId ?? this.parentChatId,
    branchFromMessageId: branchFromMessageId ?? this.branchFromMessageId,
    authorsNote: authorsNote ?? this.authorsNote,
    systemPromptOverride: systemPromptOverride ?? this.systemPromptOverride,
    summary: summary ?? this.summary,
    summaryUpToSeq: summaryUpToSeq ?? this.summaryUpToSeq,
    variables: variables ?? this.variables,
    linkedLorebookIds: linkedLorebookIds ?? this.linkedLorebookIds,
    timedEffects: timedEffects ?? this.timedEffects,
    backgroundPath: backgroundPath ?? this.backgroundPath,
    messageCount: messageCount ?? this.messageCount,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'characterId': characterId,
    'groupId': groupId,
    'personaId': personaId,
    'presetId': presetId,
    'parentChatId': parentChatId,
    'branchFromMessageId': branchFromMessageId,
    'authorsNote': authorsNote.toJson(),
    'systemPromptOverride': systemPromptOverride,
    'summary': summary,
    'summaryUpToSeq': summaryUpToSeq,
    'variables': variables,
    'linkedLorebookIds': linkedLorebookIds,
    'timedEffects': timedEffects.toJson(),
    'backgroundPath': backgroundPath,
    'messageCount': messageCount,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static StChat fromJson(Map<String, Object?> json) => StChat(
    id: '${json['id'] ?? ''}',
    title: '${json['title'] ?? '新对话'}',
    characterId: '${json['characterId'] ?? ''}',
    groupId: '${json['groupId'] ?? ''}',
    personaId: '${json['personaId'] ?? ''}',
    presetId: '${json['presetId'] ?? ''}',
    parentChatId: '${json['parentChatId'] ?? ''}',
    branchFromMessageId: '${json['branchFromMessageId'] ?? ''}',
    authorsNote: StAuthorsNote.fromJson(_objectMap(json['authorsNote'])),
    systemPromptOverride: '${json['systemPromptOverride'] ?? ''}',
    summary: '${json['summary'] ?? ''}',
    summaryUpToSeq: (json['summaryUpToSeq'] as num?)?.toInt() ?? 0,
    variables: _stringMap(json['variables']),
    linkedLorebookIds: _stringList(json['linkedLorebookIds']),
    timedEffects: StTimedEffectState.fromJson(_objectMap(json['timedEffects'])),
    backgroundPath: '${json['backgroundPath'] ?? ''}',
    messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 单条聊天楼层（原生支持多候选 Swipes 与思维链存储）。
class StMessage {
  const StMessage({
    required this.id,
    required this.chatId,
    required this.seq,
    required this.role,
    this.speakerName = '',
    this.speakerCharId = '',
    this.swipes = const [''],
    this.swipeIndex = 0,
    this.reasoningSwipes = const [],
    this.isHidden = false,
    this.tokenCount = 0,
    this.extra = const {},
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String chatId;
  final int seq;
  final LlmRole role;
  final String speakerName;
  final String speakerCharId;
  final List<String> swipes;
  final int swipeIndex;
  final List<String> reasoningSwipes;

  /// 为 true 时此楼层不送入模型上下文（ST 的隐藏楼层 / 旁白标记）。
  final bool isHidden;
  final int tokenCount;
  final Map<String, Object?> extra;
  final int createdAt;
  final int updatedAt;

  int get swipeCount => swipes.isEmpty ? 1 : swipes.length;

  int get safeSwipeIndex =>
      swipes.isEmpty ? 0 : swipeIndex.clamp(0, swipes.length - 1);

  String get activeText => swipes.isEmpty ? '' : swipes[safeSwipeIndex];

  String get activeReasoning {
    final idx = safeSwipeIndex;
    if (idx < 0 || idx >= reasoningSwipes.length) return '';
    return reasoningSwipes[idx];
  }

  /// 用新文本更新当前选中的 swipe。
  StMessage withActiveText(String text, {String? reasoning}) {
    final list = swipes.isEmpty ? <String>[''] : List<String>.of(swipes);
    final idx = safeSwipeIndex;
    list[idx] = text;
    var rList = List<String>.of(reasoningSwipes);
    if (reasoning != null) {
      while (rList.length <= idx) {
        rList.add('');
      }
      rList[idx] = reasoning;
    }
    return copyWith(swipes: list, reasoningSwipes: rList);
  }

  /// 追加一个新的候选 swipe 并切到它。
  StMessage appendSwipe(String text, {String reasoning = ''}) {
    final list = [...swipes, text];
    final rList = List<String>.of(reasoningSwipes);
    while (rList.length < list.length - 1) {
      rList.add('');
    }
    rList.add(reasoning);
    return copyWith(
      swipes: list,
      swipeIndex: list.length - 1,
      reasoningSwipes: rList,
    );
  }

  StMessage copyWith({
    int? seq,
    LlmRole? role,
    String? speakerName,
    String? speakerCharId,
    List<String>? swipes,
    int? swipeIndex,
    List<String>? reasoningSwipes,
    bool? isHidden,
    int? tokenCount,
    Map<String, Object?>? extra,
    int? createdAt,
    int? updatedAt,
  }) => StMessage(
    id: id,
    chatId: chatId,
    seq: seq ?? this.seq,
    role: role ?? this.role,
    speakerName: speakerName ?? this.speakerName,
    speakerCharId: speakerCharId ?? this.speakerCharId,
    swipes: swipes ?? this.swipes,
    swipeIndex: swipeIndex ?? this.swipeIndex,
    reasoningSwipes: reasoningSwipes ?? this.reasoningSwipes,
    isHidden: isHidden ?? this.isHidden,
    tokenCount: tokenCount ?? this.tokenCount,
    extra: extra ?? this.extra,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'chatId': chatId,
    'seq': seq,
    'role': role.name,
    'speakerName': speakerName,
    'speakerCharId': speakerCharId,
    'swipes': swipes,
    'swipeIndex': swipeIndex,
    'reasoningSwipes': reasoningSwipes,
    'isHidden': isHidden,
    'tokenCount': tokenCount,
    'extra': extra,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  static StMessage fromJson(Map<String, Object?> json) {
    final swipes = _stringList(json['swipes']);
    return StMessage(
      id: '${json['id'] ?? ''}',
      chatId: '${json['chatId'] ?? ''}',
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      role: LlmRole.byName('${json['role'] ?? 'assistant'}'),
      speakerName: '${json['speakerName'] ?? ''}',
      speakerCharId: '${json['speakerCharId'] ?? ''}',
      swipes: swipes.isEmpty ? const [''] : swipes,
      swipeIndex: (json['swipeIndex'] as num?)?.toInt() ?? 0,
      reasoningSwipes: _stringList(json['reasoningSwipes']),
      isHidden: json['isHidden'] == true,
      tokenCount: (json['tokenCount'] as num?)?.toInt() ?? 0,
      extra: _objectMap(json['extra']),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 快捷回复胶囊按钮（Quick Replies）。
class StQuickReply {
  const StQuickReply({
    required this.id,
    this.setName = '默认',
    required this.label,
    required this.message,
    this.autoSend = true,
    this.sortIndex = 0,
    this.enabled = true,
  });

  final String id;
  final String setName;
  final String label;
  final String message;
  final bool autoSend;
  final int sortIndex;
  final bool enabled;

  StQuickReply copyWith({
    String? setName,
    String? label,
    String? message,
    bool? autoSend,
    int? sortIndex,
    bool? enabled,
  }) => StQuickReply(
    id: id,
    setName: setName ?? this.setName,
    label: label ?? this.label,
    message: message ?? this.message,
    autoSend: autoSend ?? this.autoSend,
    sortIndex: sortIndex ?? this.sortIndex,
    enabled: enabled ?? this.enabled,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'setName': setName,
    'label': label,
    'message': message,
    'autoSend': autoSend,
    'sortIndex': sortIndex,
    'enabled': enabled,
  };

  static StQuickReply fromJson(Map<String, Object?> json) => StQuickReply(
    id: '${json['id'] ?? ''}',
    setName: '${json['setName'] ?? '默认'}',
    label: '${json['label'] ?? ''}',
    message: '${json['message'] ?? ''}',
    autoSend: json['autoSend'] != false,
    sortIndex: (json['sortIndex'] as num?)?.toInt() ?? 0,
    enabled: json['enabled'] != false,
  );
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const [];
  return [for (final item in raw) '$item'];
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  return {for (final e in raw.entries) '${e.key}': '${e.value}'};
}

Map<String, Object?> _objectMap(Object? raw) {
  if (raw is! Map) return const {};
  return raw.cast<String, Object?>();
}
