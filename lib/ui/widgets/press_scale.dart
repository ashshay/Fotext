import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 按下缩小的触感容器（L1 动效规范：进 90ms / 出 140ms，只动 transform）。
///
/// 按下后先等 [revealDelay] 再开始缩：列表滑动时手指落下很快就会超过
/// [cancelSlop] 或触发滚动，卡片不会跟着「闪一下」；只有停住不动去点按、
/// 长按，才会真的缩下去。滚动一旦开始，缩放直接归零，不播回弹。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    this.scale = 0.985,
    this.enabled = true,
    required this.child,
  });

  final double scale;
  final bool enabled;
  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  static const _cancelSlop = 10.0;

  /// 按住多久才开始缩：比一次滑动的起步（到达 slop）更长，点按仍能看见。
  static const _revealDelay = Duration(milliseconds: 90);

  /// 懒创建：列表里几十张未按住的卡片/图片不需要提前分配 Ticker 与 AnimationController。
  AnimationController? _press;
  CurvedAnimation? _curve;

  int? _pointer;
  Offset? _origin;
  Timer? _reveal;
  ScrollPosition? _scroll;
  double _pixels = 0;
  double _downPixels = 0;

  AnimationController _ensureController() {
    final existing = _press;
    if (existing != null) return existing;
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 90),
      reverseDuration: const Duration(milliseconds: 140),
    );
    _press = controller;
    _curve = CurvedAnimation(parent: controller, curve: Curves.easeOutCubic);
    if (mounted) setState(() {});
    return controller;
  }

  void _attachScroll(ScrollPosition? scroll) {
    if (identical(_scroll, scroll)) return;
    _scroll?.removeListener(_onScroll);
    _scroll = scroll;
    _pixels = scroll?.pixels ?? 0;
    scroll?.addListener(_onScroll);
  }

  void _detachScroll() {
    _scroll?.removeListener(_onScroll);
    _scroll = null;
  }

  @override
  void dispose() {
    _reveal?.cancel();
    _detachScroll();
    _curve?.dispose();
    _press?.dispose();
    super.dispose();
  }

  bool get _active =>
      widget.enabled &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _onScroll() {
    final pixels = _scroll?.pixels ?? 0;
    if ((pixels - _pixels).abs() <= 0.5) return;
    _pixels = pixels;
    _release(immediate: true);
  }

  bool get _scrolledSinceDown {
    final scroll = _scroll;
    return scroll != null && (scroll.pixels - _downPixels).abs() > 0.5;
  }

  void _onDown(PointerDownEvent event) {
    if (!_active || _pointer != null) return;
    // 正在惯性滚动时按住只是想让列表停下，不该给卡片按压缩放。
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != null && scroll.isScrollingNotifier.value) return;
    _pointer = event.pointer;
    _origin = event.position;
    _downPixels = scroll?.pixels ?? 0;
    _attachScroll(scroll);
    _reveal?.cancel();
    _reveal = Timer(_revealDelay, () {
      _reveal = null;
      if (!mounted || _pointer == null || _scrolledSinceDown) return;
      _ensureController().forward();
    });
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final origin = _origin;
    if (origin == null) return;
    if ((event.position - origin).distance > _cancelSlop) {
      _release(immediate: true);
    }
  }

  void _onEnd(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _release();
  }

  /// [immediate] 用于拖动 / 滚动：直接归零，不播 140ms 的回弹动画。
  void _release({bool immediate = false}) {
    _reveal?.cancel();
    _reveal = null;
    _detachScroll();
    if (_pointer == null) return;
    _pointer = null;
    _origin = null;
    final controller = _press;
    if (controller == null) return;
    if (immediate) {
      controller.value = 0;
    } else {
      controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onEnd,
      onPointerCancel: _onEnd,
      child: AnimatedBuilder(
        animation: curve ?? kAlwaysDismissedAnimation,
        builder: (context, child) {
          final value = curve?.value ?? 0.0;
          return Transform.scale(
            scale: 1 - (1 - widget.scale) * value,
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// 数值变化滚动动效（L3 动效规范：180ms easeOutCubic，只动 transform + opacity）。
class CountRoll extends StatelessWidget {
  const CountRoll({super.key, required this.text, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    if (context.disableAnimations) {
      return Text(text, style: style, maxLines: 1);
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeOutCubic,
      transitionBuilder: (child, anim) {
        final offset = Tween<Offset>(
          begin: const Offset(0, 0.35),
          end: Offset.zero,
        ).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(position: offset, child: child),
        );
      },
      child: Text(text, key: ValueKey(text), style: style, maxLines: 1),
    );
  }
}
