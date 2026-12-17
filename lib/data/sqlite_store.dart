import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/llm/provider_models.dart';
import 'models.dart';
import 'st_models.dart';
import 'store.dart';

/// 生产环境的 SQLite 实现：一张表一类数据，书稿内容直接存在 [chapters]。
///
/// 检索走 FTS5 的 trigram 分词（中文能按三字窗口命中）；设备上的 SQLite 太老
/// 建不出 trigram 虚表时自动退回 LIKE，功能不降级，只是慢一点。
class SqliteStore implements FotextStore {
  SqliteStore._(this._db);

  /// 打开的库；测试可传入预建的 database。
  final Database _db;
  bool _fts = false;

  static Future<SqliteStore> open({String? path}) async {
    final target = path ?? p.join(await getDatabasesPath(), 'fotext.db');
    final db = await openDatabase(
      target,
      version: 4,
      onCreate: (db, version) async {
        for (final statement in _schema) {
          await db.execute(statement);
        }
        for (final statement in _schemaV2) {
          await db.execute(statement);
        }
        for (final statement in _schemaV4) {
          await db.execute(statement);
        }
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          for (final statement in _schemaV2) {
            await db.execute(statement);
          }
        }
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE books ADD COLUMN system_prompt TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 4) {
          for (final statement in _schemaV4) {
            await db.execute(statement);
          }
        }
      },
    );
    final store = SqliteStore._(db);
    store._fts = await store._tryCreateFts();
    return store;
  }

  /// 供测试直接包一个已迁移的库。
  static Future<SqliteStore> attach(Database db) async {
    final store = SqliteStore._(db);
    store._fts = await store._tryCreateFts();
    return store;
  }

  static const List<String> _schema = [
    '''CREATE TABLE books(
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      author TEXT NOT NULL DEFAULT '',
      synopsis TEXT NOT NULL DEFAULT '',
      genre TEXT NOT NULL DEFAULT '',
      accent_argb INTEGER NOT NULL DEFAULT 4283345653,
      pinned INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0,
      word_count INTEGER NOT NULL DEFAULT 0,
      daily_goal INTEGER NOT NULL DEFAULT 2000,
      style_note TEXT NOT NULL DEFAULT '',
      pov_note TEXT NOT NULL DEFAULT '',
      world_note TEXT NOT NULL DEFAULT '',
      system_prompt TEXT NOT NULL DEFAULT '',
      cover_path TEXT NOT NULL DEFAULT ''
    )''',
    '''CREATE TABLE volumes(
      id TEXT PRIMARY KEY,
      book_id TEXT NOT NULL,
      title TEXT NOT NULL,
      sort_index INTEGER NOT NULL DEFAULT 0,
      note TEXT NOT NULL DEFAULT ''
    )''',
    '''CREATE TABLE chapters(
      id TEXT PRIMARY KEY,
      book_id TEXT NOT NULL,
      volume_id TEXT NOT NULL,
      title TEXT NOT NULL,
      content TEXT NOT NULL DEFAULT '',
      sort_index INTEGER NOT NULL DEFAULT 0,
      word_count INTEGER NOT NULL DEFAULT 0,
      status INTEGER NOT NULL DEFAULT 0,
      summary TEXT NOT NULL DEFAULT '',
      outline TEXT NOT NULL DEFAULT '',
      cursor_offset INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE snapshots(
      id TEXT PRIMARY KEY,
      chapter_id TEXT NOT NULL,
      content TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL DEFAULT 0,
      label TEXT NOT NULL DEFAULT '',
      word_count INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE lore_cards(
      id TEXT PRIMARY KEY,
      book_id TEXT NOT NULL,
      kind TEXT NOT NULL DEFAULT 'concept',
      name TEXT NOT NULL,
      keywords TEXT NOT NULL DEFAULT '',
      summary TEXT NOT NULL DEFAULT '',
      detail TEXT NOT NULL DEFAULT '',
      always_on INTEGER NOT NULL DEFAULT 0,
      enabled INTEGER NOT NULL DEFAULT 1,
      updated_at INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE annotations(
      id TEXT PRIMARY KEY,
      book_id TEXT NOT NULL,
      chapter_id TEXT NOT NULL,
      kind TEXT NOT NULL DEFAULT 'note',
      body TEXT NOT NULL DEFAULT '',
      paragraph_index INTEGER NOT NULL DEFAULT 0,
      char_offset INTEGER NOT NULL DEFAULT 0,
      quote TEXT NOT NULL DEFAULT '',
      resolved INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE sparks(
      id TEXT PRIMARY KEY,
      text TEXT NOT NULL,
      tag TEXT NOT NULL DEFAULT '',
      book_id TEXT NOT NULL DEFAULT '',
      archived INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE prompt_cards(
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      kind TEXT NOT NULL DEFAULT 'skill',
      builtin INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE providers(
      id TEXT PRIMARY KEY,
      body TEXT NOT NULL,
      sort_index INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE writing_days(
      day TEXT PRIMARY KEY,
      chars INTEGER NOT NULL DEFAULT 0
    )''',
    'CREATE INDEX idx_volumes_book ON volumes(book_id)',
    'CREATE INDEX idx_chapters_book ON chapters(book_id)',
    'CREATE INDEX idx_chapters_volume ON chapters(volume_id)',
    'CREATE INDEX idx_snapshots_chapter ON snapshots(chapter_id)',
    'CREATE INDEX idx_lore_book ON lore_cards(book_id)',
    'CREATE INDEX idx_annotations_chapter ON annotations(chapter_id)',
    'CREATE INDEX idx_annotations_book ON annotations(book_id)',
  ];

  static const List<String> _schemaV2 = [
    '''CREATE TABLE IF NOT EXISTS st_characters(
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      favorite INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_personas(
      id TEXT PRIMARY KEY,
      is_default INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_lorebooks(
      id TEXT PRIMARY KEY,
      scope TEXT NOT NULL DEFAULT 'global',
      global_enabled INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_lore_entries(
      id TEXT PRIMARY KEY,
      lorebook_id TEXT NOT NULL,
      uid INTEGER NOT NULL DEFAULT 0,
      insertion_order INTEGER NOT NULL DEFAULT 100,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_presets(
      id TEXT PRIMARY KEY,
      builtin INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_regex_scripts(
      id TEXT PRIMARY KEY,
      character_id TEXT NOT NULL DEFAULT '',
      sort_index INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_groups(
      id TEXT PRIMARY KEY,
      updated_at INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_chats(
      id TEXT PRIMARY KEY,
      character_id TEXT NOT NULL DEFAULT '',
      group_id TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_messages(
      id TEXT PRIMARY KEY,
      chat_id TEXT NOT NULL,
      seq INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    '''CREATE TABLE IF NOT EXISTS st_quick_replies(
      id TEXT PRIMARY KEY,
      sort_index INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    'CREATE INDEX IF NOT EXISTS idx_st_lore_entries_book ON st_lore_entries(lorebook_id)',
    'CREATE INDEX IF NOT EXISTS idx_st_regex_char ON st_regex_scripts(character_id)',
    'CREATE INDEX IF NOT EXISTS idx_st_chats_char ON st_chats(character_id)',
    'CREATE INDEX IF NOT EXISTS idx_st_chats_group ON st_chats(group_id)',
    'CREATE INDEX IF NOT EXISTS idx_st_messages_chat ON st_messages(chat_id, seq)',
  ];

  static const List<String> _schemaV4 = [
    '''CREATE TABLE IF NOT EXISTS book_chat_messages(
      id TEXT PRIMARY KEY,
      book_id TEXT NOT NULL,
      seq INTEGER NOT NULL DEFAULT 0,
      body TEXT NOT NULL
    )''',
    'CREATE INDEX IF NOT EXISTS idx_book_chat_book ON book_chat_messages(book_id, seq)',
  ];

  Future<bool> _tryCreateFts() async {
    try {
      await _db.execute(
        'CREATE VIRTUAL TABLE IF NOT EXISTS chapters_fts USING fts5('
        'chapter_id UNINDEXED, title, content, tokenize="trigram")',
      );
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> init() async {}

  @override
  Future<void> close() => _db.close();

  // ---------------------------------------------------------------- books

  @override
  Future<List<Book>> books() async {
    final rows = await _db.query(
      'books',
      orderBy: 'pinned DESC, updated_at DESC',
    );
    return rows.map(_bookOf).toList();
  }

  @override
  Future<Book?> book(String id) async {
    final rows = await _db.query('books', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _bookOf(rows.first);
  }

  @override
  Future<void> saveBook(Book book) async {
    await _db.insert(
      'books',
      _bookRow(book),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteBook(String id) async {
    final batch = _db.batch();
    batch.delete('books', where: 'id = ?', whereArgs: [id]);
    batch.delete('volumes', where: 'book_id = ?', whereArgs: [id]);
    batch.delete('lore_cards', where: 'book_id = ?', whereArgs: [id]);
    batch.delete('annotations', where: 'book_id = ?', whereArgs: [id]);
    final chapters = await _db.query(
      'chapters',
      columns: ['id'],
      where: 'book_id = ?',
      whereArgs: [id],
    );
    for (final row in chapters) {
      final chapterId = '${row['id']}';
      batch.delete(
        'snapshots',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
      );
      if (_fts) {
        batch.rawDelete('DELETE FROM chapters_fts WHERE chapter_id = ?', [
          chapterId,
        ]);
      }
    }
    batch.delete('chapters', where: 'book_id = ?', whereArgs: [id]);
    batch.delete('book_chat_messages', where: 'book_id = ?', whereArgs: [id]);
    await batch.commit(noResult: true);
  }

  // -------------------------------------------------------------- volumes

  @override
  Future<List<Volume>> volumes(String bookId) async {
    final rows = await _db.query(
      'volumes',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'sort_index ASC',
    );
    return rows.map(_volumeOf).toList();
  }

  @override
  Future<void> saveVolume(Volume volume) async {
    await _db.insert('volumes', {
      'id': volume.id,
      'book_id': volume.bookId,
      'title': volume.title,
      'sort_index': volume.sortIndex,
      'note': volume.note,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteVolume(String id) async {
    final chapters = await _db.query(
      'chapters',
      columns: ['id'],
      where: 'volume_id = ?',
      whereArgs: [id],
    );
    final batch = _db.batch();
    for (final row in chapters) {
      final chapterId = '${row['id']}';
      batch.delete(
        'snapshots',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
      );
      batch.delete(
        'annotations',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
      );
      if (_fts) {
        batch.rawDelete('DELETE FROM chapters_fts WHERE chapter_id = ?', [
          chapterId,
        ]);
      }
    }
    batch.delete('chapters', where: 'volume_id = ?', whereArgs: [id]);
    batch.delete('volumes', where: 'id = ?', whereArgs: [id]);
    await batch.commit(noResult: true);
  }

  // ------------------------------------------------------------- chapters

  @override
  Future<List<Chapter>> chapters(String bookId) async {
    final rows = await _db.query(
      'chapters',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'sort_index ASC',
    );
    return rows.map(_chapterOf).toList();
  }

  @override
  Future<Chapter?> chapter(String id) async {
    final rows = await _db.query('chapters', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _chapterOf(rows.first);
  }

  @override
  Future<void> saveChapter(Chapter chapter) async {
    await _db.insert(
      'chapters',
      _chapterRow(chapter),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (_fts) {
      await _db.rawDelete('DELETE FROM chapters_fts WHERE chapter_id = ?', [
        chapter.id,
      ]);
      await _db.rawInsert(
        'INSERT INTO chapters_fts(chapter_id, title, content) VALUES (?, ?, ?)',
        [chapter.id, chapter.title, chapter.content],
      );
    }
  }

  @override
  Future<void> deleteChapter(String id) async {
    final batch = _db.batch();
    batch.delete('chapters', where: 'id = ?', whereArgs: [id]);
    batch.delete('snapshots', where: 'chapter_id = ?', whereArgs: [id]);
    batch.delete('annotations', where: 'chapter_id = ?', whereArgs: [id]);
    if (_fts) {
      batch.rawDelete('DELETE FROM chapters_fts WHERE chapter_id = ?', [id]);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<List<Chapter>> searchChapters(String bookId, String query) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    // trigram 至少要三个字符才能命中，短查询直接 LIKE。
    if (_fts && q.length >= 3) {
      try {
        final rows = await _db.rawQuery(
          'SELECT c.* FROM chapters_fts f JOIN chapters c ON c.id = f.chapter_id '
          'WHERE chapters_fts MATCH ? AND c.book_id = ? ORDER BY c.sort_index ASC',
          [_ftsQuery(q), bookId],
        );
        return rows.map(_chapterOf).toList();
      } on Object {
        // 查询语法被用户输入带坏：退回 LIKE。
      }
    }
    final escaped = q.replaceAll('%', r'\%').replaceAll('_', r'\_');
    final rows = await _db.query(
      'chapters',
      where:
          "book_id = ? AND (title LIKE ? ESCAPE '\\' OR content LIKE ? ESCAPE '\\')",
      whereArgs: [bookId, '%$escaped%', '%$escaped%'],
      orderBy: 'sort_index ASC',
    );
    return rows.map(_chapterOf).toList();
  }

  String _ftsQuery(String raw) => '"${raw.replaceAll('"', '""')}"';

  // ------------------------------------------------------------ snapshots

  @override
  Future<List<ChapterSnapshot>> snapshots(String chapterId) async {
    final rows = await _db.query(
      'snapshots',
      where: 'chapter_id = ?',
      whereArgs: [chapterId],
      orderBy: 'created_at DESC',
    );
    return [
      for (final row in rows)
        ChapterSnapshot(
          id: '${row['id']}',
          chapterId: '${row['chapter_id']}',
          content: '${row['content']}',
          createdAt: row['created_at'] as int? ?? 0,
          label: '${row['label'] ?? ''}',
          wordCount: row['word_count'] as int? ?? 0,
        ),
    ];
  }

  @override
  Future<void> addSnapshot(ChapterSnapshot snapshot) async {
    await _db.insert('snapshots', {
      'id': snapshot.id,
      'chapter_id': snapshot.chapterId,
      'content': snapshot.content,
      'created_at': snapshot.createdAt,
      'label': snapshot.label,
      'word_count': snapshot.wordCount,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteSnapshot(String id) async {
    await _db.delete('snapshots', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> trimSnapshots(String chapterId, {int keep = 40}) async {
    final rows = await _db.query(
      'snapshots',
      columns: ['id'],
      where: 'chapter_id = ?',
      whereArgs: [chapterId],
      orderBy: 'created_at DESC',
    );
    for (final row in rows.skip(keep)) {
      await _db.delete(
        'snapshots',
        where: 'id = ?',
        whereArgs: ['${row['id']}'],
      );
    }
  }

  // ------------------------------------------------------------------ lore

  @override
  Future<List<LoreCard>> loreCards(String bookId) async {
    final rows = await _db.query(
      'lore_cards',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return [
      for (final row in rows)
        LoreCard(
          id: '${row['id']}',
          bookId: '${row['book_id']}',
          kind: LoreKind.byName('${row['kind']}'),
          name: '${row['name']}',
          keywords: '${row['keywords'] ?? ''}',
          summary: '${row['summary'] ?? ''}',
          detail: '${row['detail'] ?? ''}',
          alwaysOn: (row['always_on'] as int? ?? 0) == 1,
          enabled: (row['enabled'] as int? ?? 1) == 1,
          updatedAt: row['updated_at'] as int? ?? 0,
        ),
    ];
  }

  @override
  Future<void> saveLoreCard(LoreCard card) async {
    await _db.insert('lore_cards', {
      'id': card.id,
      'book_id': card.bookId,
      'kind': card.kind.name,
      'name': card.name,
      'keywords': card.keywords,
      'summary': card.summary,
      'detail': card.detail,
      'always_on': card.alwaysOn ? 1 : 0,
      'enabled': card.enabled ? 1 : 0,
      'updated_at': card.updatedAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteLoreCard(String id) async {
    await _db.delete('lore_cards', where: 'id = ?', whereArgs: [id]);
  }

  // ----------------------------------------------------------- annotations

  @override
  Future<List<Annotation>> annotationsOfChapter(String chapterId) async {
    final rows = await _db.query(
      'annotations',
      where: 'chapter_id = ?',
      whereArgs: [chapterId],
      orderBy: 'paragraph_index ASC, created_at ASC',
    );
    return rows.map(_annotationOf).toList();
  }

  @override
  Future<List<Annotation>> annotationsOfBook(String bookId) async {
    final rows = await _db.query(
      'annotations',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'created_at DESC',
    );
    return rows.map(_annotationOf).toList();
  }

  @override
  Future<void> saveAnnotation(Annotation annotation) async {
    await _db.insert('annotations', {
      'id': annotation.id,
      'book_id': annotation.bookId,
      'chapter_id': annotation.chapterId,
      'kind': annotation.kind.name,
      'body': annotation.body,
      'paragraph_index': annotation.paragraphIndex,
      'char_offset': annotation.charOffset,
      'quote': annotation.quote,
      'resolved': annotation.resolved ? 1 : 0,
      'created_at': annotation.createdAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteAnnotation(String id) async {
    await _db.delete('annotations', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------------- sparks

  @override
  Future<List<Spark>> sparks() async {
    final rows = await _db.query('sparks', orderBy: 'created_at DESC');
    return [
      for (final row in rows)
        Spark(
          id: '${row['id']}',
          text: '${row['text']}',
          tag: '${row['tag'] ?? ''}',
          bookId: '${row['book_id'] ?? ''}',
          archived: (row['archived'] as int? ?? 0) == 1,
          createdAt: row['created_at'] as int? ?? 0,
        ),
    ];
  }

  @override
  Future<void> saveSpark(Spark spark) async {
    await _db.insert('sparks', {
      'id': spark.id,
      'text': spark.text,
      'tag': spark.tag,
      'book_id': spark.bookId,
      'archived': spark.archived ? 1 : 0,
      'created_at': spark.createdAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteSpark(String id) async {
    await _db.delete('sparks', where: 'id = ?', whereArgs: [id]);
  }

  // --------------------------------------------------------------- prompts

  @override
  Future<List<PromptCard>> prompts() async {
    final rows = await _db.query(
      'prompt_cards',
      orderBy: 'builtin DESC, updated_at DESC',
    );
    return [
      for (final row in rows)
        PromptCard(
          id: '${row['id']}',
          title: '${row['title']}',
          body: '${row['body']}',
          kind: PromptKind.byName('${row['kind']}'),
          builtin: (row['builtin'] as int? ?? 0) == 1,
          updatedAt: row['updated_at'] as int? ?? 0,
        ),
    ];
  }

  @override
  Future<void> savePrompt(PromptCard card) async {
    await _db.insert('prompt_cards', {
      'id': card.id,
      'title': card.title,
      'body': card.body,
      'kind': card.kind.name,
      'builtin': card.builtin ? 1 : 0,
      'updated_at': card.updatedAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deletePrompt(String id) async {
    await _db.delete('prompt_cards', where: 'id = ?', whereArgs: [id]);
  }

  // ------------------------------------------------------------- providers

  @override
  Future<List<ProviderConfig>> providers() async {
    final rows = await _db.query('providers', orderBy: 'sort_index ASC');
    return [
      for (final row in rows)
        ProviderConfig.fromJson(
          (jsonDecode('${row['body']}') as Map).cast<String, Object?>(),
        ),
    ];
  }

  @override
  Future<void> saveProvider(ProviderConfig provider) async {
    await _db.insert('providers', {
      'id': provider.id,
      'body': jsonEncode(provider.toJson()),
      'sort_index': provider.sortIndex,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteProvider(String id) async {
    await _db.delete('providers', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------- writing days

  @override
  Future<void> addWritingChars(String day, int delta) async {
    await _db.rawInsert(
      'INSERT INTO writing_days(day, chars) VALUES (?, ?) '
      'ON CONFLICT(day) DO UPDATE SET chars = chars + excluded.chars',
      [day, delta],
    );
  }

  @override
  Future<List<WritingDay>> writingDays({int days = 180}) async {
    final rows = await _db.query(
      'writing_days',
      orderBy: 'day DESC',
      limit: days,
    );
    final list = [
      for (final row in rows)
        WritingDay(day: '${row['day']}', chars: row['chars'] as int? ?? 0),
    ];
    return list.reversed.toList();
  }

  // ---------------------------------------------------------------- 映射

  Book _bookOf(Map<String, Object?> row) => Book(
    id: '${row['id']}',
    title: '${row['title']}',
    author: '${row['author'] ?? ''}',
    synopsis: '${row['synopsis'] ?? ''}',
    genre: '${row['genre'] ?? ''}',
    accentArgb: row['accent_argb'] as int? ?? 0xFF4E9EF5,
    pinned: (row['pinned'] as int? ?? 0) == 1,
    createdAt: row['created_at'] as int? ?? 0,
    updatedAt: row['updated_at'] as int? ?? 0,
    wordCount: row['word_count'] as int? ?? 0,
    dailyGoal: row['daily_goal'] as int? ?? 2000,
    styleNote: '${row['style_note'] ?? ''}',
    povNote: '${row['pov_note'] ?? ''}',
    worldNote: '${row['world_note'] ?? ''}',
    systemPrompt: '${row['system_prompt'] ?? ''}',
    coverPath: '${row['cover_path'] ?? ''}',
  );

  Map<String, Object?> _bookRow(Book book) => {
    'id': book.id,
    'title': book.title,
    'author': book.author,
    'synopsis': book.synopsis,
    'genre': book.genre,
    'accent_argb': book.accentArgb,
    'pinned': book.pinned ? 1 : 0,
    'created_at': book.createdAt,
    'updated_at': book.updatedAt,
    'word_count': book.wordCount,
    'daily_goal': book.dailyGoal,
    'style_note': book.styleNote,
    'pov_note': book.povNote,
    'world_note': book.worldNote,
    'system_prompt': book.systemPrompt,
    'cover_path': book.coverPath,
  };

  Volume _volumeOf(Map<String, Object?> row) => Volume(
    id: '${row['id']}',
    bookId: '${row['book_id']}',
    title: '${row['title']}',
    sortIndex: row['sort_index'] as int? ?? 0,
    note: '${row['note'] ?? ''}',
  );

  Chapter _chapterOf(Map<String, Object?> row) => Chapter(
    id: '${row['id']}',
    bookId: '${row['book_id']}',
    volumeId: '${row['volume_id']}',
    title: '${row['title']}',
    content: '${row['content'] ?? ''}',
    sortIndex: row['sort_index'] as int? ?? 0,
    wordCount: row['word_count'] as int? ?? 0,
    status: row['status'] as int? ?? 0,
    summary: '${row['summary'] ?? ''}',
    outline: '${row['outline'] ?? ''}',
    cursorOffset: (row['cursor_offset'] as int? ?? 0).clamp(
      0,
      '${row['content'] ?? ''}'.length,
    ),
    updatedAt: row['updated_at'] as int? ?? 0,
    createdAt: row['created_at'] as int? ?? 0,
  );

  Map<String, Object?> _chapterRow(Chapter chapter) => {
    'id': chapter.id,
    'book_id': chapter.bookId,
    'volume_id': chapter.volumeId,
    'title': chapter.title,
    'content': chapter.content,
    'sort_index': chapter.sortIndex,
    'word_count': chapter.wordCount,
    'status': chapter.status,
    'summary': chapter.summary,
    'outline': chapter.outline,
    'cursor_offset': chapter.cursorOffset,
    'updated_at': chapter.updatedAt,
    'created_at': chapter.createdAt,
  };

  Annotation _annotationOf(Map<String, Object?> row) => Annotation(
    id: '${row['id']}',
    bookId: '${row['book_id']}',
    chapterId: '${row['chapter_id']}',
    kind: AnnotationKind.byName('${row['kind']}'),
    body: '${row['body'] ?? ''}',
    paragraphIndex: row['paragraph_index'] as int? ?? 0,
    charOffset: row['char_offset'] as int? ?? 0,
    quote: '${row['quote'] ?? ''}',
    resolved: (row['resolved'] as int? ?? 0) == 1,
    createdAt: row['created_at'] as int? ?? 0,
  );

  Map<String, Object?> _decodeObject(String body) {
    try {
      return (jsonDecode(body) as Map).cast<String, Object?>();
    } on Object {
      return const {};
    }
  }

  /// 已弃用：服务商配置改成 JSON 之后不再需要逐键解码，保留给老备份包解析。
  Map<String, Object?> decodeLegacyProvider(String body) => _decodeObject(body);

  // ------------------------------------------------------------- SillyTavern

  @override
  Future<List<StCharacter>> stCharacters() async {
    final rows = await _db.query(
      'st_characters',
      orderBy: 'favorite DESC, updated_at DESC',
    );
    return [for (final r in rows) StCharacter.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<StCharacter?> stCharacter(String id) async {
    final rows = await _db.query(
      'st_characters',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty
        ? null
        : StCharacter.fromJson(_decodeObject('${rows.first['body']}'));
  }

  @override
  Future<void> saveStCharacter(StCharacter character) async {
    await _db.insert('st_characters', {
      'id': character.id,
      'name': character.name,
      'favorite': character.favorite ? 1 : 0,
      'updated_at': character.updatedAt,
      'body': jsonEncode(character.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStCharacter(String id) async {
    final existing = await stCharacter(id);
    final chats = await stChats(characterId: id);
    final batch = _db.batch();
    batch.delete('st_characters', where: 'id = ?', whereArgs: [id]);
    batch.delete('st_regex_scripts', where: 'character_id = ?', whereArgs: [id]);
    if (existing != null && existing.linkedLorebookId.isNotEmpty) {
      batch.delete(
        'st_lorebooks',
        where: 'id = ?',
        whereArgs: [existing.linkedLorebookId],
      );
      batch.delete(
        'st_lore_entries',
        where: 'lorebook_id = ?',
        whereArgs: [existing.linkedLorebookId],
      );
    }
    for (final chat in chats) {
      batch.delete('st_messages', where: 'chat_id = ?', whereArgs: [chat.id]);
      batch.delete('st_chats', where: 'id = ?', whereArgs: [chat.id]);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<List<StPersona>> stPersonas() async {
    final rows = await _db.query(
      'st_personas',
      orderBy: 'is_default DESC, updated_at DESC',
    );
    return [for (final r in rows) StPersona.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<void> saveStPersona(StPersona persona) async {
    await _db.insert('st_personas', {
      'id': persona.id,
      'is_default': persona.isDefault ? 1 : 0,
      'updated_at': persona.updatedAt,
      'body': jsonEncode(persona.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStPersona(String id) async {
    await _db.delete('st_personas', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<StLorebook>> stLorebooks() async {
    final rows = await _db.query('st_lorebooks', orderBy: 'updated_at DESC');
    return [for (final r in rows) StLorebook.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<StLorebook?> stLorebook(String id) async {
    final rows = await _db.query(
      'st_lorebooks',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty
        ? null
        : StLorebook.fromJson(_decodeObject('${rows.first['body']}'));
  }

  @override
  Future<void> saveStLorebook(StLorebook lorebook) async {
    await _db.insert('st_lorebooks', {
      'id': lorebook.id,
      'scope': lorebook.scope.name,
      'global_enabled': lorebook.globalEnabled ? 1 : 0,
      'updated_at': lorebook.updatedAt,
      'body': jsonEncode(lorebook.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStLorebook(String id) async {
    final batch = _db.batch();
    batch.delete('st_lorebooks', where: 'id = ?', whereArgs: [id]);
    batch.delete('st_lore_entries', where: 'lorebook_id = ?', whereArgs: [id]);
    await batch.commit(noResult: true);
  }

  @override
  Future<List<StLoreEntry>> stLoreEntries(String lorebookId) async {
    final rows = await _db.query(
      'st_lore_entries',
      where: 'lorebook_id = ?',
      whereArgs: [lorebookId],
      orderBy: 'insertion_order ASC, uid ASC',
    );
    return [for (final r in rows) StLoreEntry.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<void> saveStLoreEntry(StLoreEntry entry) async {
    await _db.insert('st_lore_entries', {
      'id': entry.id,
      'lorebook_id': entry.lorebookId,
      'uid': entry.uid,
      'insertion_order': entry.insertionOrder,
      'body': jsonEncode(entry.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> saveStLoreEntries(
    String lorebookId,
    List<StLoreEntry> entries,
  ) async {
    final batch = _db.batch();
    batch.delete(
      'st_lore_entries',
      where: 'lorebook_id = ?',
      whereArgs: [lorebookId],
    );
    for (final entry in entries) {
      batch.insert('st_lore_entries', {
        'id': entry.id,
        'lorebook_id': lorebookId,
        'uid': entry.uid,
        'insertion_order': entry.insertionOrder,
        'body': jsonEncode(entry.toJson()),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> deleteStLoreEntry(String id) async {
    await _db.delete('st_lore_entries', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<StPreset>> stPresets() async {
    final rows = await _db.query(
      'st_presets',
      orderBy: 'builtin DESC, updated_at DESC',
    );
    return [for (final r in rows) StPreset.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<void> saveStPreset(StPreset preset) async {
    await _db.insert('st_presets', {
      'id': preset.id,
      'builtin': preset.builtin ? 1 : 0,
      'updated_at': preset.updatedAt,
      'body': jsonEncode(preset.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStPreset(String id) async {
    await _db.delete('st_presets', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<StRegexScript>> stRegexScripts({String? characterId}) async {
    final rows = characterId == null
        ? await _db.query('st_regex_scripts', orderBy: 'sort_index ASC')
        : await _db.query(
            'st_regex_scripts',
            where: 'character_id = ?',
            whereArgs: [characterId],
            orderBy: 'sort_index ASC',
          );
    return [
      for (final r in rows) StRegexScript.fromJson(_decodeObject('${r['body']}')),
    ];
  }

  @override
  Future<void> saveStRegexScript(StRegexScript script) async {
    await _db.insert('st_regex_scripts', {
      'id': script.id,
      'character_id': script.characterId,
      'sort_index': script.sortIndex,
      'body': jsonEncode(script.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStRegexScript(String id) async {
    await _db.delete('st_regex_scripts', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<StGroup>> stGroups() async {
    final rows = await _db.query('st_groups', orderBy: 'updated_at DESC');
    return [for (final r in rows) StGroup.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<StGroup?> stGroup(String id) async {
    final rows = await _db.query('st_groups', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty
        ? null
        : StGroup.fromJson(_decodeObject('${rows.first['body']}'));
  }

  @override
  Future<void> saveStGroup(StGroup group) async {
    await _db.insert('st_groups', {
      'id': group.id,
      'updated_at': group.updatedAt,
      'body': jsonEncode(group.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStGroup(String id) async {
    final chats = await stChats(groupId: id);
    final batch = _db.batch();
    batch.delete('st_groups', where: 'id = ?', whereArgs: [id]);
    for (final chat in chats) {
      batch.delete('st_messages', where: 'chat_id = ?', whereArgs: [chat.id]);
      batch.delete('st_chats', where: 'id = ?', whereArgs: [chat.id]);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<List<StChat>> stChats({String? characterId, String? groupId}) async {
    final whereParts = <String>[];
    final args = <Object?>[];
    if (characterId != null) {
      whereParts.add('character_id = ?');
      args.add(characterId);
    }
    if (groupId != null) {
      whereParts.add('group_id = ?');
      args.add(groupId);
    }
    final rows = await _db.query(
      'st_chats',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'updated_at DESC',
    );
    return [for (final r in rows) StChat.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<StChat?> stChat(String id) async {
    final rows = await _db.query('st_chats', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty
        ? null
        : StChat.fromJson(_decodeObject('${rows.first['body']}'));
  }

  @override
  Future<void> saveStChat(StChat chat) async {
    await _db.insert('st_chats', {
      'id': chat.id,
      'character_id': chat.characterId,
      'group_id': chat.groupId,
      'updated_at': chat.updatedAt,
      'body': jsonEncode(chat.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStChat(String id) async {
    final batch = _db.batch();
    batch.delete('st_messages', where: 'chat_id = ?', whereArgs: [id]);
    batch.delete('st_chats', where: 'id = ?', whereArgs: [id]);
    await batch.commit(noResult: true);
  }

  @override
  Future<List<StMessage>> stMessages(String chatId) async {
    final rows = await _db.query(
      'st_messages',
      where: 'chat_id = ?',
      whereArgs: [chatId],
      orderBy: 'seq ASC',
    );
    return [for (final r in rows) StMessage.fromJson(_decodeObject('${r['body']}'))];
  }

  @override
  Future<void> saveStMessage(StMessage message) async {
    await _db.insert('st_messages', {
      'id': message.id,
      'chat_id': message.chatId,
      'seq': message.seq,
      'body': jsonEncode(message.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStMessage(String id) async {
    await _db.delete('st_messages', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> deleteStMessagesFromSeq(String chatId, int fromSeq) async {
    await _db.delete(
      'st_messages',
      where: 'chat_id = ? AND seq >= ?',
      whereArgs: [chatId, fromSeq],
    );
  }

  @override
  Future<List<StQuickReply>> stQuickReplies() async {
    final rows = await _db.query('st_quick_replies', orderBy: 'sort_index ASC');
    return [
      for (final r in rows) StQuickReply.fromJson(_decodeObject('${r['body']}')),
    ];
  }

  @override
  Future<void> saveStQuickReply(StQuickReply reply) async {
    await _db.insert('st_quick_replies', {
      'id': reply.id,
      'sort_index': reply.sortIndex,
      'body': jsonEncode(reply.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteStQuickReply(String id) async {
    await _db.delete('st_quick_replies', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<BookChatMessage>> bookChatMessages(String bookId) async {
    final rows = await _db.query(
      'book_chat_messages',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'seq ASC',
    );
    return [
      for (final r in rows)
        BookChatMessage.fromJson(_decodeObject('${r['body']}')),
    ];
  }

  @override
  Future<void> saveBookChatMessage(BookChatMessage message) async {
    await _db.insert('book_chat_messages', {
      'id': message.id,
      'book_id': message.bookId,
      'seq': message.seq,
      'body': jsonEncode(message.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteBookChatMessage(String id) async {
    await _db.delete('book_chat_messages', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> deleteBookChatMessagesFromSeq(String bookId, int fromSeq) async {
    await _db.delete(
      'book_chat_messages',
      where: 'book_id = ? AND seq >= ?',
      whereArgs: [bookId, fromSeq],
    );
  }

  @override
  Future<void> clearBookChat(String bookId) async {
    await _db.delete(
      'book_chat_messages',
      where: 'book_id = ?',
      whereArgs: [bookId],
    );
  }
}
