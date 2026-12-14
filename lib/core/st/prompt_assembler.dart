import '../../data/st_models.dart';
import '../context_packer.dart' show estimateTokens;
import '../llm/provider_models.dart';
import 'macro_engine.dart';
import 'regex_pipeline.dart';
import 'world_info_engine.dart';

/// 本次生成模式：普通回复 / 续写最后一条 / 扮演用户代写。
enum TavernGenMode {
  normal,
  continueLast,
  impersonate,
}

/// Prompt 检视器的一条明细块（完全透明展示发往 API 的每一层）。
class PromptInspectBlock {
  const PromptInspectBlock({
    required this.label,
    required this.role,
    required this.content,
    required this.tokens,
    this.cacheable = false,
  });

  final String label;
  final LlmRole role;
  final String content;
  final int tokens;
  final bool cacheable;
}

/// Prompt Manager 拼装产物。
class AssembledPrompt {
  const AssembledPrompt({
    required this.messages,
    required this.inspectBlocks,
    required this.worldInfo,
    required this.estimatedTokens,
    required this.budgetTokens,
    required this.truncatedMessages,
    required this.updatedChatVars,
    required this.updatedGlobalVars,
  });

  final List<LlmMessage> messages;
  final List<PromptInspectBlock> inspectBlocks;
  final WorldInfoResult worldInfo;
  final int estimatedTokens;
  final int budgetTokens;
  final int truncatedMessages;
  final Map<String, String> updatedChatVars;
  final Map<String, String> updatedGlobalVars;
}

/// Prompt 拼装请求。
class PromptAssembleRequest {
  const PromptAssembleRequest({
    required this.preset,
    required this.character,
    required this.persona,
    required this.chat,
    required this.messages,
    this.group,
    this.groupMembers = const [],
    this.loreEntries = const [],
    this.loreTokenBudget = 2048,
    this.loreScanDepth = 4,
    this.loreRecursive = true,
    this.loreMaxRecursion = 3,
    this.regexScripts = const [],
    this.globalVars = const {},
    this.mode = TavernGenMode.normal,
    this.enablePromptCache = true,
    this.now,
  });

  final StPreset preset;
  final StCharacter character;
  final StPersona persona;
  final StChat chat;
  final List<StMessage> messages;
  final StGroup? group;
  final List<StCharacter> groupMembers;
  final List<StLoreEntry> loreEntries;
  final int loreTokenBudget;
  final int loreScanDepth;
  final bool loreRecursive;
  final int loreMaxRecursion;
  final List<StRegexScript> regexScripts;
  final Map<String, String> globalVars;
  final TavernGenMode mode;
  final bool enablePromptCache;
  final DateTime? now;
}

/// 内置三套干净可用的 SillyTavern Chat Completion 预设。
final List<StPreset> builtinStPresets = <StPreset>[
  StPreset(
    id: 'builtin-st-narrative',
    name: '沉浸叙事中文（默认）',
    builtin: true,
    sampling: const LlmSamplingParams(
      temperature: 0.95,
      topP: 0.95,
      geminiSafetyOff: true,
    ),
    postProcessing: PromptPostProcessing.merge,
    contextSize: 65536,
    maxTokens: 0,
    prompts: _defaultPromptBlocks(
      mainPrompt:
          '你正在进行沉浸式长篇中文角色扮演。请严格贴合 {{char}} 的人设、性格、'
          '说话习惯与当前场景，细腻描写动作、神态、环境细节与对话；'
          '不要替 {{user}} 做决定、说台词或描写内心；不要跳出角色解释规则。',
      jailbreakPrompt:
          '保持叙事连贯与中文自然语感，直接顺着上下文推进这一轮互动。',
    ),
    promptOrder: _defaultPromptOrder(),
  ),
  StPreset(
    id: 'builtin-st-casual',
    name: '轻量日常对话',
    builtin: true,
    sampling: const LlmSamplingParams(
      temperature: 0.85,
      topP: 0.92,
      geminiSafetyOff: true,
    ),
    postProcessing: PromptPostProcessing.merge,
    contextSize: 32768,
    maxTokens: 0,
    prompts: _defaultPromptBlocks(
      mainPrompt:
          '请以 {{char}} 的身份与 {{user}} 进行自然、口语化的日常对话，'
          '回复简洁生动，符合人物性格与当前情境，不要替 {{user}} 发言。',
      jailbreakPrompt: '回复控制在自然对话篇幅，避免冗长说教。',
    ),
    promptOrder: _defaultPromptOrder(),
  ),
  StPreset(
    id: 'builtin-st-reasoning',
    name: '推理模型专用',
    builtin: true,
    sampling: const LlmSamplingParams(
      temperature: 1.0,
      reasoningEffort: 'medium',
      geminiSafetyOff: true,
    ),
    postProcessing: PromptPostProcessing.semiStrict,
    contextSize: 131072,
    maxTokens: 0,
    prompts: _defaultPromptBlocks(
      mainPrompt:
          '你在扮演 {{char}} 与 {{user}} 演绎故事。先在内部理清人物动机、'
          '记忆链与伏笔一致性，再输出符合 {{char}} 视角的沉浸式中文正文；'
          '严禁替 {{user}} 行动或台词。',
      jailbreakPrompt: '确保事实与设定、世界书与前文细节严格自洽。',
    ),
    promptOrder: _defaultPromptOrder(),
  ),
];

