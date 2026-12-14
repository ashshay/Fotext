import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../theme.dart';
import 'common.dart';

/// 100% 纯 Flutter 的酒馆消息富文本渲染器（零 WebView、零 Material）。
///
/// 支持：
/// * 推理模型思维链 / `<think>` 折叠玻璃块
/// * `<details><summary>...</summary>...</details>` 原生折叠块
/// * `<status>` / `<panel>` / `<infobox>` 结构化键值状态卡片（自动剥离简单 HTML 标签渲染为玻璃栅格）
/// * Markdown 标题、代码块、引用、分隔线、无序列表、粗体、斜体、删除线、行内代码
/// * 复用 Fotext 的中文排版（`ParagraphStyleScope`）与对白配色高亮（`「…」` / `“…”`）
class TavernMessageBody extends StatelessWidget {
  const TavernMessageBody({
    super.key,
    required this.text,
    this.reasoning = '',
    this.streaming = false,
  });

  final String text;
  final String reasoning;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final segments = _parseSegments(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (reasoning.trim().isNotEmpty) ...[
          _CollapsibleGlassBlock(
            title: streaming ? '思考中…' : '思维链',
            body: reasoning.trim(),
            initiallyExpanded: streaming && text.trim().isEmpty,
            accentBadge: true,
          ),
          const SizedBox(height: 8),
        ],
        if (segments.isEmpty && streaming)
          Text(
            '正在落笔…',
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: context.inkTertiary),
          )
        else
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _renderSegment(context, segments[i]),
          ],
      ],
    );
  }

  Widget _renderSegment(BuildContext context, _Segment seg) => switch (seg) {
    _DetailsSegment(:final summary, :final body) => _CollapsibleGlassBlock(
      title: summary.isEmpty ? '展开详情' : summary,
      body: _stripHtml(body),
      initiallyExpanded: false,
    ),
    _StatusCardSegment(:final title, :final rows, :final raw) =>
      _StatusCardWidget(title: title, rows: rows, raw: raw),
    _CodeFenceSegment(:final lang, :final code) => _CodeCard(
      lang: lang,
      code: code,
    ),
    _MarkdownSegment(:final text) => _MarkdownFlow(raw: text),
  };
}

// ------------------------------------------------------------------- 块级解析

sealed class _Segment {
  const _Segment();
}

class _MarkdownSegment extends _Segment {
  const _MarkdownSegment(this.text);
  final String text;
}

class _DetailsSegment extends _Segment {
  const _DetailsSegment(this.summary, this.body);
  final String summary;
  final String body;
}

class _StatusCardSegment extends _Segment {
  const _StatusCardSegment(this.title, this.rows, this.raw);
  final String title;
  final List<({String key, String value})> rows;
  final String raw;
}

class _CodeFenceSegment extends _Segment {
  const _CodeFenceSegment(this.lang, this.code);
  final String lang;
  final String code;
}

final RegExp _specialBlock = RegExp(
  r'<details[^>]*>([\s\S]*?)</details>|'
  r'<(status|panel|infobox|stat|hud)[^>]*>([\s\S]*?)</\2>|'
  r'```([a-zA-Z0-9_-]*)\n?([\s\S]*?)```',
  caseSensitive: false,
);
final RegExp _summaryTag = RegExp(
  r'<summary[^>]*>([\s\S]*?)</summary>',
  caseSensitive: false,
);

List<_Segment> _parseSegments(String input) {
  if (input.trim().isEmpty) return const [];
  final out = <_Segment>[];
  var cursor = 0;

  void addMarkdown(String chunk) {
    final clean = _stripLightHtml(chunk).trim();
    if (clean.isNotEmpty) out.add(_MarkdownSegment(clean));
  }

  for (final match in _specialBlock.allMatches(input)) {
    if (match.start > cursor) {
      addMarkdown(input.substring(cursor, match.start));
    }
    final detailsInner = match.group(1);
    final statusTag = match.group(2);
    final statusInner = match.group(3);
    final codeLang = match.group(4);
    final codeBody = match.group(5);

    if (detailsInner != null) {
      final sumMatch = _summaryTag.firstMatch(detailsInner);
      final summary = sumMatch == null
          ? '状态 / 详情'
          : _stripHtml(sumMatch.group(1) ?? '').trim();
      final body = sumMatch == null
          ? detailsInner
          : detailsInner.replaceFirst(sumMatch.group(0)!, '');
      out.add(_DetailsSegment(summary, body.trim()));
    } else if (statusTag != null && statusInner != null) {
      final cleaned = _stripHtml(statusInner).trim();
      final rows = _extractKvRows(cleaned);
      out.add(_StatusCardSegment('状态栏', rows, cleaned));
    } else if (codeBody != null) {
      out.add(_CodeFenceSegment(codeLang ?? '', codeBody.trimRight()));
    }
    cursor = match.end;
  }

  if (cursor < input.length) {
    addMarkdown(input.substring(cursor));
  }
  return out;
}

