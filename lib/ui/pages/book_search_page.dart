import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 返回 [text] 中所有命中 [query] 的起始字符偏移（不重叠）。
List<int> findAllOccurrences(
  String text,
  String query, {
  bool caseSensitive = false,
}) {
  if (text.isEmpty || query.isEmpty) return const <int>[];
  final haystack = caseSensitive ? text : text.toLowerCase();
  final needle = caseSensitive ? query : query.toLowerCase();
  final hits = <int>[];
  var from = 0;
  while (from <= haystack.length - needle.length) {
    final idx = haystack.indexOf(needle, from);
    if (idx < 0) break;
    hits.add(idx);
    from = idx + needle.length;
  }
  return hits;
}

/// 全书搜索的选中结果。
class BookSearchHit {
  const BookSearchHit({
    required this.chapter,
    required this.offset,
    required this.query,
  });

  final Chapter chapter;
  final int offset;
  final String query;
}

class _ChapterMatch {
  const _ChapterMatch({
    required this.chapter,
    required this.volumeTitle,
    required this.count,
    required this.firstOffset,
    required this.snippet,
    required this.snippetMatchStart,
  });

  final Chapter chapter;
  final String volumeTitle;
  final int count;
  final int firstOffset;
  final String snippet;
  final int snippetMatchStart;
}

/// 全书搜索页：复用 [FotextStore.searchChapters]（FTS5 trigram + LIKE 兜底），
/// 展示每章命中次数与高亮片段，轻点直达对应章节与命中位置。
class BookSearchPage extends StatefulWidget {
  const BookSearchPage({super.key, required this.workspace});

  final BookWorkspace workspace;

  @override
  State<BookSearchPage> createState() => _BookSearchPageState();
}

class _BookSearchPageState extends State<BookSearchPage> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<_ChapterMatch> _results = const [];
  bool _searching = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query
      ..removeListener(_onQueryChanged)
      ..dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    final q = _query.text.trim();
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(
      const Duration(milliseconds: 180),
      () => unawaited(_runSearch(q)),
    );
  }

  Future<void> _runSearch(String q) async {
    final token = ++_seq;
    setState(() => _searching = true);
    final store = context.read<FotextStore>();
    final matched = await store.searchChapters(widget.workspace.book.id, q);
    if (!mounted || token != _seq) return;
    final volumeNames = <String, String>{
      for (final v in widget.workspace.volumes) v.id: v.title,
    };
    final items = <_ChapterMatch>[];
    for (final ch in matched) {
      final bodyHits = findAllOccurrences(ch.content, q);
      final titleHits = findAllOccurrences(ch.title, q);
      final total = bodyHits.length + titleHits.length;
      if (total == 0) continue;
      final first = bodyHits.isEmpty ? 0 : bodyHits.first;
      final snippetData = bodyHits.isEmpty
          ? (snippet: ch.title, start: titleHits.first)
          : _buildSnippet(ch.content, first, q.length);
      items.add(
        _ChapterMatch(
          chapter: ch,
          volumeTitle: volumeNames[ch.volumeId] ?? '',
          count: total,
          firstOffset: first,
          snippet: snippetData.snippet,
          snippetMatchStart: snippetData.start,
        ),
      );
    }
    setState(() {
      _results = items;
      _searching = false;
    });
  }

  ({String snippet, int start}) _buildSnippet(
    String content,
    int offset,
    int matchLen,
  ) {
    final start = (offset - 24).clamp(0, content.length);
    final end = (offset + matchLen + 48).clamp(start, content.length);
    final raw = content.substring(start, end).replaceAll(RegExp(r'\s+'), ' ');
    final prefix = start > 0 ? '…' : '';
    final suffix = end < content.length ? '…' : '';
    final snippet = '$prefix$raw$suffix';
    final rel = findAllOccurrences(snippet, _query.text.trim());
    return (snippet: snippet, start: rel.isEmpty ? -1 : rel.first);
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.text.trim();
    final totalHits = _results.fold(0, (s, r) => s + r.count);
    return FrostedPage(
      title: '全书搜索',
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.pageHorizontalPadding,
              pageTopInset(context),
              context.pageHorizontalPadding,
              8,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _query,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: '在《${widget.workspace.book.title}》中搜索标题或正文…',
                      prefixIcon: GlyphIcon(
                        Glyphs.search,
                        size: 16,
                        color: context.inkTertiary,
                      ),
                    ),
                  ),
                ),
                if (q.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: _query.clear,
                    child: const Text('清空'),
                  ),
                ],
              ],
            ),
          ),
          if (q.isNotEmpty && !_searching)
            Padding(
              padding: EdgeInsets.fromLTRB(
                context.pageHorizontalPadding + 4,
                0,
                context.pageHorizontalPadding + 4,
                6,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _results.isEmpty
                      ? '没有找到「$q」'
                      : '在 ${_results.length} 章中找到 $totalHits 处匹配',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.inkSecondary),
                ),
              ),
            ),
          Expanded(
            child: _searching
                ? const FrostedLoading(label: '正在检索')
                : q.isEmpty
                ? const FrostedEmpty(
                    title: '输入关键词搜索全书',
                    message: '支持按章节标题与正文全文检索，点击结果即可跳转定位。',
                    icon: FrostedGlyphs.search,
                  )
                : _results.isEmpty
                ? FrostedEmpty(
                    title: '无匹配结果',
                    message: '换个关键词试试看。',
                    icon: FrostedGlyphs.search,
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      context.pageHorizontalPadding,
                      4,
                      context.pageHorizontalPadding,
                      pageBottomInset(context),
                    ),
                    itemCount: _results.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = _results[index];
                      return FrostedCard(
                        onPressed: () => Navigator.of(context).pop(
                          BookSearchHit(
                            chapter: item.chapter,
                            offset: item.firstOffset,
                            query: q,
                          ),
                        ),
                        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.volumeTitle.isEmpty
                                        ? item.chapter.title
                                        : '${item.volumeTitle} · ${item.chapter.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FrostedTag(label: '${item.count} 处'),
                              ],
                            ),
                            const SizedBox(height: 5),
                            _HighlightedSnippet(
                              snippet: item.snippet,
                              matchStart: item.snippetMatchStart,
                              matchLength: q.length,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _HighlightedSnippet extends StatelessWidget {
  const _HighlightedSnippet({
    required this.snippet,
    required this.matchStart,
    required this.matchLength,
  });

  final String snippet;
  final int matchStart;
  final int matchLength;

  @override
  Widget build(BuildContext context) {
    final base = AppTextStyle.caption1
        .of(context)
        .copyWith(color: context.inkSecondary, height: 1.45);
    if (matchStart < 0 || matchStart + matchLength > snippet.length) {
      return Text(snippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: base);
    }
    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: base,
        children: [
          TextSpan(text: snippet.substring(0, matchStart)),
          TextSpan(
            text: snippet.substring(matchStart, matchStart + matchLength),
            style: TextStyle(
              color: context.accent,
              fontWeight: FontWeight.w700,
              backgroundColor: context.accent.withValues(alpha: 0.16),
            ),
          ),
          TextSpan(text: snippet.substring(matchStart + matchLength)),
        ],
      ),
    );
  }
}
