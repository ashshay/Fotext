import 'dart:math' as math;

/// SillyTavern 宏替换上下文（纯内存，不碰 IO）。
class MacroContext {
  MacroContext({
    this.charName = '',
    this.userName = '你',
    this.persona = '',
    this.description = '',
    this.personality = '',
    this.scenario = '',
    this.groupMembers = const [],
    this.original = '',
    this.lastMessage = '',
    this.lastUserMessage = '',
    this.lastCharMessage = '',
    this.lastMessageAt,
    Map<String, String>? chatVars,
    Map<String, String>? globalVars,
    DateTime? now,
    math.Random? random,
  }) : chatVars = Map<String, String>.of(chatVars ?? const {}),
       globalVars = Map<String, String>.of(globalVars ?? const {}),
       now = now ?? DateTime.now(),
       random = random ?? math.Random();

  final String charName;
  final String userName;
  final String persona;
  final String description;
  final String personality;
  final String scenario;
  final List<String> groupMembers;
  final String original;
  final String lastMessage;
  final String lastUserMessage;
  final String lastCharMessage;
  final DateTime? lastMessageAt;
  final Map<String, String> chatVars;
  final Map<String, String> globalVars;
  final DateTime now;
  final math.Random random;
}

/// 宏替换引擎：展开 `{{char}}`、`{{user}}`、`{{random::...}}`、`{{roll:1d20}}`、
/// `{{setvar::k::v}}` / `{{getvar::k}}` 等 SillyTavern 核心宏。
///
/// 限制最大迭代轮数以防嵌套宏导致死循环；修改后的变量回写在 [MacroContext] 中。
class MacroEngine {
  static final RegExp _tokenPattern = RegExp(r'\{\{([^{}]+?)\}\}');
  static final RegExp _dicePattern = RegExp(
    r'^(\d*)d(\d+)([+-]\d+)?$',
    caseSensitive: false,
  );

  static String expand(String input, MacroContext ctx, {int maxPasses = 6}) {
    if (input.isEmpty || !input.contains('{{')) return input;
    var text = input;
    for (var pass = 0; pass < maxPasses; pass++) {
      var changed = false;
      final next = text.replaceAllMapped(_tokenPattern, (match) {
        final raw = match.group(1) ?? '';
        final replacement = _evaluate(raw, ctx);
        if (replacement == null) return match.group(0)!;
        changed = true;
        return replacement;
      });
      text = next;
      if (!changed) break;
    }
    // 处理 `{{trim}}` 留下的哨兵：去掉紧邻的换行与空白。
    if (text.contains(_trimSentinel)) {
      text = text.replaceAll(RegExp(r'\s*\uE000\s*'), '');
    }
    return text;
  }

  static const String _trimSentinel = '\uE000';

