import '../core/llm/provider_models.dart';
import 'models.dart';
import 'st_models.dart';

/// 所有本地持久化能力的门面。SQLite 是生产实现，内存实现给测试与第一次
/// 启动的演示数据用；上层只认这个接口。
abstract class FotextStore {
  Future<void> init();
  Future<void> close();

  Future<List<Book>> books();
  Future<Book?> book(String id);
  Future<void> saveBook(Book book);
  Future<void> deleteBook(String id);

  Future<List<Volume>> volumes(String bookId);
  Future<void> saveVolume(Volume volume);
  Future<void> deleteVolume(String id);

  Future<List<Chapter>> chapters(String bookId);
  Future<Chapter?> chapter(String id);
  Future<void> saveChapter(Chapter chapter);
  Future<void> deleteChapter(String id);
  Future<List<Chapter>> searchChapters(String bookId, String query);

  Future<List<ChapterSnapshot>> snapshots(String chapterId);
  Future<void> addSnapshot(ChapterSnapshot snapshot);
  Future<void> deleteSnapshot(String id);
  Future<void> trimSnapshots(String chapterId, {int keep = 40});

  Future<List<LoreCard>> loreCards(String bookId);
  Future<void> saveLoreCard(LoreCard card);
  Future<void> deleteLoreCard(String id);

  Future<List<Annotation>> annotationsOfChapter(String chapterId);
  Future<List<Annotation>> annotationsOfBook(String bookId);
  Future<void> saveAnnotation(Annotation annotation);
  Future<void> deleteAnnotation(String id);

  Future<List<Spark>> sparks();
  Future<void> saveSpark(Spark spark);
  Future<void> deleteSpark(String id);

  Future<List<PromptCard>> prompts();
  Future<void> savePrompt(PromptCard card);
  Future<void> deletePrompt(String id);

  Future<List<ProviderConfig>> providers();
  Future<void> saveProvider(ProviderConfig provider);
  Future<void> deleteProvider(String id);

  Future<void> addWritingChars(String day, int delta);
  Future<List<WritingDay>> writingDays({int days = 180});

  // ------------------------------------------------------------- 跟书 AI 对话

  Future<List<BookChatMessage>> bookChatMessages(String bookId);
  Future<void> saveBookChatMessage(BookChatMessage message);
  Future<void> deleteBookChatMessage(String id);
  Future<void> deleteBookChatMessagesFromSeq(String bookId, int fromSeq);
  Future<void> clearBookChat(String bookId);

  // ------------------------------------------------------------- SillyTavern

  Future<List<StCharacter>> stCharacters();
  Future<StCharacter?> stCharacter(String id);
  Future<void> saveStCharacter(StCharacter character);
  Future<void> deleteStCharacter(String id);

  Future<List<StPersona>> stPersonas();
  Future<void> saveStPersona(StPersona persona);
  Future<void> deleteStPersona(String id);

  Future<List<StLorebook>> stLorebooks();
  Future<StLorebook?> stLorebook(String id);
  Future<void> saveStLorebook(StLorebook lorebook);
  Future<void> deleteStLorebook(String id);

  Future<List<StLoreEntry>> stLoreEntries(String lorebookId);
  Future<void> saveStLoreEntry(StLoreEntry entry);
  Future<void> saveStLoreEntries(String lorebookId, List<StLoreEntry> entries);
  Future<void> deleteStLoreEntry(String id);

  Future<List<StPreset>> stPresets();
  Future<void> saveStPreset(StPreset preset);
  Future<void> deleteStPreset(String id);

  Future<List<StRegexScript>> stRegexScripts({String? characterId});
  Future<void> saveStRegexScript(StRegexScript script);
  Future<void> deleteStRegexScript(String id);

  Future<List<StGroup>> stGroups();
  Future<StGroup?> stGroup(String id);
  Future<void> saveStGroup(StGroup group);
  Future<void> deleteStGroup(String id);

  Future<List<StChat>> stChats({String? characterId, String? groupId});
  Future<StChat?> stChat(String id);
  Future<void> saveStChat(StChat chat);
  Future<void> deleteStChat(String id);

  Future<List<StMessage>> stMessages(String chatId);
  Future<void> saveStMessage(StMessage message);
  Future<void> deleteStMessage(String id);
  Future<void> deleteStMessagesFromSeq(String chatId, int fromSeq);

