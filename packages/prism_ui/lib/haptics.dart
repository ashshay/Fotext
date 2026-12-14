import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

/// One entry point for the whole app's haptic feedback.
///
/// Only Android and iOS actually implement `HapticFeedback` on the engine's
/// `flutter/platform` channel: the Windows / Linux / macOS handlers leave every
/// other method to `result->NotImplemented()`, so a bare `HapticFeedback.*`
/// call rejects with `MissingPluginException` on those platforms — and since
/// the call is fire-and-forget the rejection surfaces as an unhandled async
/// error rather than anything a caller could catch at the call site.
///
/// Short-circuiting per platform here keeps call sites unchanged and the
/// desktop console clean.
abstract final class Haptics {
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// A collision or a small snap.
  static void lightImpact() => _fire(HapticFeedback.lightImpact);

  /// A heavier confirmation than [lightImpact].
  static void mediumImpact() => _fire(HapticFeedback.mediumImpact);

  /// The heaviest of the three impacts.
  static void heavyImpact() => _fire(HapticFeedback.heavyImpact);

  /// A tick for a selection change, a toggle or a strip sliding one stop.
  static void selectionClick() => _fire(HapticFeedback.selectionClick);

  /// The platform's generic vibration.
  static void vibrate() => _fire(HapticFeedback.vibrate);

  static void _fire(Future<void> Function() action) {
    if (!isSupported) {
      return;
    }
    // A platform that reports the method but fails it must not break the
    // gesture that asked for the tick.
    action().catchError((Object _) {});
  }
}