  static String? _evaluate(String raw, MacroContext ctx) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('//')) return '';

    final lower = trimmed.toLowerCase();
    switch (lower) {
      case 'char':
        return ctx.charName;
      case 'user':
        return ctx.userName;
      case 'persona':
        return ctx.persona;
      case 'description':
        return ctx.description;
      case 'personality':
        return ctx.personality;
      case 'scenario':
        return ctx.scenario;
      case 'original':
        return ctx.original;
      case 'group':
      case 'groupnotmuted':
        return ctx.groupMembers.isNotEmpty
            ? ctx.groupMembers.join(', ')
            : ctx.charName;
      case 'charifnotgroup':
        return ctx.groupMembers.length > 1
            ? ctx.groupMembers.join(', ')
            : ctx.charName;
      case 'lastmessage':
        return ctx.lastMessage;
      case 'lastusermessage':
        return ctx.lastUserMessage;
      case 'lastcharmessage':
        return ctx.lastCharMessage;
      case 'time':
        return _formatTime(ctx.now);
      case 'date':
        return _formatDate(ctx.now);
      case 'weekday':
        return _weekdayCn(ctx.now.weekday);
      case 'isotime':
        return _formatIsoTime(ctx.now);
      case 'isodate':
        return _formatIsoDate(ctx.now);
      case 'idle_duration':
        return _formatIdle(ctx.now, ctx.lastMessageAt);
      case 'newline':
        return '\n';
      case 'trim':
        return _trimSentinel;
    }

    // 双冒号宏：`func::arg1::arg2...`
    if (trimmed.contains('::')) {
      final parts = trimmed.split('::');
      final cmd = parts.first.trim().toLowerCase();
      final args = parts.sublist(1);
      return _evalCommand(cmd, args, ctx);
    }

    // 单冒号宏：`roll:1d20` / `random:a,b,c` / `pick:a,b,c`
    final colon = trimmed.indexOf(':');
    if (colon > 0) {
      final cmd = trimmed.substring(0, colon).trim().toLowerCase();
      final rest = trimmed.substring(colon + 1).trim();
      if (cmd == 'roll') return _rollDice(rest, ctx.random);
      if (cmd == 'random') {
        final choices = _splitCommaArgs(rest);
        if (choices.isEmpty) return '';
        return choices[ctx.random.nextInt(choices.length)];
      }
      if (cmd == 'pick') {
        final choices = _splitCommaArgs(rest);
        if (choices.isEmpty) return '';
        final hash = rest.codeUnits.fold(17, (h, c) => (h * 31 + c) & 0x7FFFFFFF);
        return choices[hash % choices.length];
      }
    }

    return null;
  }

  static String? _evalCommand(
    String cmd,
    List<String> args,
    MacroContext ctx,
  ) {
    switch (cmd) {
      case 'random':
        if (args.isEmpty) return '';
        return args[ctx.random.nextInt(args.length)];
      case 'pick':
        if (args.isEmpty) return '';
        final joined = args.join('::');
        final hash = joined.codeUnits.fold(
          17,
          (h, c) => (h * 31 + c) & 0x7FFFFFFF,
        );
        return args[hash % args.length];
      case 'roll':
        return args.isEmpty ? '' : _rollDice(args.first.trim(), ctx.random);
      case 'setvar':
        if (args.isEmpty) return '';
        final key = args[0].trim();
        final value = args.length > 1 ? args.sublist(1).join('::') : '';
        if (key.isNotEmpty) ctx.chatVars[key] = value;
        return '';
      case 'getvar':
        if (args.isEmpty) return '';
        return ctx.chatVars[args[0].trim()] ?? '';
      case 'addvar':
        return _addVar(ctx.chatVars, args);
      case 'incvar':
        return _addVar(ctx.chatVars, [if (args.isNotEmpty) args[0], '1']);
      case 'decvar':
        return _addVar(ctx.chatVars, [if (args.isNotEmpty) args[0], '-1']);
      case 'setglobalvar':
        if (args.isEmpty) return '';
        final key = args[0].trim();
        final value = args.length > 1 ? args.sublist(1).join('::') : '';
        if (key.isNotEmpty) ctx.globalVars[key] = value;
        return '';
      case 'getglobalvar':
        if (args.isEmpty) return '';
        return ctx.globalVars[args[0].trim()] ?? '';
      case 'addglobalvar':
        return _addVar(ctx.globalVars, args);
      case 'incglobalvar':
        return _addVar(ctx.globalVars, [if (args.isNotEmpty) args[0], '1']);
      case 'decglobalvar':
        return _addVar(ctx.globalVars, [if (args.isNotEmpty) args[0], '-1']);
      default:
        return null;
    }
  }

  static String _addVar(Map<String, String> store, List<String> args) {
    if (args.isEmpty) return '';
    final key = args[0].trim();
    if (key.isEmpty) return '';
    final deltaRaw = args.length > 1 ? args[1].trim() : '0';
    final cur = store[key] ?? '';
    final curNum = double.tryParse(cur.isEmpty ? '0' : cur);
    final deltaNum = double.tryParse(deltaRaw);
    if (curNum != null && deltaNum != null) {
      final sum = curNum + deltaNum;
      final formatted = sum == sum.roundToDouble()
          ? sum.toInt().toString()
          : sum.toString();
      store[key] = formatted;
      return '';
    }
    store[key] = '$cur$deltaRaw';
    return '';
  }

  static String _rollDice(String spec, math.Random random) {
    final cleaned = spec.replaceAll(' ', '');
    final m = _dicePattern.firstMatch(cleaned);
    if (m == null) {
      final maxVal = int.tryParse(cleaned);
      if (maxVal != null && maxVal > 0) {
        return '${random.nextInt(maxVal) + 1}';
      }
      return '';
    }
    final count = (int.tryParse(m.group(1) ?? '') ?? 1).clamp(1, 100);
    final sides = (int.tryParse(m.group(2) ?? '') ?? 6).clamp(1, 10000);
    final mod = int.tryParse(m.group(3) ?? '') ?? 0;
    var sum = mod;
    for (var i = 0; i < count; i++) {
      sum += random.nextInt(sides) + 1;
    }
    return '$sum';
  }

  static List<String> _splitCommaArgs(String raw) {
    final out = <String>[];
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (ch == '\\' && i + 1 < raw.length && raw[i + 1] == ',') {
        buf.write(',');
        i++;
      } else if (ch == ',') {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString().trim());
    return out.where((e) => e.isNotEmpty).toList(growable: false);
  }

  static String _two(int n) => n < 10 ? '0$n' : '$n';

  static String _formatTime(DateTime dt) => '${_two(dt.hour)}:${_two(dt.minute)}';

  static String _formatIsoTime(DateTime dt) =>
      '${_two(dt.hour)}:${_two(dt.minute)}:${_two(dt.second)}';

  static String _formatDate(DateTime dt) =>
      '${dt.year}年${dt.month}月${dt.day}日';

  static String _formatIsoDate(DateTime dt) =>
      '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';

  static String _weekdayCn(int weekday) => const [
    '星期一',
    '星期二',
    '星期三',
    '星期四',
    '星期五',
    '星期六',
    '星期日',
  ][(weekday - 1).clamp(0, 6)];

  static String _formatIdle(DateTime now, DateTime? last) {
    if (last == null) return '刚刚';
    final diff = now.difference(last);
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟';
    if (diff.inHours < 24) return '${diff.inHours} 小时';
    return '${diff.inDays} 天';
  }
}
