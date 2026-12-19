import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 监听垂直滚动列表：当列表已离开顶部且用户向上回滑时，在顶部弹出「回到顶部」胶囊按钮；
/// 点击平滑回到顶部，继续下滑或回到顶部附近后自动收起。
class ScrollBackToTopOverlay extends StatefulWidget {
  const ScrollBackToTopOverlay({
    super.key,
    required this.controller,
    required this.child,
    this.topOffset,
    this.hiddenChromeListenable,
    this.showAfterPixels = 180.0,
    this.hideBelowPixels = 60.0,
    this.upThreshold = 16.0,
    this.downThreshold = 24.0,
    this.label = '回到顶部',
  });

  final ScrollController controller;
  final Widget child;

  /// 胶囊距离顶部的偏移；不传时默认紧贴浮空顶栏下方（`pageTopInset(context) + 4`）。
  final double? topOffset;

  /// 当页面顶栏会随滚动隐藏时传入，顶栏隐藏态下胶囊自动上移紧贴状态栏下方。
  final ValueListenable<bool>? hiddenChromeListenable;
  final double showAfterPixels;
  final double hideBelowPixels;
  final double upThreshold;
  final double downThreshold;
  final String label;

  @override
  State<ScrollBackToTopOverlay> createState() => _ScrollBackToTopOverlayState();
}

class _ScrollBackToTopOverlayState extends State<ScrollBackToTopOverlay> {
  bool _visible = false;
  bool _jumpingToTop = false;
  double _lastPixels = 0;
  double _scrollAccum = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ScrollBackToTopOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _resetState();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _resetState() {
    _jumpingToTop = false;
    _scrollAccum = 0;
    _lastPixels = widget.controller.hasClients ? widget.controller.offset : 0;
    if (_visible) {
      setState(() => _visible = false);
    }
  }

  void _onControllerChanged() {
    if (!widget.controller.hasClients) return;
    final pixels = widget.controller.offset;
    if (pixels <= widget.hideBelowPixels && _visible) {
      _scrollAccum = 0;
      setState(() => _visible = false);
    }
  }

  void _setVisible(bool next) {
    if (_visible == next || !mounted) return;
    setState(() => _visible = next);
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (_jumpingToTop) return false;

    final metrics = notification.metrics;
    final pixels = metrics.pixels;

    if (notification is ScrollStartNotification) {
      _lastPixels = pixels;
      _scrollAccum = 0;
      return false;
    }

    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? (pixels - _lastPixels);
      _lastPixels = pixels;

      if (pixels <= widget.hideBelowPixels) {
        _scrollAccum = 0;
        _setVisible(false);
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

      if (_scrollAccum <= -widget.upThreshold &&
          pixels >= widget.showAfterPixels) {
        _scrollAccum = 0;
        _setVisible(true);
      } else if (_scrollAccum >= widget.downThreshold) {
        _scrollAccum = 0;
        _setVisible(false);
      }
      return false;
    }

    if (notification is ScrollEndNotification) {
      _scrollAccum = 0;
      if (pixels <= widget.hideBelowPixels) {
        _setVisible(false);
      }
    }
    return false;
  }

  Future<void> _scrollToTop() async {
    if (!widget.controller.hasClients) return;
    _jumpingToTop = true;
    _scrollAccum = 0;
    _setVisible(false);
    final disabled = context.disableAnimations;
    try {
      if (disabled) {
        widget.controller.jumpTo(0);
      } else {
        await widget.controller.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    } finally {
      _jumpingToTop = false;
      _lastPixels = widget.controller.hasClients ? widget.controller.offset : 0;
    }
  }

  Widget _buildPill(BuildContext context, double top) {
    final disabled = context.disableAnimations;
    final scheme = context.scheme;
    final dark = context.isDark;
    final fill = SurfaceLevel.floatingOf(scheme).colorOf(scheme).withValues(
      alpha: dark ? 0.92 : 0.95,
    );

    return AnimatedPositioned(
      duration: disabled ? Duration.zero : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      top: top,
      left: 0,
      right: 0,
      child: Align(
        alignment: Alignment.topCenter,
        child: IgnorePointer(
          ignoring: !_visible,
          child: FrostedSlideHidden(
            hidden: !_visible,
            offset: const Offset(0, -1.5),
            duration: disabled
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: _visible ? 1.0 : 0.0,
              duration: disabled
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: fill,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(
                      context.corner(AppCorner.full),
                    ),
                    side: BorderSide(
                      color: scheme.outlineVariant.withValues(
                        alpha: dark ? 0.35 : 0.45,
                      ),
                      width: 0.6,
                    ),
                  ),
                  shadows: [
                    BoxShadow(
                      color: scheme.shadow.withValues(
                        alpha: dark ? 0.28 : 0.12,
                      ),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: FrostedTapSurface(
                  key: const ValueKey('scroll-back-to-top-button'),
                  pill: true,
                  onPressed: () => unawaited(_scrollToTop()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlyphIcon(
                          FotextGlyphs.chevronUp,
                          size: 15,
                          color: context.accent,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          widget.label,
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
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final defaultTop = widget.topOffset ?? (pageTopInset(context) + 4);
    final hiddenListenable = widget.hiddenChromeListenable;

    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: widget.child,
        ),
        if (hiddenListenable != null)
          ValueListenableBuilder<bool>(
            valueListenable: hiddenListenable,
            builder: (context, hidden, _) {
              final top = hidden
                  ? MediaQuery.viewPaddingOf(context).top + 10
                  : defaultTop;
              return _buildPill(context, top);
            },
          )
        else
          _buildPill(context, defaultTop),
      ],
    );
  }
}
