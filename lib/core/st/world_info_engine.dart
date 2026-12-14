import 'dart:math' as math;

import '../../data/st_models.dart';
import '../context_packer.dart' show estimateTokens;
import 'macro_engine.dart';
import 'regex_pipeline.dart';

/// 世界书求值请求。
class WorldInfoRequest {
  const WorldInfoRequest({
    required this.entries,
    required this.recentMessages,
    this.extraScanTexts = const [],
    this.globalScanDepth = 4,
    this.tokenBudget = 2048,
    this.recursiveScanning = true,
    this.maxRecursionSteps = 3,
    this.totalMessageCount = 0,
    this.timedEffects = const StTimedEffectState(),
    this.macroContext,
    this.regexScripts = const [],
    this.random,
  });

  final List<StLoreEntry> entries;

  /// 最近聊天消息文本，**按时间正序（旧 → 新）**。
  final List<String> recentMessages;

  /// 额外参与扫描的文本（如作者注释、角色场景）。
  final List<String> extraScanTexts;
  final int globalScanDepth;
  final int tokenBudget;
  final bool recursiveScanning;
  final int maxRecursionSteps;
  final int totalMessageCount;
  final StTimedEffectState timedEffects;
  final MacroContext? macroContext;
  final List<StRegexScript> regexScripts;
  final math.Random? random;
}

/// 一条已激活并渲染好正文的世界书条目。
class ActivatedLoreEntry {
  const ActivatedLoreEntry({
    required this.entry,
    required this.renderedContent,
    required this.tokens,
    required this.triggerReason,
  });

  final StLoreEntry entry;
  final String renderedContent;
  final int tokens;

  /// 触发原因标签（给 Prompt 检视器看：`常驻` / `黏性` / `命中：xxx` / `递归命中`）。
  final String triggerReason;
}

/// 世界书求值结果。
class WorldInfoResult {
  const WorldInfoResult({
    required this.activated,
    required this.nextTimedEffects,
    required this.usedTokens,
    required this.budgetTokens,
    required this.truncated,
  });

  final List<ActivatedLoreEntry> activated;
  final StTimedEffectState nextTimedEffects;
  final int usedTokens;
  final int budgetTokens;
  final bool truncated;

  List<ActivatedLoreEntry> ofPosition(StLorePosition position) => [
    for (final item in activated)
      if (item.entry.position == position) item,
  ];
}

