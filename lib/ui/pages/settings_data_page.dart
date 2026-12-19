import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/book_export.dart';
import '../../core/novel_format.dart';
import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/provider_vault.dart';
import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/store.dart';
import '../../data/tavern_repo.dart';
import '../chrome.dart';
import '../theme.dart';
import '../widgets/book_export_sheet.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 数据与备份：TXT / Markdown 分章导入、整书导出、全量 ZIP 备份与恢复。
class SettingsDataPage extends StatefulWidget {
  const SettingsDataPage({super.key});

  @override
  State<SettingsDataPage> createState() => _SettingsDataPageState();
}

class _SettingsDataPageState extends State<SettingsDataPage> {
  bool _busy = false;

  Future<void> _importText() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['txt', 'md', 'markdown'],
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null || !mounted) return;
    final repo = context.read<BookRepo>();
    final settings = context.read<FotextSettings>();
    setState(() => _busy = true);
    try {
      // 有些 ROM 的 SAF provider 不给 bytes，只给路径：两条路都试一遍，
      // 都拿不到才是真的读不了文件，这时候要明确说出来而不是静默返回。
      var bytes = file.bytes;
      if (bytes == null && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null) {
        if (mounted) {
          showFrostedToast(
            context,
            '读不到这个文件的内容，换一个目录里的文件再试',
            level: BannerLevel.error,
          );
        }
        return;
      }
      final raw = utf8.decode(bytes, allowMalformed: true);
      final parsed = parseNovelText(raw, fileName: file.name);
      final book = await repo.createBook(
        title: parsed.title,
        dailyGoal: settings.defaultDailyGoal,
        synopsis: '从 ${file.name} 导入，共 ${parsed.chapters.length} 章。',
        // 导入进来的章节自带编号，别再塞一个空的第一章。
        withFirstChapter: false,
      );
      final workspace = await repo.workspace(book.id);
      final volume = workspace?.volumes.first;
      if (volume == null) {
        if (mounted) {
          showFrostedToast(context, '建书成功但没建出分卷', level: BannerLevel.error);
        }
        return;
      }
      var index = 0;
      for (final chapter in parsed.chapters) {
        await repo.createChapter(
          bookId: book.id,
          volumeId: volume.id,
          title: chapter.title,
          content: chapter.content,
          sortIndex: index++,
        );
      }
      await repo.recomputeBookWords(book.id);
      if (!mounted) return;
      // 书架是 IndexedStack 保活的，不会自己回读：导完得敲一下让它重新拉列表。
      context.read<ChromeController>().requestShelfRefresh();
      showFrostedToast(
        context,
        '已导入《${parsed.title}》，${parsed.chapters.length} 章 · ${parsed.totalWords} 字',
      );
    } on Object catch (error) {
      if (mounted) {
        showFrostedToast(context, cleanError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export({
    BookExportFormat format = BookExportFormat.txt,
  }) async {
    final repo = context.read<BookRepo>();
    final books = await repo.books();
    if (!mounted) return;
    if (books.isEmpty) {
      showFrostedToast(context, '书架还是空的');
      return;
    }
    final String? picked;
    if (books.length == 1) {
      picked = books.first.id;
    } else {
      picked = await showFrostedChoices<String>(
        context,
        title: '选择要导出的书籍',
        choices: [
          for (final book in books)
            FrostedChoice(
              value: book.id,
              label: book.title,
              subtitle: '${formatCount(book.wordCount)} 字',
            ),
        ],
      );
    }
    if (picked == null || !mounted) return;
    final workspace = await repo.workspace(picked);
    if (!mounted || workspace == null) return;
    await showBookExportSheet(
      context,
      workspace: workspace,
      initialFormat: format,
    );
  }

  Future<void> _backup() async {
    setState(() => _busy = true);
    try {
      final repo = context.read<BookRepo>();
      final store = context.read<FotextStore>();
      final vault = context.read<ProviderVault>();
      final tavernRepo = context.read<TavernRepo>();
      final books = await repo.books();
      final payload = <String, Object?>{'version': 2, 'books': <Object?>[]};
      final bookList = payload['books']! as List<Object?>;
      for (final book in books) {
        final workspace = await repo.workspace(book.id);
        if (workspace == null) continue;
        bookList.add({
          'book': _bookJson(book),
          'volumes': [
            for (final volume in workspace.volumes)
              {
                'id': volume.id,
                'title': volume.title,
                'sortIndex': volume.sortIndex,
                'note': volume.note,
              },
          ],
          'chapters': [
            for (final chapter in workspace.chapters)
              {
                'id': chapter.id,
                'volumeId': chapter.volumeId,
                'title': chapter.title,
                'content': chapter.content,
                'sortIndex': chapter.sortIndex,
                'status': chapter.status,
                'summary': chapter.summary,
                'outline': chapter.outline,
                'wordCount': chapter.wordCount,
                'updatedAt': chapter.updatedAt,
              },
          ],
          'lore': [
            for (final card in await repo.loreCards(book.id))
              {
                'kind': card.kind.name,
                'name': card.name,
                'keywords': card.keywords,
                'summary': card.summary,
                'detail': card.detail,
                'alwaysOn': card.alwaysOn,
                'enabled': card.enabled,
              },
          ],
          'annotations': [
            for (final note in await repo.annotationsOfBook(book.id))
              {
                'chapterId': note.chapterId,
                'kind': note.kind.name,
                'body': note.body,
                'paragraphIndex': note.paragraphIndex,
                'quote': note.quote,
                'resolved': note.resolved,
              },
          ],
        });
      }
      payload['sparks'] = [
        for (final spark in await repo.sparks())
          {
            'text': spark.text,
            'tag': spark.tag,
            'bookId': spark.bookId,
            'createdAt': spark.createdAt,
          },
      ];
      payload['prompts'] = [
        for (final card in await repo.prompts())
          {
            'title': card.title,
            'body': card.body,
            'kind': card.kind.name,
            'builtin': card.builtin,
          },
      ];
      payload['providers'] = [
        for (final provider in vault.providers)
          if (provider.isConfigured) provider.toJson(),
      ];
      payload['writingDays'] = [
        for (final day in await store.writingDays(days: 400))
          {'day': day.day, 'chars': day.chars},
      ];

      // v2：酒馆全套数据（角色卡 / 人设 / 世界书 / 预设 / 正则 / 群聊 / 对话 / 楼层 / 快捷回复）
      final stLorebooks = await store.stLorebooks();
      final stLoreEntries = <Map<String, Object?>>[];
      for (final lb in stLorebooks) {
        for (final entry in await store.stLoreEntries(lb.id)) {
          stLoreEntries.add(entry.toJson());
        }
      }
      final stChats = await store.stChats();
      final stMessages = <Map<String, Object?>>[];
      for (final chat in stChats) {
        for (final msg in await store.stMessages(chat.id)) {
          stMessages.add(msg.toJson());
        }
      }
      payload['tavern'] = <String, Object?>{
        'characters': [for (final c in await store.stCharacters()) c.toJson()],
        'personas': [for (final ps in await store.stPersonas()) ps.toJson()],
        'lorebooks': [for (final lb in stLorebooks) lb.toJson()],
        'loreEntries': stLoreEntries,
        'presets': [for (final pr in await store.stPresets()) pr.toJson()],
        'regexScripts': [
          for (final rx in await store.stRegexScripts()) rx.toJson(),
        ],
        'groups': [for (final g in await store.stGroups()) g.toJson()],
        'chats': [for (final ch in stChats) ch.toJson()],
        'messages': stMessages,
        'quickReplies': [
          for (final qr in await store.stQuickReplies()) qr.toJson(),
        ],
      };

      final json = const JsonEncoder.withIndent('  ').convert(payload);
      final jsonBytes = utf8.encode(json);
      final archive = Archive()
        ..addFile(ArchiveFile('fotext-backup.json', jsonBytes.length, jsonBytes));

      // 把本地书籍封面目录一并打包进 ZIP。
      final coversDir = await repo.coverAssetsRoot();
      if (coversDir != null && coversDir.existsSync()) {
        for (final entity in coversDir.listSync(recursive: true)) {
          if (entity is! File) continue;
          final rel = p
              .relative(entity.path, from: coversDir.path)
              .replaceAll('\\', '/');
          final fileBytes = await entity.readAsBytes();
          archive.addFile(
            ArchiveFile('book_covers/$rel', fileBytes.length, fileBytes),
          );
        }
      }

      // 把本地 tavern_assets 图片目录一并打包进 ZIP。
      final assetsDir = await tavernRepo.assetsRoot();
      if (assetsDir != null && assetsDir.existsSync()) {
        for (final entity in assetsDir.listSync(recursive: true)) {
          if (entity is! File) continue;
          final rel = p
              .relative(entity.path, from: assetsDir.path)
              .replaceAll('\\', '/');
          final fileBytes = await entity.readAsBytes();
          archive.addFile(
            ArchiveFile('tavern_assets/$rel', fileBytes.length, fileBytes),
          );
        }
      }
      final zipped = ZipEncoder().encode(archive);
      final name = 'fotext-backup-${dayKey(DateTime.now())}.zip';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '保存备份包',
        fileName: name,
        bytes: Uint8List.fromList(zipped),
      );
      if (!mounted) return;
      if (path != null) {
        context.read<FotextSettings>().markBackupNow(
          DateTime.now().millisecondsSinceEpoch,
        );
      }
      showFrostedToast(context, path == null ? '已取消备份' : '已备份：$path');
    } on Object catch (error) {
      if (mounted) {
        showFrostedToast(context, cleanError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
      withData: true,
    );
    final bytes = picked?.files.firstOrNull?.bytes;
    if (bytes == null || !mounted) return;
    final ok = await showFrostedConfirm(
      context,
      title: '从备份包恢复？',
      message: '同名作品会作为新的一本追加进来，不会覆盖现有书稿。',
      confirmText: '恢复',
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final file = archive.files.firstWhere(
        (f) => f.name == 'fotext-backup.json',
        orElse: () => archive.files.first,
      );
      final raw = utf8.decode(file.content as List<int>, allowMalformed: true);
      final payload = jsonDecode(raw) as Map<String, Object?>;
      final repo = context.read<BookRepo>();
      final store = context.read<FotextStore>();
      final tavernRepo = context.read<TavernRepo>();
      final coversDir = await repo.coverAssetsRoot();
      final coverBytesByRel = <String, Uint8List>{};
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        if (!name.startsWith('book_covers/')) continue;
        final rel = name.substring('book_covers/'.length);
        if (rel.isEmpty || rel.contains('..')) continue;
        coverBytesByRel[rel] = Uint8List.fromList(entry.content as List<int>);
      }
      final books = (payload['books'] as List?) ?? const [];
      var restored = 0;
      for (final entry in books) {
        final map = (entry as Map).cast<String, Object?>();
        final bookMap = (map['book'] as Map).cast<String, Object?>();
        final created = await repo.createBook(
          title: '${bookMap['title'] ?? '未命名'}',
          synopsis: '${bookMap['synopsis'] ?? ''}',
          accentArgb: (bookMap['accentArgb'] as num?)?.toInt(),
          styleNote: '${bookMap['styleNote'] ?? ''}',
          povNote: '${bookMap['povNote'] ?? ''}',
          worldNote: '${bookMap['worldNote'] ?? ''}',
        );
        final bookSys = '${bookMap['systemPrompt'] ?? ''}';
        var restoredCoverPath = '';
        final rawCoverPath = '${bookMap['coverPath'] ?? ''}'.replaceAll('\\', '/');
        if (rawCoverPath.isNotEmpty && coversDir != null) {
          final idx = rawCoverPath.indexOf('book_covers/');
          final rel = idx >= 0
              ? rawCoverPath.substring(idx + 'book_covers/'.length)
              : p.basename(rawCoverPath);
          final coverBytes = coverBytesByRel[rel];
          if (coverBytes != null && coverBytes.isNotEmpty) {
            final ext = rel.contains('.') ? rel.split('.').last : 'png';
            restoredCoverPath = await repo.saveCoverBytes(
              created.id,
              coverBytes,
              ext: ext,
            );
          }
        }
        if (bookSys.isNotEmpty || restoredCoverPath.isNotEmpty) {
          await repo.saveBook(
            created.copyWith(
              systemPrompt: bookSys.isNotEmpty ? bookSys : null,
              coverPath: restoredCoverPath.isNotEmpty ? restoredCoverPath : null,
            ),
          );
        }
        final workspace = await repo.workspace(created.id);
        final baseVolume = workspace?.volumes.first;
        if (baseVolume == null) continue;
        final chapters = (map['chapters'] as List?) ?? const [];
        var index = 0;
        for (final chapterEntry in chapters) {
          final chapter = (chapterEntry as Map).cast<String, Object?>();
          final saved = await repo.createChapter(
            bookId: created.id,
            volumeId: baseVolume.id,
            title: '${chapter['title'] ?? '未命名'}',
            content: '${chapter['content'] ?? ''}',
            sortIndex: index++,
          );
          final summary = '${chapter['summary'] ?? ''}';
          final outline = '${chapter['outline'] ?? ''}';
          if (summary.isNotEmpty || outline.isNotEmpty) {
            await store.saveChapter(
              saved.copyWith(summary: summary, outline: outline),
            );
          }
        }
        final lore = (map['lore'] as List?) ?? const [];
        for (final cardEntry in lore) {
          final card = (cardEntry as Map).cast<String, Object?>();
          await store.saveLoreCard(
            LoreCard(
              id: newId('lore'),
              bookId: created.id,
              kind: LoreKind.byName('${card['kind']}'),
              name: '${card['name']}',
              keywords: '${card['keywords'] ?? ''}',
              summary: '${card['summary'] ?? ''}',
              detail: '${card['detail'] ?? ''}',
              alwaysOn: card['alwaysOn'] == true,
              enabled: card['enabled'] != false,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
        await repo.recomputeBookWords(created.id);
        restored++;
      }
      for (final sparkEntry in (payload['sparks'] as List?) ?? const []) {
        final map = (sparkEntry as Map).cast<String, Object?>();
        await store.saveSpark(
          Spark(
            id: newId('spark'),
            text: '${map['text'] ?? ''}',
            tag: '${map['tag'] ?? ''}',
            createdAt:
                (map['createdAt'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
      // v2：恢复本地 tavern_assets 图片与酒馆全表数据（v1 备份无 tavern 字段自动跳过）。
      final assetsDir = await tavernRepo.assetsRoot();
      if (assetsDir != null) {
        for (final entry in archive.files) {
          if (!entry.isFile) continue;
          final name = entry.name.replaceAll('\\', '/');
          if (!name.startsWith('tavern_assets/')) continue;
          final rel = name.substring('tavern_assets/'.length);
          if (rel.isEmpty || rel.contains('..')) continue;
          final outFile = File(p.join(assetsDir.path, rel));
          outFile.parent.createSync(recursive: true);
          await outFile.writeAsBytes(
            Uint8List.fromList(entry.content as List<int>),
            flush: true,
          );
        }
      }
      var restoredChars = 0;
      final tavern = payload['tavern'];
      if (tavern is Map) {
        final tMap = tavern.cast<String, Object?>();
        String remapAsset(String rawPath) {
          if (rawPath.isEmpty || assetsDir == null) return rawPath;
          final normalized = rawPath.replaceAll('\\', '/');
          final idx = normalized.indexOf('tavern_assets/');
          if (idx < 0) return rawPath;
          final rel = normalized.substring(idx + 'tavern_assets/'.length);
          return p.join(assetsDir.path, rel);
        }

        for (final item in (tMap['lorebooks'] as List?) ?? const []) {
          if (item is Map) {
            await store.saveStLorebook(
              StLorebook.fromJson(item.cast<String, Object?>()),
            );
          }
        }
        for (final item in (tMap['loreEntries'] as List?) ?? const []) {
          if (item is Map) {
            await store.saveStLoreEntry(
              StLoreEntry.fromJson(item.cast<String, Object?>()),
            );
          }
        }
        for (final item in (tMap['personas'] as List?) ?? const []) {
          if (item is Map) {
            final ps = StPersona.fromJson(item.cast<String, Object?>());
            await store.saveStPersona(
              ps.copyWith(avatarPath: remapAsset(ps.avatarPath)),
            );
          }
        }
        for (final item in (tMap['presets'] as List?) ?? const []) {
          if (item is Map) {
            await store.saveStPreset(
              StPreset.fromJson(item.cast<String, Object?>()),
            );
          }
        }
        for (final item in (tMap['regexScripts'] as List?) ?? const []) {
          if (item is Map) {
            await store.saveStRegexScript(
              StRegexScript.fromJson(item.cast<String, Object?>()),
            );
          }
        }
        for (final item in (tMap['characters'] as List?) ?? const []) {
          if (item is Map) {
            final c = StCharacter.fromJson(item.cast<String, Object?>());
            await store.saveStCharacter(
              c.copyWith(
                avatarPath: remapAsset(c.avatarPath),
                expressions: {
                  for (final e in c.expressions.entries)
                    e.key: remapAsset(e.value),
                },
              ),
            );
            restoredChars++;
          }
        }
        for (final item in (tMap['groups'] as List?) ?? const []) {
          if (item is Map) {
            final g = StGroup.fromJson(item.cast<String, Object?>());
            await store.saveStGroup(
              g.copyWith(avatarPath: remapAsset(g.avatarPath)),
            );
          }
        }
        for (final item in (tMap['chats'] as List?) ?? const []) {
          if (item is Map) {
            final ch = StChat.fromJson(item.cast<String, Object?>());
            await store.saveStChat(
              ch.copyWith(backgroundPath: remapAsset(ch.backgroundPath)),
            );
          }
        }
        for (final item in (tMap['messages'] as List?) ?? const []) {
          if (item is Map) {
            await store.saveStMessage(
              StMessage.fromJson(item.cast<String, Object?>()),
            );
          }
        }
        for (final item in (tMap['quickReplies'] as List?) ?? const []) {
          if (item is Map) {
            await store.saveStQuickReply(
              StQuickReply.fromJson(item.cast<String, Object?>()),
            );
          }
        }
      }
      if (!mounted) return;
      context.read<ChromeController>()
        ..requestShelfRefresh()
        ..requestTavernRefresh();
      showFrostedToast(
        context,
        restoredChars > 0
            ? '已恢复 $restored 本作品与 $restoredChars 张酒馆角色卡'
            : '已恢复 $restored 本作品',
      );
    } on Object catch (error) {
      if (mounted) {
        showFrostedToast(context, cleanError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, Object?> _bookJson(Book book) => {
    'title': book.title,
    'author': book.author,
    'synopsis': book.synopsis,
    'genre': book.genre,
    'styleNote': book.styleNote,
    'povNote': book.povNote,
    'worldNote': book.worldNote,
    'systemPrompt': book.systemPrompt,
    'dailyGoal': book.dailyGoal,
    'wordCount': book.wordCount,
    'accentArgb': book.accentArgb,
    'coverPath': book.coverPath,
  };

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    return FrostedPage(
      title: '数据与备份',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        children: [
          const FrostedSectionTitle('导入'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                leading: const GlyphIcon(FrostedGlyphs.download, size: 19),
                title: const Text('从 TXT / Markdown 导入'),
                subtitle: const Text('自动识别「第X章」「# 标题」「Chapter N」等分章写法'),
                trailing: _busy
                    ? const ActivityIndicator(size: 16)
                    : const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: _busy ? null : _importText,
              ),
              FrostedListRow(
                leading: const GlyphIcon(FotextGlyphs.history, size: 19),
                title: const Text('从备份包恢复'),
                subtitle: const Text('选一个 Fotext 的 .zip 备份包，作品会作为新书追加'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: _busy ? null : _restore,
              ),
            ],
          ),
          const FrostedSectionTitle('导出'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                title: const Text('分章 Markdown'),
                subtitle: const Text('卷标题 #、章标题 ##，支持按卷导出与复制全文'),
                trailing: const GlyphIcon(FrostedGlyphs.share, size: 17),
                onPressed: _busy
                    ? null
                    : () => _export(format: BookExportFormat.markdown),
              ),
              FrostedListRow(
                title: const Text('合集 TXT'),
                subtitle: const Text('卷名居中、章节顺排，可选书名简介与首行缩进'),
                trailing: const GlyphIcon(FrostedGlyphs.share, size: 17),
                onPressed: _busy
                    ? null
                    : () => _export(format: BookExportFormat.txt),
              ),
              FrostedListRow(
                title: const Text('分章打包 ZIP'),
                subtitle: const Text('按分卷目录拆成每章独立 TXT / Markdown 文件'),
                trailing: const GlyphIcon(FrostedGlyphs.share, size: 17),
                onPressed: _busy
                    ? null
                    : () => _export(format: BookExportFormat.splitMarkdownZip),
              ),
              FrostedListRow(
                title: const Text('全量 ZIP 备份'),
                subtitle: Text(
                  settings.lastBackupAt > 0
                      ? '上次备份：${formatDayTime(settings.lastBackupAt)} · 含书稿、酒馆角色/存档与服务商配置'
                      : '含书稿、设定卡、酒馆角色卡/世界书/预设/存档与服务商配置',
                ),
                trailing: const GlyphIcon(FrostedGlyphs.download, size: 17),
                onPressed: _busy ? null : _backup,
              ),
            ],
          ),
          ListenableBuilder(
            listenable: settings.drafts,
            builder: (context, _) {
              final count = settings.drafts.count;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const FrostedSectionTitle('本地草稿'),
                  FrostedSettingsGroup(
                    children: [
                      FrostedListRow(
                        title: const Text('清空暂存的输入草稿'),
                        subtitle: Text(
                          count == 0
                              ? '当前没有未提交的文本框草稿'
                              : '当前暂存 $count 条未提交草稿（不影响已保存的书稿与设定）',
                        ),
                        trailing: const GlyphIcon(
                          FrostedGlyphs.delete,
                          size: 17,
                        ),
                        onPressed: count == 0
                            ? null
                            : () async {
                                final ok = await showFrostedConfirm(
                                  context,
                                  title: '清空 $count 条输入草稿？',
                                  message: '仅删除尚未提交的文本框暂存草稿，不会影响已保存的章节与设定。',
                                  confirmText: '清空',
                                  destructive: true,
                                );
                                if (ok != true || !context.mounted) return;
                                await settings.drafts.clearAll();
                                if (context.mounted) {
                                  showFrostedToast(context, '已清空全部暂存草稿');
                                }
                              },
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          const FrostedSectionTitle('同步'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                title: const Text('WebDAV 同步'),
                subtitle: Text(
                  settings.webdavUrl.isEmpty
                      ? '还没配置；数据层已预留增量同步接口'
                      : settings.webdavUrl,
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => showFrostedToast(
                  context,
                  'WebDAV 增量同步在下一个里程碑接入，先用 ZIP 备份包在手机与平板之间搬',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
