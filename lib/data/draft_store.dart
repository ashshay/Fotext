import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// AI 流式生成期间的本地检查点（约每 0.5 秒节流落盘，断流 / 停机后可恢复）。
class GenerationCheckpoint {
  const GenerationCheckpoint({
    required this.scopeKey,
    required this.text,
    this.reasoning = '',
    this.kind = '',
    this.model = '',
    this.interrupted = true,
    this.reason = '',
    this.updatedAt = 0,
  });

  final String scopeKey;
  final String text;
  final String reasoning;
  final String kind;
  final String model;
  final bool interrupted;
  final String reason;
  final int updatedAt;

  bool get isEmpty => text.trim().isEmpty && reasoning.trim().isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'scopeKey': scopeKey,
    'text': text,
    'reasoning': reasoning,
    'kind': kind,
    'model': model,
    'interrupted': interrupted,
    'reason': reason,
    'updatedAt': updatedAt,
  };

  static GenerationCheckpoint? fromJson(Map<String, Object?> json) {
    final scopeKey = '${json['scopeKey'] ?? ''}'.trim();
    if (scopeKey.isEmpty) return null;
    return GenerationCheckpoint(
      scopeKey: scopeKey,
      text: '${json['text'] ?? ''}',
      reasoning: '${json['reasoning'] ?? ''}',
      kind: '${json['kind'] ?? ''}',
      model: '${json['model'] ?? ''}',
      interrupted: json['interrupted'] != false,
      reason: '${json['reason'] ?? ''}',
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 轻量文本框输入草稿持久化仓库（基于 [SharedPreferences]）。
///
/// 用来保护尚未点「保存 / 发送」的输入框内容：意外点到弹层外关闭、系统回收、
/// 切后台或返回后再次打开同一输入框时自动恢复，并在提交、保存或恢复基线后清理。
///
/// 敏感字段（如 API Key）与搜索过滤框不应写入这里。
class TextDraftStore extends ChangeNotifier {
  TextDraftStore(this._prefs, {bool enabled = true}) : _enabled = enabled;

  final SharedPreferences _prefs;

  /// 所有草稿键的统一前缀，避免与普通设置项冲突。
  static const String keyPrefix = 'fotext.draft.';

  /// AI 生成断流检查点键前缀（独立于用户「自动保存输入草稿」开关，始终保护生成中途产物）。
  static const String checkpointPrefix = 'fotext.gen_ckpt.';

  /// 单条草稿字符数上限，避免把超大粘贴文本塞进 SharedPreferences XML。
  static const int maxChars = 200000;

  bool _enabled;
  final Set<VoidCallback> _flushers = <VoidCallback>{};

  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
  }

  /// 当前已缓存的草稿条数。
  int get count {
    var total = 0;
    for (final key in _prefs.getKeys()) {
      if (key.startsWith(keyPrefix)) total++;
    }
    return total;
  }

  String _fullKey(String key) => '$keyPrefix$key';

  /// 读取单字段草稿；关闭自动保存或不存在时返回 null。
  String? read(String key) {
    if (!_enabled || key.trim().isEmpty) return null;
    return _prefs.getString(_fullKey(key));
  }

  /// 写入单字段草稿。若与 [baseline] 一致（未提供 [baseline] 时为空串），则删除草稿。
  Future<void> write(String key, String value, {String? baseline}) async {
    if (!_enabled || key.trim().isEmpty) return;
    final matchesBaseline = baseline != null
        ? value == baseline
        : value.isEmpty;
    if (matchesBaseline) {
      await remove(key);
      return;
    }
    if (value.length > maxChars) return;
    final full = _fullKey(key);
    final existed = _prefs.containsKey(full);
    if (_prefs.getString(full) == value) return;
    await _prefs.setString(full, value);
    if (!existed) notifyListeners();
  }

  /// 读取多字段表单草稿；解析失败或关闭时返回 null。
  Map<String, String>? readMap(String key) {
    final raw = read(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return <String, String>{
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } on Object {
      return null;
    }
  }

  /// 写入多字段表单草稿；若所有字段与 [baseline] 一致，则删除草稿。
  Future<void> writeMap(
    String key,
    Map<String, String> values, {
    Map<String, String>? baseline,
  }) async {
    if (!_enabled || key.trim().isEmpty) return;
    if (baseline != null && _sameMap(values, baseline)) {
      await remove(key);
      return;
    }
    if (baseline == null && values.values.every((v) => v.isEmpty)) {
      await remove(key);
      return;
    }
    final encoded = jsonEncode(values);
    if (encoded.length > maxChars) return;
    final full = _fullKey(key);
    final existed = _prefs.containsKey(full);
    if (_prefs.getString(full) == encoded) return;
    await _prefs.setString(full, encoded);
    if (!existed) notifyListeners();
  }

  /// 删除单条草稿。
  Future<void> remove(String key) async {
    if (key.trim().isEmpty) return;
    final full = _fullKey(key);
    if (!_prefs.containsKey(full)) return;
    await _prefs.remove(full);
    notifyListeners();
  }

  /// 删除所有以 [prefix]（不含全局前缀）开头的草稿。
  Future<void> removeByPrefix(String prefix) async {
    final fullPrefix = _fullKey(prefix);
    final targets = _prefs
        .getKeys()
        .where((k) => k.startsWith(fullPrefix))
        .toList(growable: false);
    if (targets.isEmpty) return;
    for (final k in targets) {
      await _prefs.remove(k);
    }
    notifyListeners();
  }

  /// 删除所有键中包含指定片段的草稿与 AI 生成检查点（用于删章 / 删书时清理残留）。
  Future<void> removeContaining(String token) async {
    if (token.isEmpty) return;
    final targets = _prefs
        .getKeys()
        .where(
          (k) =>
              (k.startsWith(keyPrefix) || k.startsWith(checkpointPrefix)) &&
              k.contains(token),
        )
        .toList(growable: false);
    if (targets.isEmpty) return;
    for (final k in targets) {
      await _prefs.remove(k);
    }
    notifyListeners();
  }

  /// 读取某作用域（如 `chapter:id`、`book_chat:id`、`tavern:id`）的 AI 生成检查点。
  GenerationCheckpoint? readCheckpoint(String scopeKey) {
    final trimmed = scopeKey.trim();
    if (trimmed.isEmpty) return null;
    final raw = _prefs.getString('$checkpointPrefix$trimmed');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final ckpt = GenerationCheckpoint.fromJson(
        decoded.cast<String, Object?>(),
      );
      if (ckpt == null || ckpt.isEmpty) return null;
      return ckpt;
    } on Object {
      return null;
    }
  }

  /// 写入 AI 生成检查点；内容为空时自动移除。
  Future<void> saveCheckpoint(GenerationCheckpoint checkpoint) async {
    final trimmed = checkpoint.scopeKey.trim();
    if (trimmed.isEmpty) return;
    if (checkpoint.isEmpty) {
      await removeCheckpoint(trimmed);
      return;
    }
    final encoded = jsonEncode(checkpoint.toJson());
    if (encoded.length > maxChars) return;
    final full = '$checkpointPrefix$trimmed';
    if (_prefs.getString(full) == encoded) return;
    await _prefs.setString(full, encoded);
  }

  /// 移除 AI 生成检查点。
  Future<void> removeCheckpoint(String scopeKey) async {
    final trimmed = scopeKey.trim();
    if (trimmed.isEmpty) return;
    final full = '$checkpointPrefix$trimmed';
    if (!_prefs.containsKey(full)) return;
    await _prefs.remove(full);
  }

  /// 清空全部输入草稿。
  Future<void> clearAll() => removeByPrefix('');

  /// 注册一个在应用切后台 / 即将退出时立刻落盘的回调。
  void registerFlusher(VoidCallback flusher) {
    _flushers.add(flusher);
  }

  void unregisterFlusher(VoidCallback flusher) {
    _flushers.remove(flusher);
  }

  /// 立刻触发所有活跃输入框 / 编辑页的落盘回调。
  void flushAll() {
    for (final flusher in List<VoidCallback>.of(_flushers)) {
      try {
        flusher();
      } on Object {
        // 单个页面正处于销毁边界时不影响其余输入框落盘。
      }
    }
  }

  /// 触发一次异步删除但不阻塞调用方。
  void removeLater(String key) => unawaited(remove(key));

  static bool _sameMap(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }
}
