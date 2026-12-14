import 'package:flutter/widgets.dart';

/// The corner radius the app draws its surfaces with, as a multiplier.
///
/// A host installs one of these above its navigation tree and changes [scale]
/// when the user asks for squarer or rounder UI. Everything that reads
/// [AppCornerContext.corner] rebuilds and re-shapes itself, so the setting
/// reaches pages that are already open instead of only the next build.
///
/// [scale] is a ratio, not a length: 1.0 keeps the design's own radii (a card
/// at 20dp, a sheet at 28dp), 0.0 makes every one of them square, and values
/// above 1 round them further. Circles that are round for a reason — avatars,
/// switches, progress — do not read this and stay round.
@immutable
class AppCorners extends InheritedWidget {
  const AppCorners({super.key, this.scale = 1, required super.child});

  final double scale;

  static const double minScale = 0;
  static const double maxScale = 1.5;

  /// The host's scale, or the design default when none is installed.
  static double scaleOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppCorners>();
    return scope == null ? 1 : scope.scale.clamp(minScale, maxScale);
  }

  @override
  bool updateShouldNotify(AppCorners oldWidget) => oldWidget.scale != scale;
}

extension AppCornerContext on BuildContext {
  /// How much of the design's corner radii this subtree draws with.
  double get cornerScale => AppCorners.scaleOf(this);

  /// [base] scaled by [cornerScale]; at 0 this is a square corner.
  double corner(double base) => base * cornerScale;
}