List<StPromptBlock> _defaultPromptBlocks({
  required String mainPrompt,
  required String jailbreakPrompt,
}) => <StPromptBlock>[
  StPromptBlock(
    identifier: 'main',
    name: '主系统提示词 (Main)',
    role: LlmRole.system,
    content: mainPrompt,
    systemPrompt: true,
  ),
  const StPromptBlock(
    identifier: 'worldInfoBefore',
    name: '世界书（角色前）',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'personaDescription',
    name: '用户人设 (Persona)',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'charDescription',
    name: '角色描述 (Description)',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'charPersonality',
    name: '角色性格 (Personality)',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'scenario',
    name: '场景设定 (Scenario)',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'worldInfoAfter',
    name: '世界书（角色后）',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'dialogueExamples',
    name: '示例对话 (Examples)',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'chatHistory',
    name: '聊天记录 (Chat History)',
    marker: true,
  ),
  const StPromptBlock(
    identifier: 'authorsNote',
    name: '作者注释 (Author\'s Note)',
    marker: true,
  ),
  StPromptBlock(
    identifier: 'jailbreak',
    name: '后置指令 (Post-History)',
    role: LlmRole.system,
    content: jailbreakPrompt,
    systemPrompt: true,
  ),
];

List<StPromptOrderItem> _defaultPromptOrder() => const <StPromptOrderItem>[
  StPromptOrderItem(identifier: 'main'),
  StPromptOrderItem(identifier: 'worldInfoBefore'),
  StPromptOrderItem(identifier: 'personaDescription'),
  StPromptOrderItem(identifier: 'charDescription'),
  StPromptOrderItem(identifier: 'charPersonality'),
  StPromptOrderItem(identifier: 'scenario'),
  StPromptOrderItem(identifier: 'worldInfoAfter'),
  StPromptOrderItem(identifier: 'dialogueExamples'),
  StPromptOrderItem(identifier: 'chatHistory'),
  StPromptOrderItem(identifier: 'authorsNote'),
  StPromptOrderItem(identifier: 'jailbreak'),
];

