import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/draft_store.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 从当前 [BuildContext] 安全获取 [TextDraftStore]；单测未注入设置时返回 null。
TextDraftStore? draftStoreOf(BuildContext context) {
  try {
    return Provider.of<FotextSettings>(context, listen: false).drafts;
  } on ProviderNotFoundException {
    return null;
  }
}

/// 将单个 [TextEditingController] 绑定到 [TextDraftStore]：
///
/// * 挂载时自动恢复上次未提交的草稿；
/// * 仅在文本真正变化时按防抖间隔落盘（移动光标不会触发写入）；
/// * 应用切后台与组件销毁前立刻冲刷未落盘的文本；
/// * 调用 [clearAndDetach] 表示已提交或用户显式取消，销毁时不再回写。
class TextDraftBinding {
  TextDraftBinding({
    required this.store,
    required String? key,
    required this.controller,
    String? baseline,
    this.debounce = const Duration(milliseconds: 400),
    this.onChanged,
  }) : _key = (key ?? '').trim().isEmpty ? null : key!.trim(),
       _baseline = baseline ?? controller.text {
    _restoreIfPresent();
    _lastText = controller.text;
    controller.addListener(_handleControllerChange);
    store?.registerFlusher(flush);
  }

  final TextDraftStore? store;
  final TextEditingController controller;
  final Duration debounce;
  final VoidCallback? onChanged;

  String? _key;
  String _baseline;
  String _lastText = '';
  Timer? _timer;
  bool _restored = false;
  bool _suppress = false;
  bool _detached = false;
  bool _disposed = false;

  /// 是否在挂载（或最近一次 [rebind]）时从本地恢复了草稿。
  bool get restored => _restored;

  /// 当前内容是否与基线不同（存在未提交的修改）。
  bool get isDirty => controller.text != _baseline;

  String get baseline => _baseline;

  void _restoreIfPresent() {
    final s = store;
    final k = _key;
    if (s == null || k == null) {
      _restored = false;
      return;
    }
    final saved = s.read(k);
    if (saved == null || saved == _baseline) {
      _restored = false;
      return;
    }
    _suppress = true;
    controller.value = TextEditingValue(
      text: saved,
      selection: TextSelection.collapsed(offset: saved.length),
    );
    _suppress = false;
    _restored = true;
  }

  void _handleControllerChange() {
    if (_suppress || _disposed) return;
    final current = controller.text;
    if (current == _lastText) return;
    _lastText = current;
    _detached = false;
    if (current == _baseline) {
      _restored = false;
      _timer?.cancel();
      _timer = null;
      final k = _key;
      if (store != null && k != null) {
        unawaited(store!.remove(k));
      }
      onChanged?.call();
      return;
    }
    _schedule();
    onChanged?.call();
  }

  void _schedule() {
    final s = store;
    if (s == null || _key == null || !s.enabled) return;
    _timer?.cancel();
    _timer = Timer(debounce, flush);
  }

  /// 立刻把当前内容写入（或与基线一致时移除）草稿存储。
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_detached || _disposed) return;
    final s = store;
    final k = _key;
    if (s == null || k == null || !s.enabled) return;
    unawaited(s.write(k, controller.text, baseline: _baseline));
  }

  /// 丢弃草稿并还原为 [baseline]。
  void restoreBaseline() {
    _timer?.cancel();
    _timer = null;
    _suppress = true;
    controller.value = TextEditingValue(
      text: _baseline,
      selection: TextSelection.collapsed(offset: _baseline.length),
    );
    _suppress = false;
    _lastText = _baseline;
    _restored = false;
    final k = _key;
    if (store != null && k != null) {
      unawaited(store!.remove(k));
    }
    onChanged?.call();
  }

  /// 用于即将关闭的弹层/页面：删除草稿，且在随后 [dispose] 时不再回写。
  void clearAndDetach() {
    _detached = true;
    _restored = false;
    _timer?.cancel();
    _timer = null;
    final k = _key;
    if (store != null && k != null) {
      unawaited(store!.remove(k));
    }
  }

  /// 用于长驻输入框（如聊天输入栏）：更新基线并清空旧草稿，后续继续自动保存。
  void resetBaseline(String nextBaseline, {bool clearDraft = true}) {
    _timer?.cancel();
    _timer = null;
    _baseline = nextBaseline;
    _lastText = controller.text;
    _restored = false;
    _detached = false;
    if (clearDraft) {
      final k = _key;
      if (store != null && k != null) {
        unawaited(store!.remove(k));
      }
    }
  }

  /// 切换到另一条草稿键（如聊天分叉、面板切换章节）。
  void rebind(String? nextKey, {required String baseline}) {
    final normalized = (nextKey ?? '').trim().isEmpty ? null : nextKey!.trim();
    if (normalized == _key && baseline == _baseline) return;
    flush();
    _key = normalized;
    _baseline = baseline;
    _detached = false;
    _suppress = true;
    controller.value = TextEditingValue(
      text: baseline,
      selection: TextSelection.collapsed(offset: baseline.length),
    );
    _suppress = false;
    _restoreIfPresent();
    _lastText = controller.text;
    onChanged?.call();
  }

  /// 必须在 [controller.dispose] 之前调用。
  void dispose() {
    if (_disposed) return;
    store?.unregisterFlusher(flush);
    if (!_detached) {
      flush();
    } else {
      _timer?.cancel();
      _timer = null;
    }
    _disposed = true;
    controller.removeListener(_handleControllerChange);
  }
}

