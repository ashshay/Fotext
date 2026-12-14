import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../data/models.dart';
import '../../data/st_models.dart';
import '../llm/provider_models.dart';
import 'png_chunk_codec.dart';

/// 导入角色卡后解出来的完整数据包（角色 + 可选内嵌世界书 + 正则 + 头像/立绘字节）。
class ImportedCharacterBundle {
  const ImportedCharacterBundle({
    required this.character,
    this.lorebook,
    this.loreEntries = const [],
    this.regexScripts = const [],
    this.avatarBytes,
    this.avatarExt = 'png',
    this.expressionAssets = const {},
  });

  final StCharacter character;
  final StLorebook? lorebook;
  final List<StLoreEntry> loreEntries;
  final List<StRegexScript> regexScripts;
  final Uint8List? avatarBytes;
  final String avatarExt;

  /// 表情名 → 图片字节（来自 `.charx` 资源包）。
  final Map<String, ({Uint8List bytes, String ext})> expressionAssets;
}

/// SillyTavern 全格式编解码器：
/// * 角色卡：PNG（V2 `chara` / V3 `ccv3`）、JSON（V1 / V2 / V3）、`.charx`（V3 ZIP）
/// * 世界书：World Info JSON（Map 与 List 双格式）
/// * 预设：Chat Completion Preset JSON
/// * 正则：Regex Script JSON（单条 / 数组）
/// * 聊天记录：`.jsonl`
abstract final class StCodecs {
  // ---------------------------------------------------------------- 角色卡导入

