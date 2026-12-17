import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../chrome.dart';
import '../theme.dart';
import 'draft_binding.dart';
import 'glyphs.dart';
import 'press_scale.dart';

/// 去掉 Dart 异常的英文前缀，展示干净中文。
String cleanError(Object error) {
  var s = error.toString().trim();
  for (final prefix in const [
    'Bad state: ',
    'Invalid argument(s): ',
    'FormatException: ',
    'Exception: ',
  ]) {
    if (s.startsWith(prefix)) {
      s = s.substring(prefix.length).trim();
    }
  }
  return s;
}

void showFrostedToast(
  BuildContext context,
  String message, {
  BannerLevel level = BannerLevel.info,
}) {
  if (message.trim().isEmpty) return;
  BannerHost.maybeOf(context)?.show(message, level: level);
}

Future<bool?> showFrostedConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmText = '确定',
  String cancelText = '取消',
  bool destructive = false,
}) {
  return showFloatingDialog<bool>(
    context: context,
    child: AlertDialog(
      title: title,
      destructive: destructive,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelText),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmText),
        ),
      ],
      child: message == null
          ? null
          : Text(
              message,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.scheme.onSurfaceVariant),
            ),
    ),
  );
}

Future<String?> showFrostedInputDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  bool multiline = false,
  String confirmText = '确定',
  String? draftKey,
}) {
  return showFloatingDialog<String>(
    context: context,
    child: _FrostedInputDialog(
      title: title,
      initial: initial,
      hint: hint,
      multiline: multiline,
      confirmText: confirmText,
      draftKey: draftKey,
    ),
  );
}

class _FrostedInputDialog extends StatefulWidget {
  const _FrostedInputDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.multiline,
    required this.confirmText,
    this.draftKey,
  });

  final String title;
  final String initial;
  final String hint;
  final bool multiline;
  final String confirmText;
  final String? draftKey;

  @override
  State<_FrostedInputDialog> createState() => _FrostedInputDialogState();
}