/// 将多字段表单的一组 [TextEditingController] 绑定到同一条 JSON 草稿。
class FormDraftBinding {
  FormDraftBinding({
    required this.store,
    required this.key,
    required this.fields,
    Map<String, String>? baseline,
    this.debounce = const Duration(milliseconds: 400),
    this.onChanged,
  }) : _baseline =
           baseline ??
           <String, String>{
             for (final e in fields.entries) e.key: e.value.text,
           } {
    _restoreIfPresent();
    _lastValues = _snapshot();
    for (final entry in fields.entries) {
      void listener() => _handleFieldChange(entry.key);
      _listeners[entry.key] = listener;
      entry.value.addListener(listener);
    }
    store?.registerFlusher(flush);
  }

  final TextDraftStore? store;
  final String key;
  final Map<String, TextEditingController> fields;
  final Duration debounce;
  final VoidCallback? onChanged;

  final Map<String, String> _baseline;
  final Map<String, VoidCallback> _listeners = <String, VoidCallback>{};
  late Map<String, String> _lastValues;
  Timer? _timer;
  bool _restored = false;
  bool _suppress = false;
  bool _detached = false;
  bool _disposed = false;

  bool get restored => _restored;

  bool get isDirty {
    for (final entry in fields.entries) {
      if (entry.value.text != (_baseline[entry.key] ?? '')) return true;
    }
    return false;
  }

  Map<String, String> _snapshot() => <String, String>{
    for (final e in fields.entries) e.key: e.value.text,
  };

  void _restoreIfPresent() {
    final s = store;
    if (s == null || key.trim().isEmpty) return;
    final saved = s.readMap(key);
    if (saved == null || saved.isEmpty) return;
    var anyDiff = false;
    _suppress = true;
    for (final entry in fields.entries) {
      final restoredValue = saved[entry.key];
      if (restoredValue == null) continue;
      if (restoredValue != (_baseline[entry.key] ?? '')) {
        anyDiff = true;
      }
      entry.value.value = TextEditingValue(
        text: restoredValue,
        selection: TextSelection.collapsed(offset: restoredValue.length),
      );
    }
    _suppress = false;
    _restored = anyDiff;
  }

  void _handleFieldChange(String fieldKey) {
    if (_suppress || _disposed) return;
    final ctrl = fields[fieldKey];
    if (ctrl == null) return;
    final current = ctrl.text;
    if (current == _lastValues[fieldKey]) return;
    _lastValues[fieldKey] = current;
    _detached = false;
    if (!isDirty) {
      _restored = false;
      _timer?.cancel();
      _timer = null;
      if (store != null && key.trim().isNotEmpty) {
        unawaited(store!.remove(key));
      }
      onChanged?.call();
      return;
    }
    final s = store;
    if (s != null && key.trim().isNotEmpty && s.enabled) {
      _timer?.cancel();
      _timer = Timer(debounce, flush);
    }
    onChanged?.call();
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_detached || _disposed) return;
    final s = store;
    if (s == null || key.trim().isEmpty || !s.enabled) return;
    unawaited(s.writeMap(key, _snapshot(), baseline: _baseline));
  }

  void restoreBaseline() {
    _timer?.cancel();
    _timer = null;
    _suppress = true;
    for (final entry in fields.entries) {
      final base = _baseline[entry.key] ?? '';
      entry.value.value = TextEditingValue(
        text: base,
        selection: TextSelection.collapsed(offset: base.length),
      );
      _lastValues[entry.key] = base;
    }
    _suppress = false;
    _restored = false;
    if (store != null && key.trim().isNotEmpty) {
      unawaited(store!.remove(key));
    }
    onChanged?.call();
  }

  /// 用于保存成功但留在当前页的情况：把当前值设为新基线并清除草稿。
  void commitBaseline() {
    _timer?.cancel();
    _timer = null;
    _restored = false;
    _detached = false;
    for (final entry in fields.entries) {
      _baseline[entry.key] = entry.value.text;
      _lastValues[entry.key] = entry.value.text;
    }
    if (store != null && key.trim().isNotEmpty) {
      unawaited(store!.remove(key));
    }
  }

  /// 用于保存 / 删除 / 显式取消并关闭弹层或页面：清除草稿且销毁时不再回写。
  void clearAndDetach() {
    _detached = true;
    _restored = false;
    _timer?.cancel();
    _timer = null;
    if (store != null && key.trim().isNotEmpty) {
      unawaited(store!.remove(key));
    }
  }

  /// 必须在所有 [TextEditingController.dispose] 之前调用。
  void dispose() {
    if (_disposed) return;
    store?.unregisterFlusher(flush);
    if (!_detached) {
      flush();
    } else {
      _timer?.cancel();
      _timer = null;
    }
    _disposed = true;
    for (final entry in _listeners.entries) {
      fields[entry.key]?.removeListener(entry.value);
    }
    _listeners.clear();
  }
}

/// 当输入框自动恢复了上次未提交的草稿时展示的轻提示条（带一键还原）。
class DraftRestoredBanner extends StatelessWidget {
  const DraftRestoredBanner({
    super.key,
    required this.onRestore,
    this.label = '已恢复上次自动保存的内容',
    this.restoreLabel = '还原',
  });

  final VoidCallback onRestore;
  final String label;
  final String restoreLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
      decoration: ShapeDecoration(
        color: context.accent.withValues(alpha: 0.09),
        shape: AppShape.all(context.corner(AppCorner.md)),
      ),
      child: Row(
        children: [
          GlyphIcon(FotextGlyphs.history, size: 13, color: context.accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.accent, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 6),
          FrostedTapSurface(
            pill: true,
            onPressed: onRestore,
            fill: context.accent.withValues(alpha: 0.16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                restoreLabel,
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(
                      color: context.accent,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