  Future<List<StQuickReply>> stQuickReplies();
  Future<void> saveStQuickReply(StQuickReply reply);
  Future<void> deleteStQuickReply(String id);
}

/// 纯内存实现：单测与 `flutter test` 里没有 sqflite 平台通道，用它兜住。
class MemoryStore implements FotextStore {
  final Map<String, Book> _books = {};
  final Map<String, Volume> _volumes = {};
  final Map<String, Chapter> _chapters = {};
  final Map<String, ChapterSnapshot> _snapshots = {};
  final Map<String, LoreCard> _lore = {};
  final Map<String, Annotation> _annotations = {};
  final Map<String, Spark> _sparks = {};
  final Map<String, PromptCard> _prompts = {};
  final Map<String, ProviderConfig> _providers = {};
  final Map<String, int> _writing = {};
  final Map<String, BookChatMessage> _bookChats = {};
  final Map<String, StCharacter> _stCharacters = {};
  final Map<String, StPersona> _stPersonas = {};
  final Map<String, StLorebook> _stLorebooks = {};
  final Map<String, StLoreEntry> _stLoreEntries = {};
  final Map<String, StPreset> _stPresets = {};
  final Map<String, StRegexScript> _stRegex = {};
  final Map<String, StGroup> _stGroups = {};
  final Map<String, StChat> _stChats = {};
  final Map<String, StMessage> _stMessages = {};
  final Map<String, StQuickReply> _stQuickReplies = {};

  @override
  Future<void> init() async {}

  @override
  Future<void> close() async {}

  @override
  Future<List<Book>> books() async {
    final list = _books.values.toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return list;
  }

  @override
  Future<Book?> book(String id) async => _books[id];

  @override
  Future<void> saveBook(Book book) async => _books[book.id] = book;

  @override
  Future<void> deleteBook(String id) async {
    _books.remove(id);
    _volumes.removeWhere((_, v) => v.bookId == id);
    final chapters = _chapters.values.where((c) => c.bookId == id).toList();
    for (final chapter in chapters) {
      _snapshots.removeWhere((_, s) => s.chapterId == chapter.id);
      _chapters.remove(chapter.id);
    }
    _lore.removeWhere((_, c) => c.bookId == id);
    _annotations.removeWhere((_, a) => a.bookId == id);
    _bookChats.removeWhere((_, m) => m.bookId == id);
  }

  @override
  Future<List<Volume>> volumes(String bookId) async {
    final list = _volumes.values.where((v) => v.bookId == bookId).toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return list;
  }

  @override
  Future<void> saveVolume(Volume volume) async => _volumes[volume.id] = volume;

  @override
  Future<void> deleteVolume(String id) async {
    _volumes.remove(id);
    final chapters = _chapters.values.where((c) => c.volumeId == id).toList();
    for (final chapter in chapters) {
      _snapshots.removeWhere((_, s) => s.chapterId == chapter.id);
      _annotations.removeWhere((_, a) => a.chapterId == chapter.id);
      _chapters.remove(chapter.id);
    }
  }

  @override
  Future<List<Chapter>> chapters(String bookId) async {
    final list = _chapters.values.where((c) => c.bookId == bookId).toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return list;
  }

  @override
  Future<Chapter?> chapter(String id) async => _chapters[id];

  @override
  Future<void> saveChapter(Chapter chapter) async =>
      _chapters[chapter.id] = chapter;

  @override
  Future<void> deleteChapter(String id) async {
    _chapters.remove(id);
    _snapshots.removeWhere((_, s) => s.chapterId == id);
    _annotations.removeWhere((_, a) => a.chapterId == id);
  }