class _FrostedInputDialogState extends State<_FrostedInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  TextDraftBinding? _draft;

  @override
  void initState() {
    super.initState();
    if (widget.draftKey != null && widget.draftKey!.trim().isNotEmpty) {
      _draft = TextDraftBinding(
        store: draftStoreOf(context),
        key: widget.draftKey,
        controller: _controller,
        baseline: widget.initial,
        onChanged: () {
          if (mounted) setState(() {});
        },
      );
    }
  }

  @override
  void dispose() {
    _draft?.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _cancel() {
    _draft?.clearAndDetach();
    Navigator.of(context).pop();
  }

  void _submit() {
    _draft?.clearAndDetach();
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return AlertDialog(
      title: widget.title,
      hasFields: true,
      actions: [
        TextButton(onPressed: _cancel, child: const Text('取消')),
        TextButton(onPressed: _submit, child: Text(widget.confirmText)),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (draft != null && draft.restored) ...[
            DraftRestoredBanner(
              onRestore: () {
                draft.restoreBaseline();
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _controller,
            autofocus: true,
            minLines: widget.multiline ? 4 : 1,
            maxLines: widget.multiline ? 10 : 1,
            keyboardType: widget.multiline ? TextInputType.multiline : null,
            textInputAction: widget.multiline
                ? TextInputAction.newline
                : TextInputAction.done,
            decoration: InputDecoration(hintText: widget.hint),
            onSubmitted: widget.multiline ? null : (_) => _submit(),
          ),
        ],
      ),
    );
  }
}

class FrostedChoice<T> {
  const FrostedChoice({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
    this.selected = false,
    this.destructive = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final Widget? leading;
  final bool selected;
  final bool destructive;
}

/// 统一超椭圆按压面：封装 prism_ui 的 PressSurface。
class FrostedTapSurface extends StatelessWidget {
  const FrostedTapSurface({
    super.key,
    required this.child,
    this.onPressed,
    this.onLongPress,
    this.radius = AppCorner.md,
    this.fill = const Color(0x00000000),
    this.pill = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final double radius;
  final Color fill;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final shape = AppShape.all(context.corner(pill ? AppCorner.full : radius));
    Widget inner = PressSurface(
      fill: fill,
      shape: shape,
      onPressed: onPressed,
      child: child,
    );
    if (onLongPress != null) {
      inner = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: inner,
      );
    }
    return inner;
  }
}

/// 可点击的列表行：严格使用超椭圆形状，无裸 Material Border。
class FrostedListRow extends StatelessWidget {
  const FrostedListRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onPressed,
    this.onLongPress,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final row = ListRow(
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
    );
    Widget inner = onPressed == null
        ? row
        : PressSurface(
            fill: const Color(0x00000000),
            shape: AppShape.none,
            onPressed: onPressed,
            child: row,
          );
    if (onLongPress != null) {
      inner = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: inner,
      );
    }
    return inner;
  }
}

/// 选项列表弹窗。
Future<T?> showFrostedChoices<T>(
  BuildContext context, {
  required String title,
  required List<FrostedChoice<T>> choices,
}) {
  return showFloatingDialog<T>(
    context: context,
    child: AlertDialog(
      title: title,
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in choices)
            FrostedTapSurface(
              onPressed: () => Navigator.of(context).pop(c.value),
              radius: AppCorner.md,
              fill: c.selected
                  ? context.scheme.primary.withValues(alpha: 0.12)
                  : const Color(0x00000000),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    if (c.leading != null) ...[
                      c.leading!,
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.label,
                            style: AppTextStyle.body
                                .of(context)
                                .copyWith(
                                  color: c.destructive
                                      ? context.scheme.error
                                      : context.scheme.onSurface,
                                  fontWeight: c.selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                          ),
                          if (c.subtitle != null && c.subtitle!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              c.subtitle!,
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(
                                    color: context.scheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (c.selected)
                      GlyphIcon(
                        Glyphs.check,
                        size: 18,
                        color: context.scheme.primary,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class FrostedBlurBar extends StatelessWidget {
  const FrostedBlurBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final tint = SurfaceLevel.page.colorOf(scheme);
    final blur = context.select<FotextSettings, bool>((s) => s.blurEffects);
    if (!blur) return ColoredBox(color: tint, child: child);
    // sigma 12 在高分屏上保持柔和毛玻璃感，同时显著降低逐帧回读模糊开销。
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: ColoredBox(
            color: tint.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.72 : 0.76,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 顶栏的液态玻璃壳：与底栏共用同一套档位、风格、磨砂与折射。
class FrostedGlassBar extends StatelessWidget {
  const FrostedGlassBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final (
      :liquidGlass,
      :blurEffects,
      :dockGlassStyle,
      :dockFrostAmount,
      :dockRefractionAmount,
      :topBarGlassEdge,
    ) = context
        .select<
          FotextSettings,
          ({
            LiquidGlassLevel liquidGlass,
            bool blurEffects,
            DockGlassPreset dockGlassStyle,
            double dockFrostAmount,
            double dockRefractionAmount,
            bool topBarGlassEdge,
          })
        >(
          (s) => (
            liquidGlass: s.liquidGlass,
            blurEffects: s.blurEffects,
            dockGlassStyle: s.dockGlassStyle,
            dockFrostAmount: s.dockFrostAmount,
            dockRefractionAmount: s.dockRefractionAmount,
            topBarGlassEdge: s.topBarGlassEdge,
          ),
        );
    final glassHost = LiquidGlassScope.of(context);
    if (!glassHost || !blurEffects || liquidGlass == LiquidGlassLevel.off) {
      return FrostedBlurBar(child: child);
    }
    final scheme = context.scheme;
    final base = dockGlassStyle == DockGlassPreset.crystal
        ? LiquidGlassStyle.crystalBar(
            scheme,
            frost: dockFrostAmount,
            refraction: dockRefractionAmount,
            haze: 0.45,
            hazeBlur: 12,
          )
        : LiquidGlassStyle.pill(scheme);
    final style = topBarGlassEdge ? base : base.withoutEdge();
    return RepaintBoundary(
      child: LiquidGlass(
        style: style,
        borderRadius: BorderRadius.zero,
        shadows: [
          BoxShadow(
            color: scheme.shadow.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.22 : 0.08,
            ),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
        child: child,
      ),
    );
  }
}

/// 可滑出隐藏的栏壳：完全移出视口后自动 [Offstage]，把内部合成层撤掉。
class FrostedSlideHidden extends StatefulWidget {
  const FrostedSlideHidden({
    super.key,
    required this.hidden,
    required this.child,
    this.offset = const Offset(0, -1),
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
  });

  final bool hidden;
  final Widget child;
  final Offset offset;
  final Duration duration;
  final Curve curve;

  @override
  State<FrostedSlideHidden> createState() => _FrostedSlideHiddenState();
}

class _FrostedSlideHiddenState extends State<FrostedSlideHidden> {
  late bool _offstage = widget.hidden;

  @override
  void didUpdateWidget(covariant FrostedSlideHidden oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hidden && _offstage) {
      _offstage = false;
    } else if (widget.hidden &&
        widget.duration == Duration.zero &&
        !_offstage) {
      _offstage = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: _offstage,
      child: AnimatedSlide(
        offset: widget.hidden ? widget.offset : Offset.zero,
        duration: widget.duration,
        curve: widget.curve,
        onEnd: () {
          if (widget.hidden && !_offstage && mounted) {
            setState(() => _offstage = true);
          }
        },
        child: widget.child,
      ),
    );
  }
}

class FrostedAppBar extends StatelessWidget implements PreferredSizeWidget {
  const FrostedAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.titleTextStyle,
    this.titleSpacing,
    this.toolbarHeight,
    this.centerTitle = false,
    this.hidden = false,
    this.bindChrome = false,
    this.hiddenListenable,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final TextStyle? titleTextStyle;

  /// 标题与 leading / actions 之间的间距；不传时用默认值（16dp）。
  final double? titleSpacing;
  final double? toolbarHeight;
  final bool centerTitle;
  final bool hidden;

  /// 为 true 时内部自动订阅 [ChromeController.hidden]。
  final bool bindChrome;

  /// 页内局部隐藏状态监听，切换显隐时只重建顶栏本身。
  final ValueListenable<bool>? hiddenListenable;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight ?? pageToolbarHeight);

  Widget _wrapHidden(BuildContext context, bool isHidden, Widget bar) {
    final disabled = context.disableAnimations;
    return IgnorePointer(
      ignoring: isHidden,
      child: FrostedSlideHidden(
        hidden: isHidden,
        duration: disabled ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: bar,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bar = FrostedGlassBar(
      child: AppBar(
        leading: leading,
        title: title,
        actions: actions,
        centerTitle: centerTitle,
        titleSpacing: titleSpacing,
        titleTextStyle: titleTextStyle,
        toolbarHeight: toolbarHeight,
        clipBehavior: Clip.none,
      ),
    );
    final listenable = hiddenListenable;
    if (listenable != null) {
      return ValueListenableBuilder<bool>(
        valueListenable: listenable,
        child: bar,
        builder: (context, isHidden, child) =>
            _wrapHidden(context, isHidden, child!),
      );
    }
    final isHidden = bindChrome
        ? context.select<ChromeController, bool>((c) => c.hidden) &&
              context.select<FotextSettings, bool>((s) => s.autoHideBars)
        : hidden;
    return _wrapHidden(context, isHidden, bar);
  }
}

/// 上下栏滑动隐藏触发器（带方向累积迟滞防抖，消除手指微抖造成的抽搐）。
class ChromeScrollListener extends StatefulWidget {
  const ChromeScrollListener({
    super.key,
    required this.onHiddenChanged,
    required this.child,
    this.hideAfterPixels = 240.0,
    this.enabled = true,
  });

  final ValueChanged<bool> onHiddenChanged;
  final Widget child;
  final double hideAfterPixels;
  final bool enabled;

  @override
  State<ChromeScrollListener> createState() => _ChromeScrollListenerState();
}

class _ChromeScrollListenerState extends State<ChromeScrollListener> {
  static const _hideThreshold = 24.0;
  static const _showThreshold = -16.0;

  double _lastPixels = 0;
  double _scrollAccum = 0;

  @override
  void didUpdateWidget(ChromeScrollListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _scrollAccum = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onHiddenChanged(false);
      });
    }
  }

  bool _onNotification(ScrollNotification notification) {
    if (!widget.enabled) {
      _scrollAccum = 0;
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      _lastPixels = notification.metrics.pixels;
      _scrollAccum = 0;
    } else if (notification is ScrollUpdateNotification) {
      final metrics = notification.metrics;
      final pixels = metrics.pixels;
      final delta = notification.scrollDelta ?? (pixels - _lastPixels);
      _lastPixels = pixels;
      if (pixels <= 8) {
        _scrollAccum = 0;
        widget.onHiddenChanged(false);
        return false;
      }
      if (pixels < metrics.minScrollExtent ||
          pixels > metrics.maxScrollExtent) {
        _scrollAccum = 0;
        return false;
      }
      if ((delta > 0 && _scrollAccum < 0) || (delta < 0 && _scrollAccum > 0)) {
        _scrollAccum = 0;
      }
      _scrollAccum += delta;
      if (_scrollAccum > _hideThreshold && pixels > widget.hideAfterPixels) {
        _scrollAccum = 0;
        widget.onHiddenChanged(true);
      } else if (_scrollAccum < _showThreshold) {
        _scrollAccum = 0;
        widget.onHiddenChanged(false);
      }
    } else if (notification is ScrollEndNotification) {
      _scrollAccum = 0;
      if (notification.metrics.pixels <= 8) {
        widget.onHiddenChanged(false);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onNotification,
      child: widget.child,
    );
  }
}

class FrostedPage extends StatelessWidget {
  const FrostedPage({
    super.key,
    required this.title,
    required this.body,
    this.titleWidget,
    this.actions = const [],
    this.leading,
    this.foot,
    this.footActions,
    this.footHidden = false,
    this.centerTitle = false,
    this.hidden = false,
    this.hiddenListenable,
    this.resizeToAvoidBottomInset,
  });

  final String title;

  /// 顶栏标题的富版本；给了就不再用 [title] 起纯文本。
  final Widget? titleWidget;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? foot;
  final Widget? footActions;

  /// 把 [foot] 移出视野而不改变 body 的布局位置。
  final bool footHidden;
  final bool centerTitle;
  final bool hidden;

  /// 局部驱动顶栏与底栏同步滑出隐藏。
  final ValueListenable<bool>? hiddenListenable;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    return PrismScaffold(
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      bar: FrostedAppBar(
        leading: leading ?? const FrostedBackButton(),
        title:
            titleWidget ??
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        titleTextStyle: AppTextStyle.title3
            .of(context)
            .copyWith(
              color: context.scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
        actions: actions,
        centerTitle: centerTitle,
        hidden: hidden,
        hiddenListenable: hiddenListenable,
      ),
      body: body,
      foot: foot,
      footHidden: footHidden,
      footActions: footActions,
    );
  }
}

class FrostedBackButton extends StatelessWidget {
  const FrostedBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      tooltip: '返回',
      icon: const GlyphIcon(Glyphs.chevronBack, size: 24),
    );
  }
}

double pageTopInset(BuildContext context) => context.appBarInset + 8;

/// 底部导航占掉的高度：手机是悬浮底栏，平板是左侧侧栏（底部只剩手势条）。
double shellBottomInset(BuildContext context) => context.usesNavigationRail
    ? MediaQuery.paddingOf(context).bottom
    : NavigationDock.insetOf(context);

double pageBottomInset(BuildContext context) => shellBottomInset(context) + 24;

/// 遵循 SurfaceLevel 递增规则的超椭圆卡片。
class FrostedCard extends StatelessWidget {
  const FrostedCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onPressed,
    this.onLongPress,
    this.fill,
    this.radius = AppCorner.lg,
    this.pressScale = 0.985,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final Color? fill;
  final double radius;
  final double pressScale;

  @override
  Widget build(BuildContext context) {
    final nextLevel = context.surfaceLevel.next;
    final bg = fill ?? nextLevel.colorOf(context.scheme);
    final padded = SurfaceScope(
      level: nextLevel,
      child: Padding(padding: padding, child: child),
    );
    final inner = RepaintBoundary(
      child: onPressed != null || onLongPress != null
          ? FrostedTapSurface(
              fill: bg,
              radius: radius,
              onPressed: onPressed,
              onLongPress: onLongPress,
              child: padded,
            )
          : Container(
              decoration: ShapeDecoration(
                color: bg,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(context.corner(radius)),
                ),
              ),
              child: padded,
            ),
    );
    if (onPressed == null && onLongPress == null) return inner;
    return PressScale(scale: pressScale, child: inner);
  }
}

class FrostedTag extends StatelessWidget {
  const FrostedTag({
    super.key,
    required this.label,
    this.color,
    this.backgroundColor,
    this.icon,
  });

  final String label;
  final Color? color;
  final Color? backgroundColor;
  final Glyph? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final fg = color ?? scheme.primary;
    final bg = backgroundColor ?? fg.withValues(alpha: 0.12);
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.caption2
          .of(context)
          .copyWith(color: fg, fontWeight: FontWeight.w600),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: ShapeDecoration(
        color: bg,
        shape: AppShape.all(context.corner(AppCorner.xs)),
      ),
      child: icon == null
          ? text
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text),
                const SizedBox(width: 2),
                GlyphIcon(icon!, size: 10, color: fg),
              ],
            ),
    );
  }
}