/// SillyTavern World Info 世界书核心引擎（纯函数）。
///
/// 支持：常驻蓝灯、主/次关键词与 4 种选择逻辑、大小写/整词/正则匹配、
/// 扫描深度（全局 + 条目级覆写）、多轮递归扫描（含防环标记）、触发概率、
/// 黏性（Sticky）/ 冷却（Cooldown）/ 延迟（Delay）、权重排序与 Token 预算裁剪。
class WorldInfoEngine {
  static WorldInfoResult evaluate(WorldInfoRequest req) {
    final rng = req.random ?? math.Random();
    final sticky = Map<String, int>.of(req.timedEffects.stickyRemaining);
    final cooldown = Map<String, int>.of(req.timedEffects.cooldownRemaining);

    // 先把上一轮遗留的 sticky / cooldown 各递减 1。
    sticky.updateAll((_, v) => v - 1);
    sticky.removeWhere((_, v) => v <= 0);
    cooldown.updateAll((_, v) => v - 1);
    cooldown.removeWhere((_, v) => v <= 0);

    // 先按 insertionOrder 升序（数值小的先放，同值保持 uid 顺序）。
    final candidates = [
      for (final e in req.entries)
        if (e.enabled && e.content.trim().isNotEmpty) e,
    ]..sort((a, b) {
        final byOrder = a.insertionOrder.compareTo(b.insertionOrder);
        return byOrder != 0 ? byOrder : a.uid.compareTo(b.uid);
      });

    final activatedMap = <String, ActivatedLoreEntry>{};
    final recursionBuffer = StringBuffer();

    String renderContent(StLoreEntry entry) {
      var text = entry.content;
      if (req.macroContext != null) {
        text = MacroEngine.expand(text, req.macroContext!);
      }
      if (req.regexScripts.isNotEmpty) {
        text = RegexPipeline.apply(
          text,
          req.regexScripts,
          placement: StRegexScript.placementWorldInfo,
          mode: RegexRunMode.prompt,
          macroContext: req.macroContext,
        );
      }
      return text.trim();
    }

    String buildBaseHaystack(StLoreEntry entry) {
      final depth = (entry.scanDepthOverride ?? req.globalScanDepth).clamp(
        0,
        200,
      );
      final buf = StringBuffer();
      if (depth > 0 && req.recentMessages.isNotEmpty) {
        final start = math.max(0, req.recentMessages.length - depth);
        for (var i = start; i < req.recentMessages.length; i++) {
          buf.writeln(req.recentMessages[i]);
        }
      }
      for (final extra in req.extraScanTexts) {
        if (extra.trim().isNotEmpty) buf.writeln(extra);
      }
      return buf.toString();
    }

    bool passProbability(StLoreEntry entry) {
      if (!entry.useProbability || entry.probability >= 100) return true;
      if (entry.probability <= 0) return false;
      return rng.nextInt(100) < entry.probability;
    }

    void activate(StLoreEntry entry, String reason, {required bool isSticky}) {
      final rendered = renderContent(entry);
      if (rendered.isEmpty) return;
      activatedMap[entry.id] = ActivatedLoreEntry(
        entry: entry,
        renderedContent: rendered,
        tokens: estimateTokens(rendered),
        triggerReason: reason,
      );
      if (!entry.preventRecursion) {
        recursionBuffer.writeln(rendered);
      }
      if (!isSticky) {
        if (entry.sticky > 0) sticky[entry.id] = entry.sticky;
        if (entry.cooldown > 0) cooldown[entry.id] = entry.cooldown;
      }
    }

    // 第 0 轮：常驻 + 黏性延续 + 基础扫描文本命中。
    for (final entry in candidates) {
      if (entry.delay > 0 && req.totalMessageCount < entry.delay) continue;

      if (entry.constant) {
        if (passProbability(entry)) {
          activate(entry, '常驻', isSticky: false);
        }
        continue;
      }

      if ((sticky[entry.id] ?? 0) > 0) {
        activate(entry, '黏性延续', isSticky: true);
        continue;
      }

      if ((cooldown[entry.id] ?? 0) > 0) continue;

      final haystack = buildBaseHaystack(entry);
      final hitKey = _matchEntry(haystack, entry);
      if (hitKey != null && passProbability(entry)) {
        activate(entry, '命中：$hitKey', isSticky: false);
      }
    }

    // 第 1..N 轮：递归扫描（已激活条目的正文去触发其他条目）。
    if (req.recursiveScanning && req.maxRecursionSteps > 0) {
      for (var step = 0; step < req.maxRecursionSteps; step++) {
        final recText = recursionBuffer.toString();
        if (recText.trim().isEmpty) break;
        recursionBuffer.clear();
        var addedAny = false;
        for (final entry in candidates) {
          if (activatedMap.containsKey(entry.id)) continue;
          if (entry.constant || entry.excludeRecursion) continue;
          if (entry.delay > 0 && req.totalMessageCount < entry.delay) continue;
          if ((cooldown[entry.id] ?? 0) > 0) continue;

          final baseHaystack = buildBaseHaystack(entry);
          final combinedHaystack = '$baseHaystack\n$recText';
          final hitKey = _matchEntry(
            recText,
            entry,
            secondaryHaystack: combinedHaystack,
          );
          if (hitKey != null && passProbability(entry)) {
            activate(entry, '递归命中：$hitKey', isSticky: false);
            addedAny = true;
          }
        }
        if (!addedAny) break;
      }
    }

    // 预算裁剪：按 insertionOrder 降序保留高优先级（order 更大优先保留，对齐 ST 习惯），
    // `constant` 且 `ignoreBudget` 永不裁剪。最终输出按 insertionOrder 升序排布。
    final budget = req.tokenBudget;
    final selected = <ActivatedLoreEntry>[];
    var used = 0;
    var truncated = false;

    final byPriority = activatedMap.values.toList()
      ..sort((a, b) {
        if (a.entry.ignoreBudget != b.entry.ignoreBudget) {
          return a.entry.ignoreBudget ? -1 : 1;
        }
        if (a.entry.constant != b.entry.constant) {
          return a.entry.constant ? -1 : 1;
        }
        return b.entry.insertionOrder.compareTo(a.entry.insertionOrder);
      });

    for (final item in byPriority) {
      if (item.entry.ignoreBudget || budget <= 0 || used + item.tokens <= budget) {
        selected.add(item);
        used += item.tokens;
      } else {
        truncated = true;
      }
    }

    selected.sort((a, b) {
      final byOrder = a.entry.insertionOrder.compareTo(b.entry.insertionOrder);
      return byOrder != 0 ? byOrder : a.entry.uid.compareTo(b.entry.uid);
    });

    return WorldInfoResult(
      activated: selected,
      nextTimedEffects: StTimedEffectState(
        stickyRemaining: sticky,
        cooldownRemaining: cooldown,
      ),
      usedTokens: used,
      budgetTokens: budget,
      truncated: truncated,
    );
  }

