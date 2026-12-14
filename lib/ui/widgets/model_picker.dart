import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../theme.dart';
import 'common.dart';

/// 从一家的全量模型清单里挑「我要用的那几个」。
///
/// 拉取接口动辄回一百多个型号（Command Code 107 个、OpenCode Zen 上百个），
/// 直接全塞进「使用列表」的话，三路任务分工那边会滚不完。所以拉取只负责
/// 把候选拿回来，勾选这一步交给作者：确认后 [ProviderConfig.models] 就是
/// 勾中的那些，剩下的留在下一次拉取里再挑。
class ModelPickerSheet extends StatefulWidget {
  const ModelPickerSheet({
    super.key,
    required this.title,
    required this.all,
    required this.selected,
  });

  /// 弹层标题，一般是服务商名。
  final String title;

  /// 拉回来的全量清单。
  final List<String> all;

  /// 当前已经在用的那些。
  final List<String> selected;

  /// 打开弹层；返回勾中的清单，取消返回 null。
  static Future<List<String>?> show(
    BuildContext context, {
    required String title,
    required List<String> all,
    required List<String> selected,
  }) {
    return showSnapSheet<List<String>>(
      context,
      builder: (sheetContext, _) =>
          ModelPickerSheet(title: title, all: all, selected: selected),
    );
  }

  @override
  State<ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<ModelPickerSheet> {
  late final TextEditingController _search = TextEditingController();
  late final Set<String> _checked = {
    // 已选的留在清单里；拉取回来的清单里没有的旧型号也要能取消勾选，
    // 所以「已选」先并进候选，确认后再按勾选结果写回。
    ...widget.selected,
  };
  late final List<String> _all = [
    ...widget.selected,
    ...widget.all.where((m) => !widget.selected.contains(m)),
  ];

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _visible {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _all;
    return _all
        .where((m) => m.toLowerCase().contains(q))
        .toList(growable: false);
  }

  void _toggle(String model) {
    setState(() {
      if (!_checked.remove(model)) _checked.add(model);
    });
  }

  void _selectAllVisible() {
    setState(() => _checked.addAll(_visible));
  }

  void _clearAll() => setState(_checked.clear);

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final checkedCount = _checked.length;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.78,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '选择要用的模型',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.title} · 共 ${_all.length} 个 · 已选 $checkedCount',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const GlyphIcon(Glyphs.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: '关闭',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: '搜索型号，例如 claude / kimi / qwen',
                prefixIcon: GlyphIcon(
                  Glyphs.search,
                  size: 16,
                  color: context.inkTertiary,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                _MiniButton(label: '全选本页', onTap: _selectAllVisible),
                const SizedBox(width: 8),
                _MiniButton(label: '清空', onTap: _clearAll),
                const Spacer(),
                Text(
                  '${visible.length} 个匹配',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkTertiary),
                ),
              ],
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      '没有匹配的型号',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: context.inkTertiary),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final model = visible[index];
                      return _ModelRow(
                        model: model,
                        checked: _checked.contains(model),
                        onTap: () => _toggle(model),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      checkedCount == 0
                          ? '一个都没选：使用列表会空掉'
                          : '确认后只保留这 $checkedCount 个',
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(
                            color: checkedCount == 0
                                ? context.scheme.error
                                : context.inkSecondary,
                          ),
                    ),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(
                      _all.where(_checked.contains).toList(growable: false),
                    ),
                    child: const Text('用这些'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.model,
    required this.checked,
    required this.onTap,
  });

  final String model;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 带组织前缀的型号（vendor/model）把 vendor 压暗，扫起来更快。
    final slash = model.indexOf('/');
    final vendor = slash > 0 ? model.substring(0, slash) : '';
    final name = slash > 0 ? model.substring(slash + 1) : model;
    return FrostedTapSurface(
      radius: AppCorner.sm,
      onPressed: onTap,
      fill: checked
          ? context.accent.withValues(alpha: 0.1)
          : const Color(0x00000000),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
        child: Row(
          children: [
            _Box(checked: checked),
            const SizedBox(width: 10),
            Expanded(
              child: RichText(
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: AppTextStyle.subheadline
                      .of(context)
                      .copyWith(
                        color: context.ink,
                        fontWeight: checked ? FontWeight.w600 : FontWeight.w400,
                      ),
                  children: [
                    if (vendor.isNotEmpty)
                      TextSpan(
                        text: '$vendor/',
                        style: TextStyle(color: context.inkTertiary),
                      ),
                    TextSpan(text: name),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 手绘的复选框：prism_ui 没有独立 Checkbox，用超椭圆方框 + 勾号拼一个。
class _Box extends StatelessWidget {
  const _Box({required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: ShapeDecoration(
        color: checked ? context.accent : const Color(0x00000000),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(context.corner(AppCorner.xs)),
          side: BorderSide(
            color: checked ? context.accent : context.scheme.outline,
            width: 1.4,
          ),
        ),
      ),
      child: checked
          ? GlyphIcon(Glyphs.check, size: 14, color: context.scheme.onPrimary)
          : null,
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FrostedTapSurface(
      pill: true,
      onPressed: onTap,
      fill: context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: AppTextStyle.caption2
              .of(context)
              .copyWith(color: context.inkSecondary),
        ),
      ),
    );
  }
}