  @override
  Future<List<Chapter>> searchChapters(String bookId, String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];
    return _chapters.values
        .where(
          (c) =>
              c.bookId == bookId &&
              (c.title.toLowerCase().contains(q) ||
                  c.content.toLowerCase().contains(q)),
        )
        .toList();
  }

  @override
  Future<List<ChapterSnapshot>> snapshots(String chapterId) async {
    final list =
        _snapshots.values.where((s) => s.chapterId == chapterId).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<void> addSnapshot(ChapterSnapshot snapshot) async =>
      _snapshots[snapshot.id] = snapshot;

  @override
  Future<void> deleteSnapshot(String id) async => _snapshots.remove(id);

  @override
  Future<void> trimSnapshots(String chapterId, {int keep = 40}) async {
    final list = await snapshots(chapterId);
    for (final old in list.skip(keep)) {
      _snapshots.remove(old.id);
    }
  }

  @override
  Future<List<LoreCard>> loreCards(String bookId) async =>
      _lore.values.where((c) => c.bookId == bookId).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  @override
  Future<void> saveLoreCard(LoreCard card) async => _lore[card.id] = card;

  @override
  Future<void> deleteLoreCard(String id) async => _lore.remove(id);

  @override
  Future<List<Annotation>> annotationsOfChapter(String chapterId) async =>
      _annotations.values.where((a) => a.chapterId == chapterId).toList()
        ..sort((a, b) => a.paragraphIndex.compareTo(b.paragraphIndex));

  @override
  Future<List<Annotation>> annotationsOfBook(String bookId) async =>
      _annotations.values.where((a) => a.bookId == bookId).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  @override
  Future<void> saveAnnotation(Annotation annotation) async =>
      _annotations[annotation.id] = annotation;

  @override
  Future<void> deleteAnnotation(String id) async => _annotations.remove(id);

  @override
  Future<List<Spark>> sparks() async {
    final list = _sparks.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<void> saveSpark(Spark spark) async => _sparks[spark.id] = spark;

  @override
  Future<void> deleteSpark(String id) async => _sparks.remove(id);

  @override
  Future<List<PromptCard>> prompts() async {
    final list = _prompts.values.toList()
      ..sort((a, b) {
        if (a.builtin != b.builtin) return a.builtin ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return list;
  }

  @override
  Future<void> savePrompt(PromptCard card) async => _prompts[card.id] = card;

  @override
  Future<void> deletePrompt(String id) async => _prompts.remove(id);

  @override
  Future<List<ProviderConfig>> providers() async {
    final list = _providers.values.toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return list;
  }

  @override
  Future<void> saveProvider(ProviderConfig provider) async =>
      _providers[provider.id] = provider;

  @override
  Future<void> deleteProvider(String id) async => _providers.remove(id);

  @override
  Future<void> addWritingChars(String day, int delta) async =>
      _writing[day] = (_writing[day] ?? 0) + delta;

  @override
  Future<List<WritingDay>> writingDays({int days = 180}) async {
    final list =
        _writing.entries
            .map((e) => WritingDay(day: e.key, chars: e.value))
            .toList()
          ..sort((a, b) => a.day.compareTo(b.day));
    if (list.length <= days) return list;
    return list.sublist(list.length - days);
  }

  // ------------------------------------------------------------- SillyTavern

  @override
  Future<List<StCharacter>> stCharacters() async {
    final list = _stCharacters.values.toList()
      ..sort((a, b) {
        if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return list;
  }

  @override
  Future<StCharacter?> stCharacter(String id) async => _stCharacters[id];

  @override
  Future<void> saveStCharacter(StCharacter character) async =>
      _stCharacters[character.id] = character;

  @override
  Future<void> deleteStCharacter(String id) async {
    final char = _stCharacters.remove(id);
    if (char != null && char.linkedLorebookId.isNotEmpty) {
      await deleteStLorebook(char.linkedLorebookId);
    }
    _stRegex.removeWhere((_, r) => r.characterId == id);
    final chats = _stChats.values.where((c) => c.characterId == id).toList();
    for (final c in chats) {
      await deleteStChat(c.id);
    }
  }

  @override
  Future<List<StPersona>> stPersonas() async {
    final list = _stPersonas.values.toList()
      ..sort((a, b) {
        if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return list;
  }

  @override
  Future<void> saveStPersona(StPersona persona) async =>
      _stPersonas[persona.id] = persona;

  @override
  Future<void> deleteStPersona(String id) async => _stPersonas.remove(id);

  @override
  Future<List<StLorebook>> stLorebooks() async {
    final list = _stLorebooks.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<StLorebook?> stLorebook(String id) async => _stLorebooks[id];

  @override
  Future<void> saveStLorebook(StLorebook lorebook) async =>
      _stLorebooks[lorebook.id] = lorebook;

  @override
  Future<void> deleteStLorebook(String id) async {
    _stLorebooks.remove(id);
    _stLoreEntries.removeWhere((_, e) => e.lorebookId == id);
  }

  @override
  Future<List<StLoreEntry>> stLoreEntries(String lorebookId) async {
    final list =
        _stLoreEntries.values.where((e) => e.lorebookId == lorebookId).toList()
          ..sort((a, b) {
            final byOrder = a.insertionOrder.compareTo(b.insertionOrder);
            return byOrder != 0 ? byOrder : a.uid.compareTo(b.uid);
          });
    return list;
  }

  @override
  Future<void> saveStLoreEntry(StLoreEntry entry) async =>
      _stLoreEntries[entry.id] = entry;

  @override
  Future<void> saveStLoreEntries(
    String lorebookId,
    List<StLoreEntry> entries,
  ) async {
    _stLoreEntries.removeWhere((_, e) => e.lorebookId == lorebookId);
    for (final entry in entries) {
      _stLoreEntries[entry.id] = entry;
    }
  }

  @override
  Future<void> deleteStLoreEntry(String id) async => _stLoreEntries.remove(id);

  @override
  Future<List<StPreset>> stPresets() async {
    final list = _stPresets.values.toList()
      ..sort((a, b) {
        if (a.builtin != b.builtin) return a.builtin ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return list;
  }

  @override
  Future<void> saveStPreset(StPreset preset) async =>
      _stPresets[preset.id] = preset;

  @override
  Future<void> deleteStPreset(String id) async => _stPresets.remove(id);

  @override
  Future<List<StRegexScript>> stRegexScripts({String? characterId}) async {
    final list = _stRegex.values.where((r) {
      if (characterId == null) return true;
      return r.characterId == characterId;
    }).toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return list;
  }

  @override
  Future<void> saveStRegexScript(StRegexScript script) async =>
      _stRegex[script.id] = script;

  @override
  Future<void> deleteStRegexScript(String id) async => _stRegex.remove(id);

  @override
  Future<List<StGroup>> stGroups() async {
    final list = _stGroups.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<StGroup?> stGroup(String id) async => _stGroups[id];

  @override
  Future<void> saveStGroup(StGroup group) async => _stGroups[group.id] = group;

  @override
  Future<void> deleteStGroup(String id) async {
    _stGroups.remove(id);
    final chats = _stChats.values.where((c) => c.groupId == id).toList();
    for (final c in chats) {
      await deleteStChat(c.id);
    }
  }

  @override
  Future<List<StChat>> stChats({String? characterId, String? groupId}) async {
    final list = _stChats.values.where((c) {
      if (characterId != null && c.characterId != characterId) return false;
      if (groupId != null && c.groupId != groupId) return false;
      return true;
    }).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<StChat?> stChat(String id) async => _stChats[id];

  @override
  Future<void> saveStChat(StChat chat) async => _stChats[chat.id] = chat;

  @override
  Future<void> deleteStChat(String id) async {
    _stChats.remove(id);
    _stMessages.removeWhere((_, m) => m.chatId == id);
  }

  @override
  Future<List<StMessage>> stMessages(String chatId) async {
    final list = _stMessages.values.where((m) => m.chatId == chatId).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return list;
  }

  @override
  Future<void> saveStMessage(StMessage message) async =>
      _stMessages[message.id] = message;

  @override
  Future<void> deleteStMessage(String id) async => _stMessages.remove(id);

  @override
  Future<void> deleteStMessagesFromSeq(String chatId, int fromSeq) async {
    _stMessages.removeWhere((_, m) => m.chatId == chatId && m.seq >= fromSeq);
  }

  @override
  Future<List<StQuickReply>> stQuickReplies() async {
    final list = _stQuickReplies.values.toList()
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return list;
  }

  @override
  Future<void> saveStQuickReply(StQuickReply reply) async =>
      _stQuickReplies[reply.id] = reply;

  @override
  Future<void> deleteStQuickReply(String id) async =>
      _stQuickReplies.remove(id);

  @override
  Future<List<BookChatMessage>> bookChatMessages(String bookId) async {
    final list = _bookChats.values.where((m) => m.bookId == bookId).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return list;
  }

  @override
  Future<void> saveBookChatMessage(BookChatMessage message) async =>
      _bookChats[message.id] = message;

  @override
  Future<void> deleteBookChatMessage(String id) async => _bookChats.remove(id);

  @override
  Future<void> deleteBookChatMessagesFromSeq(String bookId, int fromSeq) async {
    _bookChats.removeWhere((_, m) => m.bookId == bookId && m.seq >= fromSeq);
  }

  @override
  Future<void> clearBookChat(String bookId) async {
    _bookChats.removeWhere((_, m) => m.bookId == bookId);
  }
}