  /// 命中则返回触发的主关键词描述，否则返回 null。
  ///
  /// 递归扫描时 [secondaryHaystack] 为「基础扫描区 + 递归区」并集，确保
  /// `NOT ANY` / `NOT ALL` 排除词不会被单轮递归区绕过。
  static String? _matchEntry(
    String haystack,
    StLoreEntry entry, {
    String? secondaryHaystack,
  }) {
    if (haystack.isEmpty || entry.keys.isEmpty) return null;
    String? matchedPrimary;
    for (final key in entry.keys) {
      if (_matchKey(haystack, key, entry)) {
        matchedPrimary = key.trim();
        break;
      }
    }
    if (matchedPrimary == null) return null;

    if (!entry.selective || entry.secondaryKeys.isEmpty) {
      return matchedPrimary;
    }

    final secKeys = [
      for (final k in entry.secondaryKeys)
        if (k.trim().isNotEmpty) k,
    ];
    if (secKeys.isEmpty) return matchedPrimary;

    final secTarget = secondaryHaystack ?? haystack;
    var hits = 0;
    for (final k in secKeys) {
      if (_matchKey(secTarget, k, entry)) hits++;
    }

    final pass = switch (entry.selectiveLogic) {
      StSelectiveLogic.andAny => hits > 0,
      StSelectiveLogic.andAll => hits == secKeys.length,
      StSelectiveLogic.notAny => hits == 0,
      StSelectiveLogic.notAll => hits < secKeys.length,
    };
    return pass ? matchedPrimary : null;
  }

  static bool _matchKey(String haystack, String rawKey, StLoreEntry entry) {
    final key = rawKey.trim();
    if (key.isEmpty) return false;

    // 显式 `/pattern/flags` 字面量或条目开启 `useRegex` 时走正则。
    final looksLiteral =
        key.length >= 2 && key.startsWith('/') && key.lastIndexOf('/') > 0;
    if (entry.useRegex || looksLiteral) {
      final compiled = RegexPipeline.compileJsRegex(key);
      if (compiled != null) return compiled.regex.hasMatch(haystack);
    }

    if (entry.matchWholeWords && _isAsciiWord(key)) {
      final rx = RegExp(
        r'\b' + RegExp.escape(key) + r'\b',
        caseSensitive: entry.caseSensitive,
      );
      return rx.hasMatch(haystack);
    }

    if (entry.caseSensitive) return haystack.contains(key);
    return haystack.toLowerCase().contains(key.toLowerCase());
  }

  static bool _isAsciiWord(String s) =>
      RegExp(r'^[A-Za-z0-9_ ]+$').hasMatch(s);
}