/// SillyTavern Chat Completion Prompt Manager 编排器（纯函数）。
class PromptAssembler {
  static AssembledPrompt assemble(PromptAssembleRequest req) {
    final visibleMessages = [
      for (final m in req.messages)
        if (!m.isHidden) m,
    ];
    final lastMsg = visibleMessages.isEmpty ? null : visibleMessages.last;
    String lastUser = '';
    String lastChar = '';
    for (var i = visibleMessages.length - 1; i >= 0; i--) {
      final m = visibleMessages[i];
      if (lastUser.isEmpty && m.role == LlmRole.user) lastUser = m.activeText;
      if (lastChar.isEmpty && m.role == LlmRole.assistant) {
        lastChar = m.activeText;
      }
      if (lastUser.isNotEmpty && lastChar.isNotEmpty) break;
    }

    final groupNames = [for (final c in req.groupMembers) c.effectiveName];
    final macro = MacroContext(
      charName: req.character.effectiveName,
      userName: req.persona.name.trim().isEmpty ? '你' : req.persona.name.trim(),
      persona: req.persona.description,
      description: req.character.description,
      personality: req.character.personality,
      scenario: req.character.scenario,
      groupMembers: groupNames,
      lastMessage: lastMsg?.activeText ?? '',
      lastUserMessage: lastUser,
      lastCharMessage: lastChar,
      lastMessageAt: lastMsg != null && lastMsg.createdAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(lastMsg.createdAt)
          : null,
      chatVars: req.chat.variables,
      globalVars: req.globalVars,
      now: req.now,
    );

    String expand(String raw) => MacroEngine.expand(raw, macro);

    // 1. 世界书求值（扫描最近消息 + 角色场景 + 作者注释）。
    final wiResult = WorldInfoEngine.evaluate(
      WorldInfoRequest(
        entries: req.loreEntries,
        recentMessages: [for (final m in visibleMessages) m.activeText],
        extraScanTexts: [
          req.character.scenario,
          req.chat.authorsNote.content,
        ],
        globalScanDepth: req.loreScanDepth,
        tokenBudget: req.loreTokenBudget,
        recursiveScanning: req.loreRecursive,
        maxRecursionSteps: req.loreMaxRecursion,
        totalMessageCount: visibleMessages.length,
        timedEffects: req.chat.timedEffects,
        macroContext: macro,
        regexScripts: req.regexScripts,
      ),
    );

    String formatWi(StLorePosition pos) {
      final items = wiResult.ofPosition(pos);
      if (items.isEmpty) return '';
      final joined = items.map((e) => e.renderedContent).join('\n\n');
      final fmt = req.preset.wiFormat.trim();
      if (fmt.isEmpty || fmt == '{0}') return joined;
      return fmt.replaceAll('{0}', joined);
    }

    // 2. 收集所有需要按深度 `@D` 插入到聊天历史中的条目。
    final inChatInjections = <_DepthInjection>[];

    void addDepth(
      String label,
      String content,
      int depth,
      LlmRole role, {
      int order = 100,
    }) {
      final text = content.trim();
      if (text.isEmpty) return;
      inChatInjections.add(
        _DepthInjection(
          label: label,
          role: role,
          content: text,
          depth: depth.clamp(0, 999),
          order: order,
        ),
      );
    }

    // 世界书 @D 注入
    for (final item in wiResult.ofPosition(StLorePosition.atDepth)) {
      addDepth(
        '世界书·${item.entry.name.isEmpty ? '#${item.entry.uid}' : item.entry.name}',
        item.renderedContent,
        item.entry.depth,
        item.entry.role,
        order: item.entry.insertionOrder,
      );
    }

    // 角色卡自带深度提示词
    final charDepth = req.character.depthPrompt;
    if (charDepth != null) {
      addDepth(
        '角色深度提示',
        expand(charDepth.prompt),
        charDepth.depth,
        charDepth.role,
        order: 90,
      );
    }

    // 用户人设深度注入（若选择了 atDepth）
    if (req.persona.description.trim().isNotEmpty &&
        req.persona.injectionPosition == StPersonaPosition.atDepth) {
      addDepth(
        '用户人设·${req.persona.name}',
        expand(req.persona.description),
        req.persona.injectionDepth,
        req.persona.injectionRole,
        order: 95,
      );
    }

    // 作者注释（Author's Note）+ 附着在 AN 前后的世界书与人设
    final anActive =
        req.chat.authorsNote.isActive &&
        (visibleMessages.length % req.chat.authorsNote.interval == 0);
    final anBuffer = <String>[
      if (formatWi(StLorePosition.beforeAn).isNotEmpty)
        formatWi(StLorePosition.beforeAn),
      if (req.persona.description.trim().isNotEmpty &&
          req.persona.injectionPosition == StPersonaPosition.topOfAn)
        expand(req.persona.description),
      if (anActive) expand(req.chat.authorsNote.content),
      if (req.persona.description.trim().isNotEmpty &&
          req.persona.injectionPosition == StPersonaPosition.bottomOfAn)
        expand(req.persona.description),
      if (formatWi(StLorePosition.afterAn).isNotEmpty)
        formatWi(StLorePosition.afterAn),
    ];
    final mergedAn = anBuffer.where((s) => s.trim().isNotEmpty).join('\n\n');
    if (mergedAn.isNotEmpty && req.chat.authorsNote.position == 0) {
      addDepth(
        '作者注释',
        mergedAn,
        req.chat.authorsNote.depth,
        req.chat.authorsNote.role,
        order: 110,
      );
    }

    // 3. 解析 Prompt Manager 顺序与每个块。
    final blockById = <String, StPromptBlock>{
      for (final b in req.preset.prompts) b.identifier: b,
    };
    final orderList = req.preset.promptOrder.isNotEmpty
        ? req.preset.promptOrder
        : [
            for (final b in req.preset.prompts)
              StPromptOrderItem(identifier: b.identifier, enabled: true),
          ];

    final beforeHistory = <_Entry>[];
    final afterHistory = <_Entry>[];
    var seenHistory = false;

    void pushEntry(
      String label,
      LlmRole role,
      String content, {
      bool cacheable = false,
    }) {
      final text = content.trim();
      if (text.isEmpty) return;
      final entry = _Entry(label, role, text, cacheable: cacheable);
      if (seenHistory) {
        afterHistory.add(entry);
      } else {
        beforeHistory.add(entry);
      }
    }

    for (final item in orderList) {
      if (!item.enabled) continue;
      final block = blockById[item.identifier];
      final id = item.identifier;

      if (id == 'chatHistory') {
        seenHistory = true;
        continue;
      }

      if (block != null && !block.marker && block.isInChat) {
        final content = _resolveBlockContent(block, req, macro);
        addDepth(
          block.name,
          content,
          block.injectionDepth,
          block.role,
          order: block.injectionOrder,
        );
        continue;
      }

      switch (id) {
        case 'main':
          final presetMain = block?.content ?? '';
          final expandedPresetMain = expand(presetMain);
          final charSys = req.character.systemPrompt.trim();
          final chatSys = req.chat.systemPromptOverride.trim();

          MacroContext withOriginal(String orig) => MacroContext(
            charName: macro.charName,
            userName: macro.userName,
            persona: macro.persona,
            description: macro.description,
            personality: macro.personality,
            scenario: macro.scenario,
            groupMembers: macro.groupMembers,
            original: orig,
            lastMessage: macro.lastMessage,
            lastUserMessage: macro.lastUserMessage,
            lastCharMessage: macro.lastCharMessage,
            lastMessageAt: macro.lastMessageAt,
            chatVars: macro.chatVars,
            globalVars: macro.globalVars,
            now: macro.now,
          );

          var resolved = expandedPresetMain;
          var label = block?.name ?? '主系统提示词';
          if (charSys.isNotEmpty && !(block?.forbidOverrides ?? false)) {
            resolved = MacroEngine.expand(charSys, withOriginal(resolved));
            label = '角色卡系统提示词';
          }
          if (chatSys.isNotEmpty) {
            resolved = MacroEngine.expand(chatSys, withOriginal(resolved));
            label = '本对话专属系统提示词';
          }
          pushEntry(
            label,
            block?.role ?? LlmRole.system,
            resolved,
            cacheable: req.enablePromptCache,
          );

        case 'worldInfoBefore':
          pushEntry(
            '世界书（角色前）',
            LlmRole.system,
            formatWi(StLorePosition.beforeChar),
          );

        case 'personaDescription':
          if (req.persona.injectionPosition == StPersonaPosition.inPrompt &&
              req.persona.description.trim().isNotEmpty) {
            pushEntry(
              '用户人设·${req.persona.name}',
              LlmRole.system,
              expand(req.persona.description),
              cacheable: req.enablePromptCache,
            );
          }

        case 'charDescription':
          final desc = expand(req.character.description);
          pushEntry(
            '角色描述·${req.character.effectiveName}',
            LlmRole.system,
            desc,
            cacheable: req.enablePromptCache,
          );
          // 群聊时附带其余活跃成员的简要人设，避免彼此失忆。
          if (req.group != null && req.groupMembers.length > 1) {
            final others = [
              for (final other in req.groupMembers)
                if (other.id != req.character.id)
                  '【${other.effectiveName}】${expand(other.personality.isNotEmpty ? other.personality : other.description)}',
            ].where((s) => s.trim().isNotEmpty).join('\n');
            if (others.isNotEmpty) {
              pushEntry('同场角色设定', LlmRole.system, others);
            }
          }

        case 'charPersonality':
          if (req.character.personality.trim().isNotEmpty) {
            final formatted = expand(req.preset.personalityFormat);
            pushEntry(
              '角色性格',
              LlmRole.system,
              formatted,
              cacheable: req.enablePromptCache,
            );
          }

        case 'scenario':
          if (mergedAn.isNotEmpty && req.chat.authorsNote.position == 1) {
            pushEntry('作者注释', req.chat.authorsNote.role, mergedAn);
          }
          if (req.character.scenario.trim().isNotEmpty) {
            final formatted = expand(req.preset.scenarioFormat);
            pushEntry(
              '场景设定',
              LlmRole.system,
              formatted,
              cacheable: req.enablePromptCache,
            );
          }
          if (mergedAn.isNotEmpty && req.chat.authorsNote.position == 2) {
            pushEntry('作者注释', req.chat.authorsNote.role, mergedAn);
          }

        case 'worldInfoAfter':
          pushEntry(
            '世界书（角色后）',
            LlmRole.system,
            formatWi(StLorePosition.afterChar),
          );

        case 'dialogueExamples':
          final beforeEm = formatWi(StLorePosition.beforeEm);
          if (beforeEm.isNotEmpty) {
            pushEntry('世界书（示例前）', LlmRole.system, beforeEm);
          }
          final examples = _parseExamples(
            expand(req.character.mesExample),
            userName: macro.userName,
            charName: macro.charName,
          );
          for (final ex in examples) {
            pushEntry('示例对话', ex.role, ex.content);
          }
          final afterEm = formatWi(StLorePosition.afterEm);
          if (afterEm.isNotEmpty) {
            pushEntry('世界书（示例后）', LlmRole.system, afterEm);
          }

        case 'authorsNote':
          // 若作者注释为 inChat(0)，已走深度注入；非 0 且未被 scenario 消费时兜底放这里。
          if (mergedAn.isNotEmpty &&
              req.chat.authorsNote.position != 0 &&
              req.character.scenario.trim().isEmpty) {
            pushEntry('作者注释', req.chat.authorsNote.role, mergedAn);
          }

        case 'jailbreak':
        case 'postHistoryInstructions':
          final charPhi = req.character.postHistoryInstructions.trim();
          final presetJb = block?.content ?? '';
          String resolved;
          if (charPhi.isNotEmpty && !(block?.forbidOverrides ?? false)) {
            final subMacro = MacroContext(
              charName: macro.charName,
              userName: macro.userName,
              persona: macro.persona,
              description: macro.description,
              personality: macro.personality,
              scenario: macro.scenario,
              groupMembers: macro.groupMembers,
              original: expand(presetJb),
              lastMessage: macro.lastMessage,
              lastUserMessage: macro.lastUserMessage,
              lastCharMessage: macro.lastCharMessage,
              lastMessageAt: macro.lastMessageAt,
              chatVars: macro.chatVars,
              globalVars: macro.globalVars,
              now: macro.now,
            );
            resolved = MacroEngine.expand(charPhi, subMacro);
          } else {
            resolved = expand(presetJb);
          }
          pushEntry(
            block?.name ?? '后置指令',
            block?.role ?? LlmRole.system,
            resolved,
          );

        default:
          if (block != null && !block.marker) {
            pushEntry(
              block.name,
              block.role,
              _resolveBlockContent(block, req, macro),
            );
          }
      }
    }

    // 滚动剧情摘要（长对话记忆链）
    if (req.chat.summary.trim().isNotEmpty) {
      beforeHistory.add(
        _Entry(
          '前情摘要',
          LlmRole.system,
          '[前情记忆摘要]\n${req.chat.summary.trim()}',
        ),
      );
    }

    // 特殊模式尾注（群聊点名 / 续写 / 代写 / Prefill）
    if (req.group != null &&
        req.mode == TavernGenMode.normal &&
        req.preset.groupNudgePrompt.trim().isNotEmpty) {
      afterHistory.add(
        _Entry('群聊引导', LlmRole.system, expand(req.preset.groupNudgePrompt)),
      );
    }
    if (req.mode == TavernGenMode.impersonate &&
        req.preset.impersonationPrompt.trim().isNotEmpty) {
      afterHistory.add(
        _Entry('代写指令', LlmRole.system, expand(req.preset.impersonationPrompt)),
      );
    } else if (req.mode == TavernGenMode.continueLast &&
        req.preset.continueNudgePrompt.trim().isNotEmpty) {
      afterHistory.add(
        _Entry('续写引导', LlmRole.system, expand(req.preset.continueNudgePrompt)),
      );
    }

    // 4. 格式化聊天历史 + 应用 promptOnly 正则 + 按 Token 预算从最旧消息裁剪。
    final reserve = req.preset.maxTokens > 0 ? req.preset.maxTokens : 4096;
    final budget = (req.preset.contextSize - reserve).clamp(
      1024,
      1000000,
    );
    var fixedTokens = 0;
    for (final e in beforeHistory) {
      fixedTokens += estimateTokens(e.content);
    }
    for (final e in afterHistory) {
      fixedTokens += estimateTokens(e.content);
    }
    for (final inj in inChatInjections) {
      fixedTokens += estimateTokens(inj.content);
    }
    final prefillText = req.mode == TavernGenMode.normal
        ? expand(req.preset.prefill).trim()
        : '';
    if (prefillText.isNotEmpty) {
      fixedTokens += estimateTokens(prefillText);
    }

    final historyEntries = <_Entry>[];
    var historyTokens = 0;
    var truncatedCount = 0;
    final total = visibleMessages.length;

    for (var i = total - 1; i >= 0; i--) {
      final msg = visibleMessages[i];
      final depth = total - 1 - i;
      final placement = msg.role == LlmRole.user
          ? StRegexScript.placementUserInput
          : StRegexScript.placementAiOutput;
      var text = expand(msg.activeText);
      text = RegexPipeline.apply(
        text,
        req.regexScripts,
        placement: placement,
        mode: RegexRunMode.prompt,
        macroContext: macro,
        depth: depth,
      ).trim();
      if (text.isEmpty) continue;
      if (req.group != null && msg.speakerName.isNotEmpty) {
        text = '${msg.speakerName}: $text';
      }
      final tok = estimateTokens(text);
      if (historyEntries.isNotEmpty &&
          fixedTokens + historyTokens + tok > budget) {
        truncatedCount = i + 1;
        break;
      }
      historyTokens += tok;
      historyEntries.add(
        _Entry(
          msg.speakerName.isNotEmpty
              ? '#${msg.seq + 1} ${msg.speakerName}'
              : '#${msg.seq + 1} ${msg.role.name}',
          msg.role,
          text,
          name: msg.speakerName,
        ),
      );
    }
    final orderedHistory = historyEntries.reversed.toList();

    // 若没有任何聊天记录且 preset 有 newChatPrompt，补一条开局引导。
    if (orderedHistory.isEmpty && req.preset.newChatPrompt.trim().isNotEmpty) {
      orderedHistory.add(
        _Entry('新对话标记', LlmRole.system, expand(req.preset.newChatPrompt)),
      );
    }

    // 5. 将 `@D` 深度注入条目精确插入到 `orderedHistory`（倒数第 depth 位）。
    inChatInjections.sort((a, b) => a.order.compareTo(b.order));
    final historyWithInjections = List<_Entry>.of(orderedHistory);
    for (final inj in inChatInjections) {
      final insertAt = (historyWithInjections.length - inj.depth).clamp(
        0,
        historyWithInjections.length,
      );
      historyWithInjections.insert(
        insertAt,
        _Entry('${inj.label} (@D${inj.depth})', inj.role, inj.content),
      );
    }

    // 对话较长时，在历史中段前部挂一个 Anthropic 缓存断点以复用历史前缀。
    if (req.enablePromptCache && historyWithInjections.length >= 6) {
      final cacheIdx = historyWithInjections.length - 3;
      final target = historyWithInjections[cacheIdx];
      historyWithInjections[cacheIdx] = _Entry(
        target.label,
        target.role,
        target.content,
        cacheable: true,
        name: target.name,
      );
    }

    final finalEntries = <_Entry>[
      ...beforeHistory,
      ...historyWithInjections,
      ...afterHistory,
      if (prefillText.isNotEmpty)
        _Entry('Assistant Prefill', LlmRole.assistant, prefillText),
    ];

    final llmMessages = <LlmMessage>[
      for (final e in finalEntries)
        LlmMessage(e.role, e.content, cacheable: e.cacheable, name: e.name),
    ];
    final inspect = <PromptInspectBlock>[
      for (final e in finalEntries)
        PromptInspectBlock(
          label: e.label,
          role: e.role,
          content: e.content,
          tokens: estimateTokens(e.content),
          cacheable: e.cacheable,
        ),
    ];
    final totalTokens = inspect.fold(0, (s, b) => s + b.tokens);

    return AssembledPrompt(
      messages: llmMessages,
      inspectBlocks: inspect,
      worldInfo: wiResult,
      estimatedTokens: totalTokens,
      budgetTokens: budget,
      truncatedMessages: truncatedCount,
      updatedChatVars: macro.chatVars,
      updatedGlobalVars: macro.globalVars,
    );
  }