List<({String key, String value})> _extractKvRows(String text) {
  final rows = <({String key, String value})>[];
  for (final line in text.split('\n')) {
    final trimmed = line.trim().replaceFirst(RegExp(r'^[-*•|]+\s*'), '');
    if (trimmed.isEmpty) continue;
    final m = RegExp(r'^([^:：|]{1,20})\s*[:：]\s*(.+)$').firstMatch(trimmed);
    if (m != null) {
      rows.add((key: m.group(1)!.trim(), value: m.group(2)!.trim()));
    }
  }
  return rows;
}

String _stripHtml(String raw) {
  var s = raw
      .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(p|div|tr|li|h[1-6])>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</td>\s*<td[^>]*>', caseSensitive: false), '：')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  s = _decodeHtmlEntities(s);
  return s.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// 常规正文里只剥离常见装饰性 HTML 标签，保留普通 `<尖括号>` 文本。
String _stripLightHtml(String raw) {
  if (!raw.contains('<')) return raw;
  var s = raw
      .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(
          r'</?(div|span|p|font|center|b|strong|i|em|u|small|table|tr|td|th|thead|tbody|hr)[^>]*>',
          caseSensitive: false,
        ),
        '',
      );
  return _decodeHtmlEntities(s);
}

String _decodeHtmlEntities(String s) => s
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'");

// ----------------------------------------------------------------- 折叠玻璃块

class _CollapsibleGlassBlock extends StatefulWidget {
  const _CollapsibleGlassBlock({
    required this.title,
    required this.body,
    this.initiallyExpanded = false,
    this.accentBadge = false,
  });

  final String title;
  final String body;
  final bool initiallyExpanded;
  final bool accentBadge;

  @override
  State<_CollapsibleGlassBlock> createState() => _CollapsibleGlassBlockState();
}

class _CollapsibleGlassBlockState extends State<_CollapsibleGlassBlock> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final fill = widget.accentBadge
        ? context.accent.withValues(alpha: 0.08)
        : context.scheme.surfaceContainerHighest.withValues(alpha: 0.45);
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
      radius: AppCorner.md,
      fill: fill,
      onPressed: () => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(
                _expanded ? Glyphs.chevronDown : Glyphs.chevronForward,
                size: 13,
                color: widget.accentBadge
                    ? context.accent
                    : context.inkSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(
                        color: widget.accentBadge
                            ? context.accent
                            : context.inkSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
          ),
          if (_expanded && widget.body.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              widget.body,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: context.inkSecondary, height: 1.55),
            ),
          ],
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- 原生状态卡片

class _StatusCardWidget extends StatelessWidget {
  const _StatusCardWidget({
    required this.title,
    required this.rows,
    required this.raw,
  });