  /// 按文件字节与文件名自动识别 PNG / CHARX / JSON 角色卡。
  static ImportedCharacterBundle decodeCharacterBytes(
    Uint8List bytes, {
    String fileName = '',
  }) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.charx') || _isZip(bytes)) {
      return decodeCharx(bytes);
    }
    if (PngChunkCodec.isPng(bytes)) {
      return decodeCharacterPng(bytes);
    }
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const FormatException('不是合法的角色卡 JSON');
    }
    return decodeCharacterMap(decoded.cast<String, Object?>());
  }

  static ImportedCharacterBundle decodeCharacterPng(Uint8List pngBytes) {
    final chunks = PngChunkCodec.readTextChunks(pngBytes);
    final rawPayload = _findChunkIgnoreCase(chunks, 'ccv3') ??
        _findChunkIgnoreCase(chunks, 'chara');
    if (rawPayload == null || rawPayload.trim().isEmpty) {
      throw const FormatException('这张 PNG 里没有 SillyTavern 角色卡数据（缺少 ccv3 / chara 块）');
    }
    final jsonText = _decodeMaybeBase64(rawPayload.trim());
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) {
      throw const FormatException('角色卡元数据不是 JSON 对象');
    }
    final bundle = decodeCharacterMap(decoded.cast<String, Object?>());
    return ImportedCharacterBundle(
      character: bundle.character,
      lorebook: bundle.lorebook,
      loreEntries: bundle.loreEntries,
      regexScripts: bundle.regexScripts,
      avatarBytes: pngBytes,
      avatarExt: 'png',
      expressionAssets: bundle.expressionAssets,
    );
  }

  static ImportedCharacterBundle decodeCharx(Uint8List zipBytes) {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    ArchiveFile? cardFile;
    final assetByPath = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceAll('\\', '/');
      if (normalized == 'card.json' || normalized.endsWith('/card.json')) {
        cardFile = file;
      } else {
        assetByPath[normalized.toLowerCase()] = file;
      }
    }
    if (cardFile == null) {
      throw const FormatException('CHARX 压缩包缺少 card.json');
    }
    final raw = utf8.decode(
      Uint8List.fromList(cardFile.content as List<int>),
      allowMalformed: true,
    );
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('card.json 不是合法的 JSON 对象');
    }
    final map = decoded.cast<String, Object?>();
    final bundle = decodeCharacterMap(map);

    Uint8List? avatarBytes;
    var avatarExt = 'png';
    final expressions = <String, ({Uint8List bytes, String ext})>{};
    final data = (map['data'] is Map)
        ? (map['data'] as Map).cast<String, Object?>()
        : map;
    final assets = data['assets'];
    if (assets is List) {
      for (final item in assets) {
        if (item is! Map) continue;
        final type = '${item['type'] ?? ''}'.toLowerCase();
        final name = '${item['name'] ?? ''}'.trim();
        final uri = '${item['uri'] ?? ''}'.trim();
        final ext = '${item['ext'] ?? 'png'}'.toLowerCase();
        if (!uri.startsWith('embeded://') && !uri.startsWith('embedded://')) {
          continue;
        }
        final rel = uri
            .replaceFirst(RegExp(r'^embedd?ed://'), '')
            .replaceAll('\\', '/')
            .toLowerCase();
        final file = assetByPath[rel];
        if (file == null) continue;
        final content = Uint8List.fromList(file.content as List<int>);
        if (type == 'icon' && (name == 'main' || avatarBytes == null)) {
          avatarBytes = content;
          avatarExt = ext.isEmpty ? 'png' : ext;
        } else if (type == 'emotion' && name.isNotEmpty) {
          expressions[name] = (bytes: content, ext: ext.isEmpty ? 'png' : ext);
        }
      }
    }

    return ImportedCharacterBundle(
      character: bundle.character,
      lorebook: bundle.lorebook,
      loreEntries: bundle.loreEntries,
      regexScripts: bundle.regexScripts,
      avatarBytes: avatarBytes,
      avatarExt: avatarExt,
      expressionAssets: expressions,
    );
  }

  static ImportedCharacterBundle decodeCharacterMap(Map<String, Object?> root) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final hasData = root['data'] is Map;
    final data = hasData
        ? (root['data'] as Map).cast<String, Object?>()
        : root;

    final charId = newId('char');
    final name = _str(data['name']).isNotEmpty
        ? _str(data['name'])
        : (_str(root['name']).isNotEmpty ? _str(root['name']) : '未命名角色');
    final extensions = _map(data['extensions']);

    // 内嵌世界书（character_book）
    StLorebook? lorebook;
    var loreEntries = const <StLoreEntry>[];
    var linkedLorebookId = '';
    final rawBook = data['character_book'];
    if (rawBook is Map && rawBook.isNotEmpty) {
      final parsedBook = decodeLorebookMap(
        rawBook.cast<String, Object?>(),
        fallbackName: '$name 的世界书',
        scope: StLorebookScope.character,
      );
      if (parsedBook.entries.isNotEmpty) {
        lorebook = parsedBook.lorebook;
        loreEntries = parsedBook.entries;
        linkedLorebookId = lorebook.id;
      }
    }

    // 角色绑定的正则脚本（extensions.regex_scripts）
    final regexScripts = <StRegexScript>[];
    final rawRegex = extensions['regex_scripts'];
    if (rawRegex is List) {
      var idx = 0;
      for (final item in rawRegex) {
        if (item is! Map) continue;
        regexScripts.add(
          _decodeRegexEntry(
            item.cast<String, Object?>(),
            scope: StRegexScope.character,
            characterId: charId,
            sortIndex: idx++,
          ),
        );
      }
    }

    final talkRaw = extensions['talkativeness'] ?? root['talkativeness'];
    final talkativeness = switch (talkRaw) {
      num n => n.toDouble().clamp(0.0, 1.0),
      String s => (double.tryParse(s) ?? 0.5).clamp(0.0, 1.0),
      _ => 0.5,
    };

    final character = StCharacter(
      id: charId,
      name: name,
      nickname: _str(data['nickname']),
      description: _str(data['description']),
      personality: _str(data['personality']),
      scenario: _str(data['scenario']),
      firstMes: _str(data['first_mes']),
      mesExample: _str(data['mes_example']),
      systemPrompt: _str(data['system_prompt']),
      postHistoryInstructions: _str(data['post_history_instructions']),
      alternateGreetings: _strList(data['alternate_greetings']),
      groupOnlyGreetings: _strList(data['group_only_greetings']),
      tags: _strList(data['tags']),
      creator: _str(data['creator']),
      creatorNotes: _str(data['creator_notes']),
      characterVersion: _str(data['character_version']),
      linkedLorebookId: linkedLorebookId,
      extensions: extensions,
      favorite: extensions['fav'] == true || root['fav'] == true,
      talkativeness: talkativeness,
      createdAt: now,
      updatedAt: now,
    );

    return ImportedCharacterBundle(
      character: character,
      lorebook: lorebook,
      loreEntries: loreEntries,
      regexScripts: regexScripts,
    );
  }

  // ---------------------------------------------------------------- 角色卡导出

  /// 导出为 SillyTavern Spec V2 / V3 兼容 JSON（含嵌入式世界书与正则脚本）。
  static Map<String, Object?> encodeCharacterCardJson(
    StCharacter character, {
    StLorebook? lorebook,
    List<StLoreEntry> loreEntries = const [],
    List<StRegexScript> regexScripts = const [],
    bool v3 = true,
  }) {
    final extensions = Map<String, Object?>.of(character.extensions);
    extensions['talkativeness'] = character.talkativeness;
    extensions['fav'] = character.favorite;
    if (regexScripts.isNotEmpty) {
      extensions['regex_scripts'] = [
        for (final r in regexScripts) encodeRegexJson(r),
      ];
    }

    final data = <String, Object?>{
      'name': character.name,
      if (v3 && character.nickname.isNotEmpty) 'nickname': character.nickname,
      'description': character.description,
      'personality': character.personality,
      'scenario': character.scenario,
      'first_mes': character.firstMes,
      'mes_example': character.mesExample,
      'creator_notes': character.creatorNotes,
      'system_prompt': character.systemPrompt,
      'post_history_instructions': character.postHistoryInstructions,
      'alternate_greetings': character.alternateGreetings,
      if (v3) 'group_only_greetings': character.groupOnlyGreetings,
      'tags': character.tags,
      'creator': character.creator,
      'character_version': character.characterVersion,
      'extensions': extensions,
      if (lorebook != null && loreEntries.isNotEmpty)
        'character_book': encodeCharacterBook(lorebook, loreEntries),
    };

    return <String, Object?>{
      'spec': v3 ? 'chara_card_v3' : 'chara_card_v2',
      'spec_version': v3 ? '3.0' : '2.0',
      'name': character.name,
      'description': character.description,
      'personality': character.personality,
      'scenario': character.scenario,
      'first_mes': character.firstMes,
      'mes_example': character.mesExample,
      'data': data,
    };
  }

  /// 导出为 PNG 角色卡：同时写入 `ccv3` 与 `chara` 两个 chunk，兼容新旧酒馆。
  static Uint8List encodeCharacterPng(
    StCharacter character, {
    Uint8List? avatarPngBytes,
    StLorebook? lorebook,
    List<StLoreEntry> loreEntries = const [],
    List<StRegexScript> regexScripts = const [],
  }) {
    final v2Json = jsonEncode(
      encodeCharacterCardJson(
        character,
        lorebook: lorebook,
        loreEntries: loreEntries,
        regexScripts: regexScripts,
        v3: false,
      ),
    );
    final v3Json = jsonEncode(
      encodeCharacterCardJson(
        character,
        lorebook: lorebook,
        loreEntries: loreEntries,
        regexScripts: regexScripts,
        v3: true,
      ),
    );
    return PngChunkCodec.writeTextChunks(
      avatarPngBytes ?? PngChunkCodec.fallbackPng,
      <String, String>{
        'chara': base64Encode(utf8.encode(v2Json)),
        'ccv3': base64Encode(utf8.encode(v3Json)),
      },
    );
  }

  // ------------------------------------------------------------------ 世界书

  static ({StLorebook lorebook, List<StLoreEntry> entries}) decodeLorebookJson(
    String jsonText, {
    String fallbackName = '导入的世界书',
    StLorebookScope scope = StLorebookScope.global,
  }) {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) {
      throw const FormatException('世界书 JSON 格式不正确');
    }
    return decodeLorebookMap(
      decoded.cast<String, Object?>(),
      fallbackName: fallbackName,
      scope: scope,
    );
  }

  static ({StLorebook lorebook, List<StLoreEntry> entries}) decodeLorebookMap(
    Map<String, Object?> map, {
    String fallbackName = '导入的世界书',
    StLorebookScope scope = StLorebookScope.global,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final lorebookId = newId('wi');
    final lorebook = StLorebook(
      id: lorebookId,
      name: _str(map['name']).isNotEmpty ? _str(map['name']) : fallbackName,
      description: _str(map['description']),
      scope: scope,
      scanDepth: _int(map['scan_depth'] ?? map['scanDepth'], 4),
      tokenBudget: _int(map['token_budget'] ?? map['tokenBudget'], 2048),
      recursiveScanning:
          map['recursive_scanning'] != false &&
          map['recursiveScanning'] != false,
      maxRecursionSteps: _int(map['max_recursion_steps'], 3),
      globalEnabled: scope == StLorebookScope.global,
      updatedAt: now,
    );

    final rawEntries = map['entries'];
    final entryMaps = <Map<String, Object?>>[];
    if (rawEntries is List) {
      for (final item in rawEntries) {
        if (item is Map) entryMaps.add(item.cast<String, Object?>());
      }
    } else if (rawEntries is Map) {
      for (final item in rawEntries.values) {
        if (item is Map) entryMaps.add(item.cast<String, Object?>());
      }
    }

    final entries = <StLoreEntry>[];
    var autoUid = 0;
    for (final raw in entryMaps) {
      final ext = _map(raw['extensions']);
      final keys = _strList(raw['keys'] ?? raw['key']);
      final secondary = _strList(
        raw['secondary_keys'] ?? raw['keysecondary'],
      );
      final enabled = raw.containsKey('disable')
          ? raw['disable'] != true
          : raw['enabled'] != false;
      final positionRaw = ext['position'] ?? raw['position'];
      final position = switch (positionRaw) {
        num n => StLorePosition.byCode(n.toInt()),
        'before_char' => StLorePosition.beforeChar,
        'after_char' => StLorePosition.afterChar,
        _ => StLorePosition.beforeChar,
      };
      final roleRaw = ext['role'] ?? raw['role'];
      final role = switch (roleRaw) {
        1 || 'user' => LlmRole.user,
        2 || 'assistant' => LlmRole.assistant,
        _ => LlmRole.system,
      };
      final logicRaw = ext['selectiveLogic'] ?? raw['selectiveLogic'];
      final logic = logicRaw is num
          ? StSelectiveLogic.byCode(logicRaw.toInt())
          : StSelectiveLogic.andAny;

      entries.add(
        StLoreEntry(
          id: newId('wie'),
          lorebookId: lorebookId,
          uid: _int(raw['uid'] ?? raw['id'], autoUid++),
          name: _str(raw['comment']).isNotEmpty
              ? _str(raw['comment'])
              : _str(raw['name']),
          keys: keys,
          secondaryKeys: secondary,
          selective: raw['selective'] != false,
          selectiveLogic: logic,
          content: _str(raw['content']),
          constant: raw['constant'] == true,
          enabled: enabled,
          caseSensitive:
              raw['case_sensitive'] == true ||
              raw['caseSensitive'] == true ||
              ext['case_sensitive'] == true,
          matchWholeWords:
              raw['matchWholeWords'] == true ||
              ext['match_whole_words'] == true,
          useRegex: raw['use_regex'] == true || raw['useRegex'] == true,
          probability: _int(
            ext['probability'] ?? raw['probability'],
            100,
          ).clamp(0, 100),
          useProbability:
              raw['useProbability'] != false &&
              ext['useProbability'] != false,
          position: position,
          depth: _int(ext['depth'] ?? raw['depth'], 4),
          role: role,
          insertionOrder: _int(
            raw['insertion_order'] ?? raw['order'] ?? raw['insertionOrder'],
            100,
          ),
          scanDepthOverride: _nullableInt(
            ext['scan_depth'] ?? raw['scanDepth'],
          ),
          sticky: _int(ext['sticky'] ?? raw['sticky'], 0),
          cooldown: _int(ext['cooldown'] ?? raw['cooldown'], 0),
          delay: _int(ext['delay'] ?? raw['delay'], 0),
          excludeRecursion:
              raw['excludeRecursion'] == true ||
              ext['exclude_recursion'] == true,
          preventRecursion:
              raw['preventRecursion'] == true ||
              ext['prevent_recursion'] == true,
          ignoreBudget: raw['ignoreBudget'] == true,
          extra: ext,
        ),
      );
    }

    return (lorebook: lorebook, entries: entries);
  }

  /// 导出为标准 SillyTavern World Info JSON（Map entries 格式）。
  static Map<String, Object?> encodeLorebookJson(
    StLorebook lorebook,
    List<StLoreEntry> entries,
  ) {
    final map = <String, Object?>{};
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final roleCode = switch (e.role) {
        LlmRole.system => 0,
        LlmRole.user => 1,
        LlmRole.assistant => 2,
      };
      map['$i'] = <String, Object?>{
        'uid': i,
        'key': e.keys,
        'keysecondary': e.secondaryKeys,
        'comment': e.name,
        'content': e.content,
        'constant': e.constant,
        'selective': e.selective,
        'selectiveLogic': e.selectiveLogic.stCode,
        'order': e.insertionOrder,
        'position': e.position.stCode,
        'disable': !e.enabled,
        'excludeRecursion': e.excludeRecursion,
        'preventRecursion': e.preventRecursion,
        'probability': e.probability,
        'useProbability': e.useProbability,
        'depth': e.depth,
        'role': roleCode,
        'caseSensitive': e.caseSensitive,
        'matchWholeWords': e.matchWholeWords,
        'useRegex': e.useRegex,
        'sticky': e.sticky,
        'cooldown': e.cooldown,
        'delay': e.delay,
        'ignoreBudget': e.ignoreBudget,
        if (e.scanDepthOverride != null) 'scanDepth': e.scanDepthOverride,
      };
    }
    return <String, Object?>{
      'name': lorebook.name,
      'description': lorebook.description,
      'scanDepth': lorebook.scanDepth,
      'tokenBudget': lorebook.tokenBudget,
      'recursiveScanning': lorebook.recursiveScanning,
      'entries': map,
    };
  }

  /// 导出为角色卡内嵌的 `character_book`（List entries 格式，符合 V2/V3 规范）。
  static Map<String, Object?> encodeCharacterBook(
    StLorebook lorebook,
    List<StLoreEntry> entries,
  ) => <String, Object?>{
    'name': lorebook.name,
    'description': lorebook.description,
    'scan_depth': lorebook.scanDepth,
    'token_budget': lorebook.tokenBudget,
    'recursive_scanning': lorebook.recursiveScanning,
    'entries': [
      for (var i = 0; i < entries.length; i++)
        <String, Object?>{
          'id': i,
          'keys': entries[i].keys,
          'secondary_keys': entries[i].secondaryKeys,
          'comment': entries[i].name,
          'content': entries[i].content,
          'constant': entries[i].constant,
          'selective': entries[i].selective,
          'insertion_order': entries[i].insertionOrder,
          'enabled': entries[i].enabled,
          'position': entries[i].position == StLorePosition.afterChar
              ? 'after_char'
              : 'before_char',
          'use_regex': entries[i].useRegex,
          'case_sensitive': entries[i].caseSensitive,
          'extensions': <String, Object?>{
            ...entries[i].extra,
            'position': entries[i].position.stCode,
            'depth': entries[i].depth,
            'role': switch (entries[i].role) {
              LlmRole.system => 0,
              LlmRole.user => 1,
              LlmRole.assistant => 2,
            },
            'selectiveLogic': entries[i].selectiveLogic.stCode,
            'probability': entries[i].probability,
            'useProbability': entries[i].useProbability,
            'sticky': entries[i].sticky,
            'cooldown': entries[i].cooldown,
            'delay': entries[i].delay,
            'exclude_recursion': entries[i].excludeRecursion,
            'prevent_recursion': entries[i].preventRecursion,
            'match_whole_words': entries[i].matchWholeWords,
          },
        },
    ],
  };

  // ------------------------------------------------------- Chat Completion 预设

  static StPreset decodePresetJson(
    String jsonText, {
    String fallbackName = '导入的预设',
  }) {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) {
      throw const FormatException('预设 JSON 格式不正确');
    }
    final map = decoded.cast<String, Object?>();
    final now = DateTime.now().millisecondsSinceEpoch;

    final prompts = <StPromptBlock>[];
    if (map['prompts'] is List) {
      for (final item in map['prompts'] as List) {
        if (item is Map) {
          prompts.add(StPromptBlock.fromJson(item.cast<String, Object?>()));
        }
      }
    }

    // 解析 prompt_order：优先 character_id == 100001（激活配置），再回退 100000 或最后一项。
    final order = <StPromptOrderItem>[];
    final rawOrder = map['prompt_order'];
    if (rawOrder is List && rawOrder.isNotEmpty) {
      Map<String, Object?>? chosen;
      for (final entry in rawOrder) {
        if (entry is! Map) continue;
        final cast = entry.cast<String, Object?>();
        final cid = (cast['character_id'] as num?)?.toInt();
        if (cid == 100001) {
          chosen = cast;
          break;
        }
        chosen ??= cast;
        if (cid == 100000) chosen = cast;
      }
      final list = chosen?['order'];
      if (list is List) {
        for (final item in list) {
          if (item is Map) {
            order.add(
              StPromptOrderItem.fromJson(item.cast<String, Object?>()),
            );
          } else if (item is String && item.isNotEmpty) {
            order.add(StPromptOrderItem(identifier: item, enabled: true));
          }
        }
      }
    }
    if (order.isEmpty && prompts.isNotEmpty) {
      for (final p in prompts) {
        order.add(StPromptOrderItem(identifier: p.identifier, enabled: true));
      }
    }

    final sampling = LlmSamplingParams(
      temperature: _nullableDouble(map['temperature']),
      topP: _nullableDouble(map['top_p']),
      topK: _nullableInt(map['top_k']),
      minP: _nullableDouble(map['min_p']),
      frequencyPenalty: _nullableDouble(map['frequency_penalty']),
      presencePenalty: _nullableDouble(map['presence_penalty']),
      repetitionPenalty: _nullableDouble(map['repetition_penalty']),
      seed: _nullableInt(map['seed']),
      reasoningEffort: _str(map['reasoning_effort']),
      stopSequences: _strList(map['stop']),
    );

    final postProcRaw = _str(map['prompt_post_processing']).toLowerCase();
    final postProc = switch (postProcRaw) {
      'merge' || 'merge-tools' => PromptPostProcessing.merge,
      'semi' || 'semi-tools' => PromptPostProcessing.semiStrict,
      'strict' || 'strict-tools' => PromptPostProcessing.strict,
      'single' => PromptPostProcessing.singleUser,
      _ => PromptPostProcessing.merge,
    };

    return StPreset(
      id: newId('preset'),
      name: _str(map['name']).isNotEmpty ? _str(map['name']) : fallbackName,
      builtin: false,
      sampling: sampling,
      prompts: prompts,
      promptOrder: order,
      postProcessing: postProc,
      contextSize: _int(map['openai_max_context'] ?? map['max_context'], 16384),
      maxTokens: _int(map['openai_max_tokens'] ?? map['max_tokens'], 2048),
      prefill: _str(map['assistant_prefill']),
      wiFormat: _str(map['wi_format']).isNotEmpty
          ? _str(map['wi_format'])
          : '{0}',
      scenarioFormat: _str(map['scenario_format']).isNotEmpty
          ? _str(map['scenario_format'])
          : '[Scenario: {{scenario}}]',
      personalityFormat: _str(map['personality_format']).isNotEmpty
          ? _str(map['personality_format'])
          : '[{{char}}\'s personality: {{personality}}]',
      impersonationPrompt: _str(map['impersonation_prompt']).isNotEmpty
          ? _str(map['impersonation_prompt'])
          : const StPreset(id: '', name: '').impersonationPrompt,
      continueNudgePrompt: _str(map['continue_nudge_prompt']).isNotEmpty
          ? _str(map['continue_nudge_prompt'])
          : const StPreset(id: '', name: '').continueNudgePrompt,
      groupNudgePrompt: _str(map['group_nudge_prompt']).isNotEmpty
          ? _str(map['group_nudge_prompt'])
          : const StPreset(id: '', name: '').groupNudgePrompt,
      newChatPrompt: _str(map['new_chat_prompt']).isNotEmpty
          ? _str(map['new_chat_prompt'])
          : '[开始一段新的故事]',
      updatedAt: now,
    );
  }

  /// 导出为 SillyTavern Chat Completion Preset JSON。
  static Map<String, Object?> encodePresetJson(StPreset preset) {
    final s = preset.sampling;
    return <String, Object?>{
      'name': preset.name,
      'chat_completion_source': 'openai',
      'openai_max_context': preset.contextSize,
      'openai_max_tokens': preset.maxTokens,
      if (s.temperature != null) 'temperature': s.temperature,
      if (s.topP != null) 'top_p': s.topP,
      if (s.topK != null) 'top_k': s.topK,
      if (s.minP != null) 'min_p': s.minP,
      if (s.frequencyPenalty != null) 'frequency_penalty': s.frequencyPenalty,
      if (s.presencePenalty != null) 'presence_penalty': s.presencePenalty,
      if (s.repetitionPenalty != null)
        'repetition_penalty': s.repetitionPenalty,
      if (s.seed != null) 'seed': s.seed,
      if (s.reasoningEffort.isNotEmpty) 'reasoning_effort': s.reasoningEffort,
      if (s.stopSequences.isNotEmpty) 'stop': s.stopSequences,
      'assistant_prefill': preset.prefill,
      'wi_format': preset.wiFormat,
      'scenario_format': preset.scenarioFormat,
      'personality_format': preset.personalityFormat,
      'impersonation_prompt': preset.impersonationPrompt,
      'continue_nudge_prompt': preset.continueNudgePrompt,
      'group_nudge_prompt': preset.groupNudgePrompt,
      'new_chat_prompt': preset.newChatPrompt,
      'prompts': [for (final p in preset.prompts) p.toJson()],
      'prompt_order': [
        {
          'character_id': 100001,
          'order': [for (final o in preset.promptOrder) o.toJson()],
        },
      ],
    };
  }

  // ---------------------------------------------------------------- 正则脚本

  static List<StRegexScript> decodeRegexJson(
    String jsonText, {
    StRegexScope scope = StRegexScope.global,
    String characterId = '',
  }) {
    final decoded = jsonDecode(jsonText);
    final items = <Map<String, Object?>>[];
    if (decoded is List) {
      for (final item in decoded) {
        if (item is Map) items.add(item.cast<String, Object?>());
      }
    } else if (decoded is Map) {
      items.add(decoded.cast<String, Object?>());
    } else {
      throw const FormatException('正则脚本 JSON 应为对象或数组');
    }
    return [
      for (var i = 0; i < items.length; i++)
        _decodeRegexEntry(
          items[i],
          scope: scope,
          characterId: characterId,
          sortIndex: i,
        ),
    ];
  }

  static StRegexScript _decodeRegexEntry(
    Map<String, Object?> raw, {
    required StRegexScope scope,
    required String characterId,
    required int sortIndex,
  }) => StRegexScript(
    id: newId('rx'),
    name: _str(raw['scriptName']).isNotEmpty
        ? _str(raw['scriptName'])
        : (_str(raw['name']).isNotEmpty ? _str(raw['name']) : '未命名正则'),
    scope: scope,
    characterId: characterId,
    findRegex: _str(raw['findRegex']),
    replaceString: _str(raw['replaceString']),
    trimStrings: _strList(raw['trimStrings']),
    placement: [
      for (final p in (raw['placement'] as List?) ?? const [2])
        if (p is num) p.toInt(),
    ],
    disabled: raw['disabled'] == true,
    markdownOnly: raw['markdownOnly'] == true,
    promptOnly: raw['promptOnly'] == true,
    runOnEdit: raw['runOnEdit'] == true,
    substituteRegex: _int(raw['substituteRegex'], 0),
    minDepth: _nullableInt(raw['minDepth']),
    maxDepth: _nullableInt(raw['maxDepth']),
    sortIndex: sortIndex,
  );

  static Map<String, Object?> encodeRegexJson(StRegexScript script) => {
    'id': script.id,
    'scriptName': script.name,
    'findRegex': script.findRegex,
    'replaceString': script.replaceString,
    'trimStrings': script.trimStrings,
    'placement': script.placement,
    'disabled': script.disabled,
    'markdownOnly': script.markdownOnly,
    'promptOnly': script.promptOnly,
    'runOnEdit': script.runOnEdit,
    'substituteRegex': script.substituteRegex,
    'minDepth': script.minDepth,
    'maxDepth': script.maxDepth,
  };

  // ------------------------------------------------------------- JSONL 聊天记录

  static List<StMessage> decodeChatJsonl(
    String raw, {
    required String chatId,
    String characterId = '',
  }) {
    final lines = const LineSplitter().convert(raw);
    final out = <StMessage>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    var seq = 0;
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(trimmed);
      } on FormatException {
        continue;
      }
      if (decoded is! Map) continue;
      final map = decoded.cast<String, Object?>();
      // 首行 metadata（含 user_name / character_name 但无 mes 字段）跳过。
      if (!map.containsKey('mes') && !map.containsKey('swipes')) continue;
      final isUser = map['is_user'] == true;
      final isSystem = map['is_system'] == true;
      final mes = _str(map['mes']);
      final swipesRaw = _strList(map['swipes']);
      final swipes = swipesRaw.isNotEmpty ? swipesRaw : <String>[mes];
      final swipeId = _int(map['swipe_id'], 0).clamp(0, swipes.length - 1);
      final extra = _map(map['extra']);
      final reasoning = _str(extra['reasoning']);
      final reasoningSwipes = <String>[
        for (var i = 0; i < swipes.length; i++) i == swipeId ? reasoning : '',
      ];
      out.add(
        StMessage(
          id: newId('msg'),
          chatId: chatId,
          seq: seq++,
          role: isUser ? LlmRole.user : LlmRole.assistant,
          speakerName: _str(map['name']),
          speakerCharId: isUser ? '' : characterId,
          swipes: swipes,
          swipeIndex: swipeId,
          reasoningSwipes: reasoningSwipes,
          isHidden: isSystem,
          extra: extra,
          createdAt: now + seq,
          updatedAt: now + seq,
        ),
      );
    }
    return out;
  }

  static String encodeChatJsonl({
    required StChat chat,
    required List<StMessage> messages,
    required String userName,
    required String characterName,
  }) {
    final buffer = StringBuffer();
    buffer.writeln(
      jsonEncode({
        'user_name': userName,
        'character_name': characterName,
        'create_date': DateTime.fromMillisecondsSinceEpoch(
          chat.createdAt > 0
              ? chat.createdAt
              : DateTime.now().millisecondsSinceEpoch,
        ).toIso8601String(),
        'chat_metadata': {
          'note_prompt': chat.authorsNote.content,
          'note_depth': chat.authorsNote.depth,
          'variables': chat.variables,
        },
      }),
    );
    for (final m in messages) {
      final isUser = m.role == LlmRole.user;
      final extra = <String, Object?>{
        ...m.extra,
        if (m.activeReasoning.isNotEmpty) 'reasoning': m.activeReasoning,
      };
      buffer.writeln(
        jsonEncode({
          'name': m.speakerName.isNotEmpty
              ? m.speakerName
              : (isUser ? userName : characterName),
          'is_user': isUser,
          'is_system': m.isHidden,
          'send_date': DateTime.fromMillisecondsSinceEpoch(
            m.createdAt > 0
                ? m.createdAt
                : DateTime.now().millisecondsSinceEpoch,
          ).toIso8601String(),
          'mes': m.activeText,
          'swipes': m.swipes,
          'swipe_id': m.safeSwipeIndex,
          'extra': extra,
        }),
      );
    }
    return buffer.toString();
  }

  // ---------------------------------------------------------------- 工具函数

  static bool _isZip(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;

  static String? _findChunkIgnoreCase(Map<String, String> map, String key) {
    final lower = key.toLowerCase();
    for (final e in map.entries) {
      if (e.key.toLowerCase() == lower) return e.value;
    }
    return null;
  }

  static String _decodeMaybeBase64(String raw) {
    if (raw.startsWith('{') && raw.endsWith('}')) return raw;
    final clean = raw.replaceAll(RegExp(r'\s+'), '');
    final normalized = base64.normalize(clean);
    return utf8.decode(base64Decode(normalized), allowMalformed: true);
  }

  static String _str(Object? v) => v == null ? '' : '$v';

  static int _int(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? fallback;
    return fallback;
  }

  static int? _nullableInt(Object? v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  static double? _nullableDouble(Object? v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim());
    return null;
  }

  static List<String> _strList(Object? v) {
    if (v is! List) return const [];
    return [for (final item in v) '$item'];
  }

  static Map<String, Object?> _map(Object? v) {
    if (v is! Map) return const {};
    return v.cast<String, Object?>();
  }
}