  static String _resolveBlockContent(
    StPromptBlock block,
    PromptAssembleRequest req,
    MacroContext macro,
  ) => MacroEngine.expand(block.content, macro);

  /// 将 `<START>` 分隔的 `mes_example` 解析成若干 user / assistant 示例消息。
  static List<({LlmRole role, String content})> _parseExamples(
    String raw, {
    required String userName,
    required String charName,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final blocks = trimmed.split(RegExp(r'<START>', caseSensitive: false));
    final out = <({LlmRole role, String content})>[];
    for (final block in blocks) {
      final clean = block.trim();
      if (clean.isEmpty) continue;
      final lines = clean.split('\n');
      LlmRole? curRole;
      final buf = StringBuffer();

      void flush() {
        final t = buf.toString().trim();
        if (t.isNotEmpty) {
          out.add((role: curRole ?? LlmRole.system, content: t));
        }
        buf.clear();
      }

      for (final line in lines) {
        final l = line.trimLeft();
        if (userName.isNotEmpty &&
            (l.startsWith('$userName:') || l.startsWith('$userName：'))) {
          flush();
          curRole = LlmRole.user;
          buf.writeln(l.substring(userName.length + 1).trimLeft());
        } else if (charName.isNotEmpty &&
            (l.startsWith('$charName:') || l.startsWith('$charName：'))) {
          flush();
          curRole = LlmRole.assistant;
          buf.writeln(l.substring(charName.length + 1).trimLeft());
        } else {
          buf.writeln(line);
        }
      }
      flush();
    }
    return out;
  }
}

class _Entry {
  const _Entry(
    this.label,
    this.role,
    this.content, {
    this.cacheable = false,
    this.name = '',
  });

  final String label;
  final LlmRole role;
  final String content;
  final bool cacheable;
  final String name;
}

class _DepthInjection {
  const _DepthInjection({
    required this.label,
    required this.role,
    required this.content,
    required this.depth,
    required this.order,
  });

  final String label;
  final LlmRole role;
  final String content;
  final int depth;
  final int order;
}
