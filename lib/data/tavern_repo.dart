import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/context_packer.dart' show estimateTokens;
import '../core/llm/provider_models.dart';
import '../core/st/prompt_assembler.dart';
import '../core/st/st_codecs.dart';
import 'models.dart';
import 'st_models.dart';
import 'store.dart';

/// 酒馆资产与会话仓储：封装全部 `st_*` 表操作、本地图片落盘以及与小说库的双向桥接。
class TavernRepo {
  TavernRepo({required this.store, Directory? assetsRootOverride})
    : _assetsRootOverride = assetsRootOverride;

  final FotextStore store;
  final Directory? _assetsRootOverride;
  Directory? _cachedAssetsRoot;

  /// 本地资产根目录：`<appDocumentsDir>/tavern_assets`；在无平台通道的单测下返回 null。
  Future<Directory?> assetsRoot() async {
    if (_assetsRootOverride != null) return _assetsRootOverride;
    if (_cachedAssetsRoot != null) return _cachedAssetsRoot;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'tavern_assets'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _cachedAssetsRoot = dir;
      return dir;
    } on Object {
      return null;
    }
  }

  /// 将图片字节保存到 `<assetsRoot>/<subDir>/<fileName>` 并返回绝对路径。
  Future<String> saveAssetBytes(
    Uint8List bytes, {
    required String subDir,
    required String fileName,
  }) async {
    final root = await assetsRoot();
    if (root == null) return '';
    final dir = Directory(p.join(root.path, subDir));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final file = File(p.join(dir.path, safeName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// 保存头像到 `avatars/`，文件名带时间戳确保 Image.file 不命中旧缓存，并清理旧托管头像。
  Future<String> saveAvatarBytes(
    String id,
    Uint8List bytes, {
    String ext = 'png',
    String? oldAvatarPath,
    String prefix = '',
  }) async {
    if (bytes.isEmpty) return '';
    final safeId = id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final safeExt = ext
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final finalExt = safeExt.isEmpty ? 'png' : safeExt;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final path = await saveAssetBytes(
      bytes,
      subDir: 'avatars',
      fileName: '$prefix${safeId}_$stamp.$finalExt',
    );
    if (path.isNotEmpty &&
        oldAvatarPath != null &&
        oldAvatarPath.trim().isNotEmpty &&
        oldAvatarPath != path) {
      await deleteManagedAsset(oldAvatarPath);
    }
    return path;
  }

  /// 仅删除位于 `tavern_assets` 托管目录下的文件，绝不误删外部用户相册图片。
  Future<void> deleteManagedAsset(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return;
    final root = await assetsRoot();
    if (root == null) return;
    try {
      final rootAbs = p.canonicalize(root.path);
      final targetAbs = p.canonicalize(trimmed);
      if (!p.isWithin(rootAbs, targetAbs)) return;
      final file = File(targetAbs);
      if (file.existsSync()) await file.delete();
    } on Object {
      // 忽略清理失败，不影响主流程。
    }
  }

  Future<Uint8List?> readAssetBytes(String filePath) async {
    if (filePath.trim().isEmpty) return null;
    try {
      final file = File(filePath);
      if (!file.existsSync()) return null;
      return await file.readAsBytes();
    } on Object {
      return null;
    }
  }

  // ------------------------------------------------------------------ 角色卡

  Future<List<StCharacter>> characters() => store.stCharacters();

  Future<StCharacter?> character(String id) => store.stCharacter(id);

  Future<void> saveCharacter(StCharacter character) => store.saveStCharacter(
    character.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
  );

  /// 自定义或重置角色卡头像：落盘新图片、清理旧托管图并写回数据库。
  Future<StCharacter> updateCharacterAvatar(
    StCharacter character, {
    Uint8List? imageBytes,
    String imageExt = 'png',
    bool clearAvatar = false,
  }) async {
    var nextPath = character.avatarPath;
    if (imageBytes != null && imageBytes.isNotEmpty) {
      final saved = await saveAvatarBytes(
        character.id,
        imageBytes,
        ext: imageExt,
        oldAvatarPath: character.avatarPath,
      );
      if (saved.isNotEmpty) nextPath = saved;
    } else if (clearAvatar) {
      await deleteManagedAsset(character.avatarPath);
      nextPath = '';
    }
    final updated = character.copyWith(
      avatarPath: nextPath,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveStCharacter(updated);
    return updated;
  }

  Future<void> deleteCharacter(String id) async {
    final existing = await store.stCharacter(id);
    await store.deleteStCharacter(id);
    if (existing != null && existing.avatarPath.isNotEmpty) {
      await deleteManagedAsset(existing.avatarPath);
    }
  }

  /// 从 PNG / JSON / CHARX 字节一键导入角色卡（含头像、内嵌世界书、绑定正则、V3 表情立绘）。
  Future<StCharacter> importCharacterBytes(
    Uint8List bytes, {
    String fileName = '',
  }) async {
    final bundle = StCodecs.decodeCharacterBytes(bytes, fileName: fileName);
    var char = bundle.character;

    if (bundle.avatarBytes != null && bundle.avatarBytes!.isNotEmpty) {
      final path = await saveAssetBytes(
        bundle.avatarBytes!,
        subDir: 'avatars',
        fileName: '${char.id}.${bundle.avatarExt}',
      );
      if (path.isNotEmpty) char = char.copyWith(avatarPath: path);
    }

    if (bundle.expressionAssets.isNotEmpty) {
      final exprMap = <String, String>{};
      for (final entry in bundle.expressionAssets.entries) {
        final path = await saveAssetBytes(
          entry.value.bytes,
          subDir: p.join('expressions', char.id),
          fileName: '${entry.key}.${entry.value.ext}',
        );
        if (path.isNotEmpty) exprMap[entry.key] = path;
      }
      if (exprMap.isNotEmpty) char = char.copyWith(expressions: exprMap);
    }

    if (bundle.lorebook != null) {
      await store.saveStLorebook(bundle.lorebook!);
      await store.saveStLoreEntries(bundle.lorebook!.id, bundle.loreEntries);
    }

    for (final script in bundle.regexScripts) {
      await store.saveStRegexScript(script);
    }

    await store.saveStCharacter(char);
    return char;
  }

  Future<Uint8List> exportCharacterPng(StCharacter character) async {
    final avatarBytes = await readAssetBytes(character.avatarPath);
    StLorebook? lorebook;
    var entries = const <StLoreEntry>[];
    if (character.linkedLorebookId.isNotEmpty) {
      lorebook = await store.stLorebook(character.linkedLorebookId);
      if (lorebook != null) {
        entries = await store.stLoreEntries(lorebook.id);
      }
    }
    final regex = await store.stRegexScripts(characterId: character.id);
    return StCodecs.encodeCharacterPng(
      character,
      avatarPngBytes: avatarBytes,
      lorebook: lorebook,
      loreEntries: entries,
      regexScripts: regex,
    );
  }

  Future<String> exportCharacterJson(StCharacter character) async {
    StLorebook? lorebook;
    var entries = const <StLoreEntry>[];
    if (character.linkedLorebookId.isNotEmpty) {
      lorebook = await store.stLorebook(character.linkedLorebookId);
      if (lorebook != null) {
        entries = await store.stLoreEntries(lorebook.id);
      }
    }
    final regex = await store.stRegexScripts(characterId: character.id);
    final map = StCodecs.encodeCharacterCardJson(
      character,
      lorebook: lorebook,
      loreEntries: entries,
      regexScripts: regex,
      v3: true,
    );
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  // ---------------------------------------------------------------- 用户人设

  Future<List<StPersona>> personas() async {
    final existing = await store.stPersonas();
    if (existing.isEmpty) {
      final fallback = StPersona(
        id: 'default-persona',
        name: '旅人',
        description: '',
        isDefault: true,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await store.saveStPersona(fallback);
      return [fallback];
    }
    return existing;
  }

  Future<StPersona> resolvePersona({
    String? personaId,
    String? characterId,
    String? globalDefaultId,
  }) async {
    final all = await personas();
    if (personaId != null && personaId.isNotEmpty) {
      for (final p in all) {
        if (p.id == personaId) return p;
      }
    }
    if (characterId != null && characterId.isNotEmpty) {
      for (final p in all) {
        if (p.boundCharacterIds.contains(characterId)) return p;
      }
    }
    if (globalDefaultId != null && globalDefaultId.isNotEmpty) {
      for (final p in all) {
        if (p.id == globalDefaultId) return p;
      }
    }
    for (final p in all) {
      if (p.isDefault) return p;
    }
    return all.first;
  }

  Future<void> savePersona(StPersona persona) async {
    if (persona.isDefault) {
      final all = await store.stPersonas();
      for (final other in all) {
        if (other.id != persona.id && other.isDefault) {
          await store.saveStPersona(other.copyWith(isDefault: false));
        }
      }
    }
    await store.saveStPersona(
      persona.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  Future<void> deletePersona(String id) => store.deleteStPersona(id);

  // ------------------------------------------------------------------ 世界书

  Future<List<StLorebook>> lorebooks() => store.stLorebooks();

  Future<StLorebook?> lorebook(String id) => store.stLorebook(id);

  Future<void> saveLorebook(StLorebook lorebook) => store.saveStLorebook(
    lorebook.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
  );

  Future<void> deleteLorebook(String id) => store.deleteStLorebook(id);

  Future<List<StLoreEntry>> loreEntries(String lorebookId) =>
      store.stLoreEntries(lorebookId);

  Future<void> saveLoreEntry(StLoreEntry entry) => store.saveStLoreEntry(entry);

  Future<void> saveLoreEntries(String lorebookId, List<StLoreEntry> entries) =>
      store.saveStLoreEntries(lorebookId, entries);

  Future<void> deleteLoreEntry(String id) => store.deleteStLoreEntry(id);

  Future<StLorebook> importLorebookJson(
    String raw, {
    String fallbackName = '导入的世界书',
    StLorebookScope scope = StLorebookScope.global,
  }) async {
    final parsed = StCodecs.decodeLorebookJson(
      raw,
      fallbackName: fallbackName,
      scope: scope,
    );
    await store.saveStLorebook(parsed.lorebook);
    await store.saveStLoreEntries(parsed.lorebook.id, parsed.entries);
    return parsed.lorebook;
  }

  Future<String> exportLorebookJson(StLorebook lorebook) async {
    final entries = await store.stLoreEntries(lorebook.id);
    return const JsonEncoder.withIndent(
      '  ',
    ).convert(StCodecs.encodeLorebookJson(lorebook, entries));
  }

  /// 汇总某次对话生效的全部世界书条目（全局启用 + 角色绑定 + 群聊绑定 + 会话绑定）。
  Future<({List<StLoreEntry> entries, int budget, int scanDepth, bool recursive, int maxRec})>
  collectActiveLore({
    required StChat chat,
    StCharacter? character,
    StGroup? group,
    List<StCharacter> groupMembers = const [],
  }) async {
    final allBooks = await store.stLorebooks();
    final ids = <String>{
      for (final b in allBooks)
        if (b.globalEnabled) b.id,
      if (character != null && character.linkedLorebookId.isNotEmpty)
        character.linkedLorebookId,
      for (final m in groupMembers)
        if (m.linkedLorebookId.isNotEmpty) m.linkedLorebookId,
      if (group != null) ...group.linkedLorebookIds,
      ...chat.linkedLorebookIds,
    };

    final entries = <StLoreEntry>[];
    var budget = 2048;
    var scanDepth = 4;
    var recursive = true;
    var maxRec = 3;
    for (final book in allBooks) {
      if (!ids.contains(book.id)) continue;
      if (book.tokenBudget > budget) budget = book.tokenBudget;
      if (book.scanDepth > scanDepth) scanDepth = book.scanDepth;
      recursive = recursive || book.recursiveScanning;
      if (book.maxRecursionSteps > maxRec) maxRec = book.maxRecursionSteps;
      entries.addAll(await store.stLoreEntries(book.id));
    }
    return (
      entries: entries,
      budget: budget,
      scanDepth: scanDepth,
      recursive: recursive,
      maxRec: maxRec,
    );
  }

  // -------------------------------------------------------------------- 预设

  Future<List<StPreset>> presets() async {
    final existing = await store.stPresets();
    if (existing.where((p) => p.builtin).isEmpty) {
      for (final preset in builtinStPresets) {
        await store.saveStPreset(preset);
      }
      return store.stPresets();
    }
    return existing;
  }

  Future<StPreset> resolvePreset({String? chatPresetId, String? globalId}) async {
    final all = await presets();
    for (final id in [chatPresetId, globalId]) {
      if (id == null || id.isEmpty) continue;
      for (final p in all) {
        if (p.id == id) return p;
      }
    }
    return all.first;
  }

  Future<void> savePreset(StPreset preset) => store.saveStPreset(
    preset.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
  );

  Future<void> deletePreset(String id) => store.deleteStPreset(id);

  Future<StPreset> importPresetJson(
    String raw, {
    String fallbackName = '导入的预设',
  }) async {
    final preset = StCodecs.decodePresetJson(raw, fallbackName: fallbackName);
    await store.saveStPreset(preset);
    return preset;
  }

  // ---------------------------------------------------------------- 正则脚本

  Future<List<StRegexScript>> regexScripts({String? characterId}) =>
      store.stRegexScripts(characterId: characterId);

  Future<List<StRegexScript>> activeRegexFor(String characterId) async {
    final global = await store.stRegexScripts(characterId: '');
    final scoped = characterId.isEmpty
        ? const <StRegexScript>[]
        : await store.stRegexScripts(characterId: characterId);
    return [...global, ...scoped];
  }

  Future<void> saveRegexScript(StRegexScript script) =>
      store.saveStRegexScript(script);

  Future<void> deleteRegexScript(String id) => store.deleteStRegexScript(id);

  Future<List<StRegexScript>> importRegexJson(
    String raw, {
    StRegexScope scope = StRegexScope.global,
    String characterId = '',
  }) async {
    final list = StCodecs.decodeRegexJson(
      raw,
      scope: scope,
      characterId: characterId,
    );
    for (final script in list) {
      await store.saveStRegexScript(script);
    }
    return list;
  }

  // ---------------------------------------------------------------- 群聊房间

  Future<List<StGroup>> groups() => store.stGroups();

  Future<StGroup?> group(String id) => store.stGroup(id);

  Future<void> saveGroup(StGroup group) => store.saveStGroup(
    group.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
  );

  Future<void> deleteGroup(String id) => store.deleteStGroup(id);

  // ---------------------------------------------------------------- 对话与消息

  Future<List<StChat>> chats({String? characterId, String? groupId}) =>
      store.stChats(characterId: characterId, groupId: groupId);

  Future<StChat?> chat(String id) => store.stChat(id);

  Future<void> saveChat(StChat chat) => store.saveStChat(
    chat.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
  );

  Future<void> deleteChat(String id) => store.deleteStChat(id);

  Future<List<StMessage>> messages(String chatId) => store.stMessages(chatId);

  Future<void> saveMessage(StMessage message) => store.saveStMessage(message);

  Future<void> deleteMessage(String id) => store.deleteStMessage(id);

  Future<void> deleteMessagesFromSeq(String chatId, int fromSeq) =>
      store.deleteStMessagesFromSeq(chatId, fromSeq);

  /// 为单聊角色新建会话，并自动把 `firstMes + alternateGreetings` 灌成第 0 楼的多候选开场白。
  Future<StChat> createChatForCharacter(
    StCharacter character, {
    String personaId = '',
    String presetId = '',
    String? title,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final greetings = character.allGreetings;
    final chat = StChat(
      id: newId('chat'),
      title: (title == null || title.trim().isEmpty)
          ? '${character.name} · 新对话'
          : title.trim(),
      characterId: character.id,
      personaId: personaId,
      presetId: presetId,
      messageCount: greetings.isNotEmpty ? 1 : 0,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveStChat(chat);
    if (greetings.isNotEmpty) {
      await store.saveStMessage(
        StMessage(
          id: newId('msg'),
          chatId: chat.id,
          seq: 0,
          role: LlmRole.assistant,
          speakerName: character.effectiveName,
          speakerCharId: character.id,
          swipes: greetings,
          swipeIndex: 0,
          tokenCount: estimateTokens(greetings.first),
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    return chat;
  }

  /// 为群聊新建会话，自动选取首位有开场白（优先 `groupOnlyGreetings`）的成员落第 0 楼。
  Future<StChat> createChatForGroup(
    StGroup group,
    List<StCharacter> members, {
    String personaId = '',
    String presetId = '',
    String? title,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final initialMessages = <StMessage>[];
    for (final m in members) {
      final list = m.groupOnlyGreetings.isNotEmpty
          ? m.groupOnlyGreetings
          : m.allGreetings;
      if (list.isEmpty) continue;
      initialMessages.add(
        StMessage(
          id: newId('msg'),
          chatId: '',
          seq: initialMessages.length,
          role: LlmRole.assistant,
          speakerName: m.effectiveName,
          speakerCharId: m.id,
          swipes: list,
          swipeIndex: 0,
          tokenCount: estimateTokens(list.first),
          createdAt: now + initialMessages.length,
          updatedAt: now + initialMessages.length,
        ),
      );
      break;
    }

    final chat = StChat(
      id: newId('chat'),
      title: (title == null || title.trim().isEmpty)
          ? '${group.name} · 新剧场'
          : title.trim(),
      groupId: group.id,
      personaId: personaId,
      presetId: presetId,
      messageCount: initialMessages.length,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveStChat(chat);
    for (final msg in initialMessages) {
      await store.saveStMessage(
        StMessage(
          id: msg.id,
          chatId: chat.id,
          seq: msg.seq,
          role: msg.role,
          speakerName: msg.speakerName,
          speakerCharId: msg.speakerCharId,
          swipes: msg.swipes,
          swipeIndex: msg.swipeIndex,
          tokenCount: msg.tokenCount,
          createdAt: msg.createdAt,
          updatedAt: msg.updatedAt,
        ),
      );
    }
    return chat;
  }

  /// 从指定楼层分叉出一条新分支对话。
  Future<StChat> branchChat(
    StChat source,
    List<StMessage> sourceMessages,
    StMessage branchAt, {
    String? title,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final copied = [
      for (final m in sourceMessages)
        if (m.seq <= branchAt.seq) m,
    ];
    final forked = StChat(
      id: newId('chat'),
      title: (title == null || title.trim().isEmpty)
          ? '${source.title} · 分支#${branchAt.seq + 1}'
          : title.trim(),
      characterId: source.characterId,
      groupId: source.groupId,
      personaId: source.personaId,
      presetId: source.presetId,
      parentChatId: source.id,
      branchFromMessageId: branchAt.id,
      authorsNote: source.authorsNote,
      systemPromptOverride: source.systemPromptOverride,
      summary: source.summary,
      summaryUpToSeq: source.summaryUpToSeq.clamp(0, copied.length),
      variables: Map<String, String>.of(source.variables),
      linkedLorebookIds: List<String>.of(source.linkedLorebookIds),
      timedEffects: source.timedEffects,
      backgroundPath: source.backgroundPath,
      messageCount: copied.length,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveStChat(forked);
    var seq = 0;
    for (final m in copied) {
      await store.saveStMessage(
        StMessage(
          id: newId('msg'),
          chatId: forked.id,
          seq: seq++,
          role: m.role,
          speakerName: m.speakerName,
          speakerCharId: m.speakerCharId,
          swipes: List<String>.of(m.swipes),
          swipeIndex: m.swipeIndex,
          reasoningSwipes: List<String>.of(m.reasoningSwipes),
          isHidden: m.isHidden,
          tokenCount: m.tokenCount,
          extra: Map<String, Object?>.of(m.extra),
          createdAt: m.createdAt,
          updatedAt: m.updatedAt,
        ),
      );
    }
    return forked;
  }

  /// 导入 `.jsonl` 聊天记录为角色的新存档。
  Future<StChat> importChatJsonl({
    required StCharacter character,
    required String rawJsonl,
    String title = '导入的对话',
    String personaId = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final chatId = newId('chat');
    final msgs = StCodecs.decodeChatJsonl(
      rawJsonl,
      chatId: chatId,
      characterId: character.id,
    );
    final chat = StChat(
      id: chatId,
      title: title,
      characterId: character.id,
      personaId: personaId,
      messageCount: msgs.length,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveStChat(chat);
    for (final m in msgs) {
      await store.saveStMessage(m);
    }
    return chat;
  }

  // ---------------------------------------------------------------- 快捷回复

  Future<List<StQuickReply>> quickReplies() async {
    final existing = await store.stQuickReplies();
    if (existing.isEmpty) {
      for (final qr in builtinQuickReplies) {
        await store.saveStQuickReply(qr);
      }
      return store.stQuickReplies();
    }
    return existing;
  }

  Future<void> saveQuickReply(StQuickReply reply) =>
      store.saveStQuickReply(reply);

  Future<void> deleteQuickReply(String id) => store.deleteStQuickReply(id);

  // ------------------------------------------------------- 与长篇小说的双向桥接

  /// 将 Fotext 小说里的人物设定卡一键转为酒馆角色卡，便于在酒馆「试戏」。
  Future<StCharacter> createCharacterFromLoreCard(
    LoreCard card, {
    Book? book,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final scenario = book == null
        ? ''
        : [
            if (book.title.isNotEmpty) '作品：《${book.title}》',
            if (book.worldNote.isNotEmpty) book.worldNote,
          ].join('\n');
    final char = StCharacter(
      id: newId('char'),
      name: card.name,
      description: [
        if (card.summary.isNotEmpty) card.summary,
        if (card.detail.isNotEmpty) card.detail,
      ].join('\n\n'),
      personality: card.summary,
      scenario: scenario,
      firstMes: '*${card.name}停下手中动作，抬眼看向你。*「找我有事？」',
      tags: [
        '来自小说',
        if (book != null && book.title.isNotEmpty) book.title,
      ],
      creator: 'Fotext 试戏导出',
      createdAt: now,
      updatedAt: now,
    );
    await store.saveStCharacter(char);
    return char;
  }

  /// 将酒馆角色卡收录为某部小说的人物设定卡。
  LoreCard buildLoreCardFromCharacter(StCharacter char, String bookId) {
    final detailParts = <String>[
      if (char.description.trim().isNotEmpty) '【身份】${char.description.trim()}',
      if (char.personality.trim().isNotEmpty)
        '【性格与口癖】${char.personality.trim()}',
      if (char.scenario.trim().isNotEmpty) '【关系】${char.scenario.trim()}',
    ];
    final summary = char.personality.trim().isNotEmpty
        ? _clip(char.personality.trim(), 80)
        : _clip(char.description.trim(), 80);
    final keywords = <String>{
      char.name.trim(),
      if (char.nickname.trim().isNotEmpty) char.nickname.trim(),
    }.where((e) => e.isNotEmpty).join('，');
    return LoreCard(
      id: newId('lore'),
      bookId: bookId,
      kind: LoreKind.character,
      name: char.name,
      keywords: keywords,
      summary: summary,
      detail: detailParts.join('\n'),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 将一组酒馆对话楼层整理成干净的中文草稿，用于直接导入小说章节。
  static String formatMessagesAsNovelDraft(List<StMessage> messages) {
    final buf = StringBuffer();
    for (final m in messages) {
      if (m.isHidden) continue;
      final text = m.activeText.trim();
      if (text.isEmpty) continue;
      if (buf.isNotEmpty) buf.writeln('\n');
      buf.write(text);
    }
    return buf.toString();
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max)}…';
}

/// 预置快捷回复胶囊。
const List<StQuickReply> builtinQuickReplies = <StQuickReply>[
  StQuickReply(
    id: 'builtin-qr-continue',
    label: '继续推进',
    message: '/continue',
    autoSend: true,
    sortIndex: 0,
  ),
  StQuickReply(
    id: 'builtin-qr-impersonate',
    label: '帮我写',
    message: '/impersonate',
    autoSend: true,
    sortIndex: 1,
  ),
  StQuickReply(
    id: 'builtin-qr-detail',
    label: '细写环境与神态',
    message: '（请放慢节奏，重点描写此刻的环境细节、神态与心理波动。）',
    autoSend: false,
    sortIndex: 2,
  ),
  StQuickReply(
    id: 'builtin-qr-roll',
    label: '掷骰 1d20',
    message: '/roll 1d20',
    autoSend: true,
    sortIndex: 3,
  ),
];
