/// 章节级 AI 助手：章节标题生成与章节梗概（剧情摘要）提炼。
///
/// 标题生成与梗概总结属于「编辑整理类」任务，与正文写作不同：
/// 不能把长篇写作的系统提示词（例如要求模型每次输出 3000 字正文）原样套进来，
/// 否则容易偏题；这里提供独立的编辑提示词组装、编号前缀保留与候选标题清洗逻辑。
library;

import 'dart:async';

import '../data/models.dart';
import '../data/settings.dart';
import 'llm/llm_client.dart';
import 'llm/provider_models.dart';
import 'st/regex_pipeline.dart';

/// 匹配开头的章节编号前缀：`第一章`、`第 12 回`、`第3节`、`Chapter 4` 等。
final RegExp _chapterPrefixPattern = RegExp(
  r'^(?:(第\s*[0-9零一二三四五六七八九十百千两]+\s*[章回节])|(chapter\s*\d+))(?:\s*[·•・:：\-—\s]+|$)',
  caseSensitive: false,
);

/// 匹配候选列表行首序号：`1.`、`1、`、`(1)`、`①`、`-`、`*`、`•` 等。
final RegExp _candidateListPrefix = RegExp(
  r'^(?:\d+[\.、\)）:：\s]+|[（(]\d+[)）]\s*|[①②③④⑤⑥⑦⑧⑨⑩]\s*|[-*•·—–]+\s*)',
);

/// 匹配常见客套引导句，清洗候选列表时直接跳过。
final RegExp _chatterLinePattern = RegExp(
  r'^(?:以下|这里|为您|为你|推荐|候选|可选|参考|生成|章节标题|标题建议|当然|好的|Sure|Here)',
  caseSensitive: false,
);

/// 提取章节标题里的编号前缀（如 `第一章 雨夜来信` → `第一章`；无编号返回空串）。
String extractChapterNumberPrefix(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return '';
  final match = _chapterPrefixPattern.firstMatch(trimmed);
  if (match == null) return '';
  final raw = (match.group(1) ?? match.group(2) ?? '').trim();
  return raw.replaceAll(
    RegExp(r'\s+'),
    raw.toLowerCase().startsWith('chapter') ? ' ' : '',
  );
}

/// 剥离标题开头的编号前缀，返回纯副标题。
String stripChapterNumberPrefix(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return '';
  final match = _chapterPrefixPattern.firstMatch(trimmed);
  if (match == null) return trimmed;
  return trimmed.substring(match.end).trim();
}

/// 清洗单条候选标题并按需拼接编号前缀（例如 `第一章 雨夜来信`）。
String formatChapterTitle(String candidate, {String prefix = ''}) {
  var clean = candidate.trim();
  clean = clean.replaceAll(RegExp(r'^[#>\s]+'), '').trim();
  clean = clean
      .replaceAll('**', '')
      .replaceAll('__', '')
      .replaceAll('`', '')
      .trim();
  clean = clean.replaceFirst(_candidateListPrefix, '').trim();
  clean = _stripOuterQuotes(clean);
  clean = clean.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return '';

  final normPrefix = prefix.trim();
  if (normPrefix.isEmpty) return clean;

  // 若模型自己也带了「第X章」，先剥掉再统一拼接，避免出现「第一章 第一章 某某」。
  final withoutNum = stripChapterNumberPrefix(clean);
  final body = withoutNum.isEmpty ? clean : withoutNum;
  return '$normPrefix $body';
}

String _stripOuterQuotes(String input) {
  var s = input.trim();
  const pairs = <(String, String)>[
    ('《', '》'),
    ('「', '」'),
    ('『', '』'),
    ('“', '”'),
    ('"', '"'),
    ("'", "'"),
    ('【', '】'),
  ];
  var changed = true;
  while (changed && s.length >= 2) {
    changed = false;
    for (final (open, close) in pairs) {
      if (s.startsWith(open) && s.endsWith(close)) {
        s = s.substring(open.length, s.length - close.length).trim();
        changed = true;
      }
    }
  }
  return s;
}

/// 从模型原始输出中解析去重后的候选章节标题列表（自动剥离 `<think>` 思维链）。
List<String> parseTitleCandidates(String raw, {int maxCount = 8}) {
  final split = RegexPipeline.extractThinkingTags(raw, streaming: false);
  final body = split.body.trim();
  if (body.isEmpty) return const [];

  final results = <String>[];
  final seen = <String>{};

  for (final rawLine in body.split(RegExp(r'[\r\n]+'))) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('```')) continue;
    if ((line.endsWith('：') || line.endsWith(':')) &&
        _chatterLinePattern.hasMatch(line)) {
      continue;
    }
    if (_chatterLinePattern.hasMatch(line) && line.length > 16) continue;

    // 去掉标题后面跟着的括号解释或破折号说明，例如「雨夜来信 —— 突出悬疑氛围」
    final explainCut = line.indexOf(RegExp(r'\s*(?:——|--|—)\s*'));
    if (explainCut > 1) {
      line = line.substring(0, explainCut).trim();
    }
    final clean = formatChapterTitle(line);
    if (clean.isEmpty) continue;
    if (clean.runes.length > 42) continue;
    if (seen.add(clean)) {
      results.add(clean);
      if (results.length >= maxCount) break;
    }
  }
  return results;
}