class FrostedEmpty extends StatelessWidget {
  const FrostedEmpty({
    super.key,
    required this.title,
    this.message,
    this.icon = FrostedGlyphs.home,
    this.action,
  });

  final String title;
  final String? message;
  final Glyph icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              icon,
              size: 40,
              color: context.scheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextStyle.headline
                  .of(context)
                  .copyWith(
                    color: context.scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            if (message != null && message!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: context.scheme.onSurfaceVariant),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class FrostedLoading extends StatelessWidget {
  const FrostedLoading({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ActivityIndicator(size: 24),
          if (label != null) ...[
            const SizedBox(height: 10),
            Text(
              label!,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class FrostedSectionTitle extends StatelessWidget {
  const FrostedSectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      text,
      style: AppTextStyle.footnote
          .of(context)
          .copyWith(
            color: context.scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
    );
    if (trailing == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
        child: label,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 12, 6),
      child: Row(
        children: [
          Expanded(child: label),
          trailing!,
        ],
      ),
    );
  }
}

class FrostedSettingsGroup extends StatelessWidget {
  const FrostedSettingsGroup({super.key, required this.children, this.fill});

  final List<Widget> children;

  /// 分组卡片的底色；不传时跟平台层级走（不透明）。
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: FrostedCard(
        padding: EdgeInsets.zero,
        fill: fill,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              children[i],
              if (i < children.length - 1)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Container(
                    height: 0.5,
                    color: context.scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
