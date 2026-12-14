import '../../data/st_models.dart';
import 'macro_engine.dart';

/// 正则执行阶段：对应 SillyTavern 的 `markdownOnly` / `promptOnly` / 永久落盘三种模式。
enum RegexRunMode {
  /// 写入存储前（`!markdownOnly && !promptOnly`）。
  storage,

  /// UI 渲染展示（`markdownOnly`）。
  display,

  /// 发送给 AI 的上下文（`promptOnly`）。
  prompt,
}

/// SillyTavern 兼容正则管道（纯 Dart，安全捕获异常正则）。
class RegexPipeline {
  static final RegExp _jsLiteral = RegExp(r'^/(.*)/([gimsuy]*)$', dotAll: true);
  static final RegExp _thinkTag = RegExp(
    r'<(think|thinking)>([\s\S]*?)</\1>',
    caseSensitive: false,
  );
  static final RegExp _openThinkTag = RegExp(
    r'<(think|thinking)>([\s\S]*)$',
    caseSensitive: false,
  );

  /// 按指定阶段与位置顺序执行所有命中的正则脚本。
  ///
  /// [depth] 为该消息距离最新消息的倒数层数（最新为 0），用于 `minDepth` / `maxDepth` 过滤。
  static String apply(
    String input,
    List<StRegexScript> scripts, {
    required int placement,
    required RegexRunMode mode,
    MacroContext? macroContext,
    int? depth,
    bool isEdit = false,
  }) {
    if (input.isEmpty || scripts.isEmpty) return input;
    var text = input;
    for (final script in scripts) {
      if (script.disabled) continue;
      if (script.findRegex.isEmpty) continue;
      if (!script.placement.contains(placement)) continue;
      if (isEdit && !script.runOnEdit && mode == RegexRunMode.storage) continue;
      if (!_matchesMode(script, mode)) continue;
      if (depth != null) {
        if (script.minDepth != null && depth < script.minDepth!) continue;
        if (script.maxDepth != null && depth > script.maxDepth!) continue;
      }
      text = _runSingle(text, script, macroContext);
    }
    return text;
  }

  static bool _matchesMode(StRegexScript s, RegexRunMode mode) => switch (mode) {
    RegexRunMode.display => s.markdownOnly,
    RegexRunMode.prompt => s.promptOnly,
    RegexRunMode.storage => !s.markdownOnly && !s.promptOnly,
  };

  static String _runSingle(
    String text,
    StRegexScript script,
    MacroContext? ctx,
  ) {
    var patternRaw = script.findRegex;
    if (ctx != null && script.substituteRegex != 0) {
      final expanded = MacroEngine.expand(patternRaw, ctx);
      patternRaw = script.substituteRegex == 2
          ? _escapeInsideLiteral(expanded)
          : expanded;
    }

    final parsed = compileJsRegex(patternRaw);
    if (parsed == null) return text;
    final (:regex, :global) = parsed;

    String buildReplacement(Match match) {
      var matched = match.group(0) ?? '';
      for (final trim in script.trimStrings) {
        if (trim.isNotEmpty) {
          matched = matched.replaceAll(trim, '');
        }
      }
      var rep = script.replaceString;
      if (ctx != null) rep = MacroEngine.expand(rep, ctx);
      rep = rep.replaceAll('{{match}}', matched);
      rep = rep.replaceAllMapped(RegExp(r'\$(\d+|&)'), (m) {
        final token = m.group(1)!;
        if (token == '&') return matched;
        final idx = int.tryParse(token) ?? -1;
        if (idx >= 0 && idx <= match.groupCount) {
          return match.group(idx) ?? '';
        }
        return m.group(0)!;
      });
      return rep;
    }

    try {
      if (global) {
        return text.replaceAllMapped(regex, buildReplacement);
      }
      final first = regex.firstMatch(text);
      if (first == null) return text;
      return text.replaceRange(first.start, first.end, buildReplacement(first));
    } on Object {
      return text;
    }
  }

  /// 将 JS 正则字面量 `/pattern/gimsu` 或裸正则串编译成 Dart `RegExp`。
  static ({RegExp regex, bool global})? compileJsRegex(String raw) {
    if (raw.isEmpty) return null;
    var pattern = raw;
    var flags = 'g';
    final literal = _jsLiteral.firstMatch(raw);
    if (literal != null) {
      pattern = literal.group(1) ?? '';
      flags = literal.group(2) ?? '';
    }
    try {
      return (
        regex: RegExp(
          pattern,
          caseSensitive: !flags.contains('i'),
          multiLine: flags.contains('m'),
          dotAll: flags.contains('s'),
          unicode: flags.contains('u'),
        ),
        global: flags.contains('g') || literal == null,
      );
    } on Object {
      return null;
    }
  }

  static String _escapeInsideLiteral(String raw) {
    final literal = _jsLiteral.firstMatch(raw);
    if (literal == null) return RegExp.escape(raw);
    final inner = RegExp.escape(literal.group(1) ?? '');
    return '/$inner/${literal.group(2) ?? ''}';
  }

  /// 从正文中提取内联 `<think>...</think>` / `<thinking>...</thinking>` 思考块。
  ///
  /// 适配部分模型（如 DeepSeek 蒸馏版、部分中转站）把思维链混在正文里吐出的情况，
  /// 流式输出尚未闭合 `</think>` 时也能实时分流进思考折叠块。
  static ({String body, String thinking}) extractThinkingTags(
    String text, {
    bool streaming = false,
  }) {
    if (!text.contains('<think') && !text.contains('<THINK')) {
      return (body: text, thinking: '');
    }
    final thoughts = <String>[];
    var body = text.replaceAllMapped(_thinkTag, (m) {
      final inner = (m.group(2) ?? '').trim();
      if (inner.isNotEmpty) thoughts.add(inner);
      return '';
    });
    if (streaming) {
      final open = _openThinkTag.firstMatch(body);
      if (open != null) {
        final inner = (open.group(2) ?? '').trim();
        if (inner.isNotEmpty) thoughts.add(inner);
        body = body.substring(0, open.start);
      }
    }
    return (body: body.trimLeft(), thinking: thoughts.join('\n\n'));
  }
}