/// 章节正文过长时取首尾拼接，兼顾开篇铺垫与结尾高潮。
String excerptChapterForEdit(
  String content, {
  int headChars = 2600,
  int tailChars = 1600,
}) {
  final trimmed = content.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.length <= headChars + tailChars + 80) return trimmed;
  final head = trimmed.substring(0, headChars).trimRight();
  final tail = trimmed.substring(trimmed.length - tailChars).trimLeft();
  return '$head\n\n……（中段略）……\n\n$tail';
}

/// 组装「AI 生成章节标题」的 system 与 user 提示词。
({String system, String userMessage}) buildChapterTitleRequest({
  required Book book,
  required Chapter chapter,
  String previousChapterSummary = '',
  String styleHint = '',
  int count = 5,
}) {
  final sys = StringBuffer()
    ..writeln('你是一位资深中文小说责任编辑，擅长为小说章节起精准、有画面感且贴合全书风格的章节标题。')
    ..writeln('输出规则：')
    ..writeln('1. 严格只输出 $count 个风格略有区分的候选标题，每行一个，使用 `1.` 到 `$count.` 编号。')
    ..writeln('2. 只写纯标题本身，不要带「第X章 / 第X回」编号前缀，不要加书名号、引号、解释说明或多余开场白。')
    ..writeln('3. 标题长度以 2～12 个汉字为宜（除非作者在风格要求里另有指定）。');

  final user = StringBuffer();
  final meta = <String>[
    if (book.title.trim().isNotEmpty) '书名：《${book.title.trim()}》',
    if (book.genre.trim().isNotEmpty) '类型：${book.genre.trim()}',
    if (book.styleNote.trim().isNotEmpty) '文风：${book.styleNote.trim()}',
    if (chapter.title.trim().isNotEmpty) '当前标题：${chapter.title.trim()}',
  ];
  if (meta.isNotEmpty) {
    user
      ..writeln('【作品与章节信息】')
      ..writeln(meta.join('\n'))
      ..writeln();
  }
  if (previousChapterSummary.trim().isNotEmpty) {
    user
      ..writeln('【上一章梗概】')
      ..writeln(previousChapterSummary.trim())
      ..writeln();
  }
  if (chapter.summary.trim().isNotEmpty) {
    user
      ..writeln('【本章梗概】')
      ..writeln(chapter.summary.trim())
      ..writeln();
  }
  if (chapter.outline.trim().isNotEmpty) {
    user
      ..writeln('【本章细纲】')
      ..writeln(chapter.outline.trim())
      ..writeln();
  }
  final bodyExcerpt = excerptChapterForEdit(chapter.content);
  if (bodyExcerpt.isNotEmpty) {
    user
      ..writeln('【本章正文】')
      ..writeln(bodyExcerpt)
      ..writeln();
  }
  if (styleHint.trim().isNotEmpty) {
    user
      ..writeln('【作者标题偏好】')
      ..writeln(styleHint.trim())
      ..writeln();
  }
  user.write('请为这一章给出 $count 个候选标题。');
  return (system: sys.toString().trim(), userMessage: user.toString().trim());
}

/// 组装「AI 总结章节梗概」的 system 与 user 提示词（专门为下一章续写服务）。
({String system, String userMessage}) buildChapterSummaryRequest({
  required Book book,
  required Chapter chapter,
  String previousChapterSummary = '',
  String requirement = '',
  int targetWords = 250,
}) {
  final sys = StringBuffer()
    ..writeln('你是一位严谨的中文长篇小说剧情记录员，负责将已写好的章节客观提炼为「章节梗概」，以便作者与 AI 在续写下一章时精准衔接。')
    ..writeln('总结要求：')
    ..writeln('1. 用第三人称客观陈述事实，不抒情、不评论、不添油加醋、不捏造原文没有的情节。')
    ..writeln('2. 务必涵盖：核心事件与因果、关键出场人物及其关系/状态变化、章末的时间地点落点、以及留待下一章承接的线索或伏笔。')
    ..writeln('3. 直接输出连贯精炼的梗概正文，不要输出「本章梗概：」「总结如下」等前缀标题或项目符号列表。');

  final user = StringBuffer();
  final meta = <String>[
    if (book.title.trim().isNotEmpty) '书名：《${book.title.trim()}》',
    if (book.genre.trim().isNotEmpty) '类型：${book.genre.trim()}',
    if (chapter.title.trim().isNotEmpty) '章节：${chapter.title.trim()}',
  ];
  if (meta.isNotEmpty) {
    user
      ..writeln('【章节信息】')
      ..writeln(meta.join(' · '))
      ..writeln();
  }
  if (previousChapterSummary.trim().isNotEmpty) {
    user
      ..writeln('【上一章梗概（供指代与承接参考）】')
      ..writeln(previousChapterSummary.trim())
      ..writeln();
  }
  if (chapter.outline.trim().isNotEmpty) {
    user
      ..writeln('【本章细纲】')
      ..writeln(chapter.outline.trim())
      ..writeln();
  }
  final body = chapter.content.trim();
  if (body.isNotEmpty) {
    // 梗概需要完整掌握整章细节，仅在极端超长章节时做首尾保护。
    final text = body.length > 16000
        ? excerptChapterForEdit(body, headChars: 9500, tailChars: 6000)
        : body;
    user
      ..writeln('【本章正文】')
      ..writeln(text)
      ..writeln();
  }
  if (requirement.trim().isNotEmpty) {
    user
      ..writeln('【作者补充重点】')
      ..writeln(requirement.trim())
      ..writeln();
  }
  if (targetWords > 0) {
    user.write('请提炼本章梗概，篇幅控制在约 $targetWords 字左右，便于下一章直接衔接续写。');
  } else {
    user.write('请提炼完整、精炼的本章梗概，便于下一章直接衔接续写。');
  }
  return (system: sys.toString().trim(), userMessage: user.toString().trim());
}