  final String title;
  final List<({String key, String value})> rows;
  final String raw;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      radius: AppCorner.md,
      fill: context.accent.withValues(alpha: 0.07),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.accent, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          if (rows.length >= 2)
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                for (final r in rows)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: ShapeDecoration(
                      color: context.scheme.surfaceContainerHighest.withValues(
                        alpha: 0.5,
                      ),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(
                          context.corner(AppCorner.sm),
                        ),
                      ),
                    ),
                    child: RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: '${r.key} ',
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: context.inkTertiary),
                          ),
                          TextSpan(
                            text: r.value,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(
                                  color: context.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else
            Text(
              raw,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: context.inkSecondary, height: 1.5),
            ),
        ],
      ),
    );
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.lang, required this.code});

  final String lang;
  final String code;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      radius: AppCorner.md,
      fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (lang.isNotEmpty) ...[
            Text(
              lang,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.inkTertiary),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            code,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  fontFamily: 'monospace',
                  color: context.ink,
                  height: 1.45,
                ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ 纯 Flutter Markdown

class _MarkdownFlow extends StatelessWidget {
  const _MarkdownFlow({required this.raw});

  final String raw;

  @override
  Widget build(BuildContext context) {
    final pScope = ParagraphStyleScope.of(context);
    final baseStyle = pScope.bodyStyle(context);
    final quoteStyle = pScope.dialogueStyle(context);
    final lines = raw.split('\n');
    final children = <Widget>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        if (children.isNotEmpty) {
          children.add(SizedBox(height: pScope.paragraphSpacing.clamp(4, 14)));
        }
        continue;
      }

      if (trimmed == '---' || trimmed == '***' || trimmed == '___') {
        children.add(
          Container(
            height: 0.5,
            margin: const EdgeInsets.symmetric(vertical: 8),
            color: context.scheme.outlineVariant.withValues(alpha: 0.55),
          ),
        );
        continue;
      }

      final heading = RegExp(r'^(#{1,3})\s+(.+)$').firstMatch(trimmed);
      if (heading != null) {
        final level = heading.group(1)!.length;
        final text = heading.group(2)!;
        final style = switch (level) {
          1 => AppTextStyle.title3.of(context, emphasized: true),
          2 => AppTextStyle.headline.of(context, emphasized: true),
          _ => AppTextStyle.subheadline.of(context, emphasized: true),
        };
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: Text(text, style: style),
          ),
        );
        continue;
      }

      if (trimmed.startsWith('>')) {
        final content = trimmed.replaceFirst(RegExp(r'^>\s*'), '');
        children.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.accent.withValues(alpha: 0.65),
                  width: 2.5,
                ),
              ),
            ),
            child: RichText(
              text: TextSpan(
                style: baseStyle.copyWith(color: context.inkSecondary),
                children: _parseInline(
                  context,
                  content,
                  baseStyle.copyWith(color: context.inkSecondary),
                  quoteStyle,
                  pScope.dialogueStyled,
                ),
              ),
            ),
          ),
        );
        continue;
      }

      final bullet = RegExp(r'^[-*•]\s+(.+)$').firstMatch(trimmed);
      final bodyText = bullet != null ? '•  ${bullet.group(1)!}' : trimmed;
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 1.5),
          child: RichText(
            text: TextSpan(
              style: baseStyle,
              children: _parseInline(
                context,
                bodyText,
                baseStyle,
                quoteStyle,
                pScope.dialogueStyled,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

final RegExp _inlineToken = RegExp(
  r'\*\*\*(.+?)\*\*\*|'
  r'\*\*(.+?)\*\*|'
  r'~~(.+?)~~|'
  r'`([^`]+)`|'
  r'\*([^*]+)\*|'
  r'(「[^」]+」|“[^”]+”|『[^』]+』|"[^"\n]+")',
);

List<InlineSpan> _parseInline(
  BuildContext context,
  String text,
  TextStyle base,
  TextStyle dialogueStyle,
  bool styleDialogue,
) {
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final m in _inlineToken.allMatches(text)) {
    if (m.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, m.start)));
    }
    if (m.group(1) != null) {
      spans.add(
        TextSpan(
          text: m.group(1),
          style: base.copyWith(
            fontWeight: FontWeight.w700,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } else if (m.group(2) != null) {
      spans.add(
        TextSpan(
          text: m.group(2),
          style: base.copyWith(fontWeight: FontWeight.w700),
        ),
      );
    } else if (m.group(3) != null) {
      spans.add(
        TextSpan(
          text: m.group(3),
          style: base.copyWith(
            decoration: TextDecoration.lineThrough,
            color: context.inkTertiary,
          ),
        ),
      );
    } else if (m.group(4) != null) {
      spans.add(
        TextSpan(
          text: ' ${m.group(4)} ',
          style: base.copyWith(
            fontFamily: 'monospace',
            backgroundColor: context.scheme.surfaceContainerHighest.withValues(
              alpha: 0.65,
            ),
          ),
        ),
      );
    } else if (m.group(5) != null) {
      spans.add(
        TextSpan(
          text: m.group(5),
          style: base.copyWith(
            fontStyle: FontStyle.italic,
            color: context.inkSecondary,
          ),
        ),
      );
    } else if (m.group(6) != null) {
      spans.add(
        TextSpan(
          text: m.group(6),
          style: styleDialogue
              ? dialogueStyle.copyWith(color: context.accent)
              : base,
        ),
      );
    }
    cursor = m.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }
  return spans;
}