/// 挑选「梗概 / 标题」工具路由：按 [slot] 沿槽位回退链解析。
String resolveChapterUtilityRoute(
  FotextSettings settings, {
  ModelRouteSlot slot = ModelRouteSlot.summary,
}) => settings.modelRoute.effectiveFor(slot);

/// 轻量流式/非流式工具调用：供 AI 生成标题 / AI 总结章节梗概弹层与写前静默梗概复用。
Future<({String text, String reasoning, String error, String warning})>
runChapterUtilityStream({
  required LlmClient llm,
  required FotextSettings settings,
  required String system,
  required String userMessage,
  ModelRouteSlot slot = ModelRouteSlot.summary,
  double temperature = 0.65,
  LlmCancelToken? cancelToken,
  Duration idleTimeout = defaultLlmIdleTimeout,
  void Function(String body, String reasoning)? onDelta,
}) async {
  final route = resolveChapterUtilityRoute(settings, slot: slot);
  if (route.isEmpty) {
    return (
      text: '',
      reasoning: '',
      error: '还没有配置${slot.label}：请前往「我的 → AI 服务商与模型」填写 API Key',
      warning: '',
    );
  }

  final rawDelta = StringBuffer();
  final rawReason = StringBuffer();
  var usage = const LlmChunk();
  var error = '';
  final token = cancelToken ?? LlmCancelToken();
  var timedOut = false;

  try {
    final stream = watchStreamIdleTimeout(
      llm.streamRoute(
        route,
        (provider, model) => LlmRequest(
          provider: provider,
          model: model,
          system: system,
          messages: [LlmMessage(LlmRole.user, userMessage)],
          temperature: temperature,
          maxTokens: settings.maxTokens > 0 ? settings.maxTokens : null,
          thinkingLevel: settings.thinkingLevel,
          sampling: const LlmSamplingParams(geminiSafetyOff: true),
          stream: !settings.aiNonStreaming,
        ),
        cancelToken: token,
      ),
      timeout: idleTimeout,
      cancelToken: token,
      onTimeout: () => timedOut = true,
    );
    await for (final chunk in stream) {
      if (token.isCancelled && !timedOut) break;
      if (chunk.error != null) {
        error = chunk.error!;
        usage = usage.merge(chunk);
        break;
      }
      if (chunk.delta.isNotEmpty) rawDelta.write(chunk.delta);
      if (chunk.reasoning.isNotEmpty) rawReason.write(chunk.reasoning);
      usage = usage.merge(chunk);
      final split = RegexPipeline.extractThinkingTags(
        rawDelta.toString(),
        streaming: !chunk.done,
      );
      final mergedReason = _joinNonEmpty(rawReason.toString(), split.thinking);
      onDelta?.call(split.body, mergedReason);
    }
  } on Object catch (err) {
    error = '$err';
  }

  final finalSplit = RegexPipeline.extractThinkingTags(
    rawDelta.toString(),
    streaming: false,
  );
  final body = finalSplit.body.trim();
  final reason = _joinNonEmpty(rawReason.toString(), finalSplit.thinking);
  final cancelled = token.isCancelled && !timedOut;
  var warning = '';
  if (!cancelled && error.isEmpty) {
    warning = usage.abnormalFinishWarning;
    if (warning.isEmpty &&
        body.isNotEmpty &&
        usage.finishReason.trim().isEmpty) {
      warning = '模型流在未返回结束标记前断开，结果可能不完整';
    }
  }
  return (text: body, reasoning: reason, error: error, warning: warning);
}

String _joinNonEmpty(String a, String b) {
  final ta = a.trim();
  final tb = b.trim();
  if (ta.isEmpty) return tb;
  if (tb.isEmpty) return ta;
  return '$ta\n\n$tb';
}
