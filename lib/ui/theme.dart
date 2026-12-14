import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../data/settings.dart';

/// 默认强调色：偏墨蓝的冷调，落在稿纸底色上不抢文字。
const defaultAccent = Color(0xFF4E9EF5);

/// 启动时采到的系统 Monet 壁纸种子色，供外观设置页展示真实预览色点。
Color? systemMonetLightSeed;
Color? systemMonetDarkSeed;

Color? systemMonetSeed({required bool dark}) =>
    dark ? systemMonetDarkSeed : systemMonetLightSeed;

/// 色相循环的周期与步长：36 秒走完一整圈，每 600ms 走 6°。
const hueCyclePeriodMs = 36000;
const hueCycleStepMs = 600;
const hueCycleSteps = hueCyclePeriodMs ~/ hueCycleStepMs;

int hueCycleStepAt(DateTime now) =>
    (now.millisecondsSinceEpoch % hueCyclePeriodMs) ~/ hueCycleStepMs;

/// HSV → 0xAARRGGBB；[hue] 接受任意实数，会规整到一圈之内。
int argbFromHsv(double hue, double saturation, double value) {
  final s = saturation.clamp(0.0, 1.0);
  final v = value.clamp(0.0, 1.0);
  final h = ((hue % 360) + 360) % 360;
  final c = v * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = v - c;
  final (double r, double g, double b) = switch (h ~/ 60) {
    0 => (c, x, 0),
    1 => (x, c, 0),
    2 => (0, c, x),
    3 => (0, x, c),
    4 => (x, 0, c),
    _ => (c, 0, x),
  };
  int channel(double portion) => ((portion + m) * 255).round().clamp(0, 255);
  return (0xFF << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

/// 0xAARRGGBB → HSV。
({double hue, double saturation, double value}) hsvFromArgb(int argb) {
  final r = ((argb >> 16) & 0xFF) / 255;
  final g = ((argb >> 8) & 0xFF) / 255;
  final b = (argb & 0xFF) / 255;
  final max = [r, g, b].reduce((a, b) => a > b ? a : b);
  final min = [r, g, b].reduce((a, b) => a < b ? a : b);
  final delta = max - min;
  final hue = switch (delta) {
    0 => 0.0,
    _ when max == r => (60 * ((g - b) / delta)) % 360,
    _ when max == g => 60 * ((b - r) / delta) + 120,
    _ => 60 * ((r - g) / delta) + 240,
  };
  return (
    hue: (hue % 360 + 360) % 360,
    saturation: max == 0 ? 0.0 : delta / max,
    value: max,
  );
}

int hueCycleArgb(int step, {required bool dark}) {
  final hue = (step % hueCycleSteps) / hueCycleSteps * 360;
  return argbFromHsv(hue, dark ? 0.78 : 0.82, dark ? 0.94 : 0.88);
}

int accentArgbAt(int configured, {required bool dark, DateTime? now}) {
  if (configured == accentHueCycle) {
    return hueCycleArgb(hueCycleStepAt(now ?? DateTime.now()), dark: dark);
  }
  if (configured == 0) {
    return (systemMonetSeed(dark: dark) ?? defaultAccent).toARGB32();
  }
  return configured | 0xFF000000;
}

String argbToHex(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';

/// 解析用户输入的十六进制颜色：`RRGGBB` / `#RRGGBB` / `#RGB` / `0xRRGGBB`。
int? parseArgbHex(String text) {
  var raw = text.trim().toUpperCase();
  if (raw.startsWith('#')) raw = raw.substring(1);
  if (raw.startsWith('0X')) raw = raw.substring(2);
  if (!RegExp(r'^[0-9A-F]+$').hasMatch(raw)) return null;
  raw = switch (raw.length) {
    3 => '${raw[0]}${raw[0]}${raw[1]}${raw[1]}${raw[2]}${raw[2]}',
    6 => raw,
    8 => raw.substring(2),
    _ => '',
  };
  if (raw.isEmpty) return null;
  return int.parse(raw, radix: 16) | 0xFF000000;
}

/// 全应用主题：一个种子色 + 四档色彩风格，不依赖 Material。
ThemeData frostedTheme({
  required Brightness brightness,
  required int accentArgb,
  ColorStyle style = ColorStyle.soft,
}) {
  final scheme = seededColorScheme(
    seedColor: Color(accentArgb),
    brightness: brightness,
    style: style,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: SurfaceLevel.page.colorOf(scheme),
    fontFamilyFallback: const [
      'PingFang SC',
      'Noto Sans CJK SC',
      'Source Han Sans SC',
      'Microsoft YaHei',
      'sans-serif',
    ],
  );
}

/// 稿纸底色：`tinted` 风格下色相会被带进纸面，正好用来做羊皮纸 / 豆沙绿 / 墨蓝。
const serifFallback = <String>[
  'Songti SC',
  'Noto Serif CJK SC',
  'Source Han Serif SC',
  'Kaiti SC',
  'STKaiti',
  'serif',
];

extension FotextColors on BuildContext {
  ColorScheme get scheme => Theme.of(this).colorScheme;
  Color get ink => scheme.onSurface;
  Color get inkSecondary => scheme.onSurfaceVariant;
  Color get inkTertiary => scheme.onSurfaceVariant.withValues(alpha: 0.7);
  Color get accent => scheme.primary;
  Color get danger => scheme.error;
  Color get cardFill => surfaceLevel.next.colorOf(scheme);
  Color get pageFill => SurfaceLevel.page.colorOf(scheme);
  bool get isDark => scheme.brightness == Brightness.dark;

  /// 稿纸背景：页面底色再压一档色调，让正文区和卡片区分开。
  Color get paperFill => SurfaceLevel.page.colorOf(scheme);
}

String formatCount(int value) {
  if (value < 0) return '0';
  if (value < 10000) return '$value';
  if (value < 100000000) {
    final wan = value / 10000;
    return '${_trim(wan)}万';
  }
  final yi = value / 100000000;
  return '${_trim(yi)}亿';
}

String _trim(double value) {
  final text = value >= 100
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

String joinMeta(List<String> parts) =>
    parts.where((part) => part.trim().isNotEmpty).join(' · ');

/// `2026-12-13` 形态的日期键，码字统计与快照都按这个归档。
String dayKey(DateTime time) {
  String two(int n) => n < 10 ? '0$n' : '$n';
  return '${time.year}-${two(time.month)}-${two(time.day)}';
}

String formatClock(DateTime time) {
  String two(int n) => n < 10 ? '0$n' : '$n';
  return '${two(time.hour)}:${two(time.minute)}';
}

String formatDayTime(int millis) {
  if (millis <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(millis);
  final now = DateTime.now();
  if (dayKey(dt) == dayKey(now)) return '今天 ${formatClock(dt)}';
  final yesterday = now.subtract(const Duration(days: 1));
  if (dayKey(dt) == dayKey(yesterday)) return '昨天 ${formatClock(dt)}';
  String two(int n) => n < 10 ? '0$n' : '$n';
  if (dt.year == now.year) {
    return '${two(dt.month)}-${two(dt.day)} ${formatClock(dt)}';
  }
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}

/// 排版参数的下发层。
///
/// 行高、段距、首行缩进、衬线体这些只影响文字本身，放进 [ThemeData] 会让
/// 每次拖动滑块都换一次主题身份（进而触发全屏截屏淡入）。单独一层 InheritedWidget，
/// 只让读它的正文部件重建。
class ParagraphStyleScope extends InheritedWidget {
  const ParagraphStyleScope({
    super.key,
    required this.lineHeight,
    required this.paragraphSpacing,
    required this.firstLineIndent,
    required this.serif,
    required this.dialogueStyled,
    required this.bodyScale,
    required this.headingScale,
    required this.dialogueScale,
    required this.aiCardScale,
    required this.loreScale,
    required super.child,
  });

  final double lineHeight;
  final double paragraphSpacing;
  final bool firstLineIndent;
  final bool serif;
  final bool dialogueStyled;
  final double bodyScale;
  final double headingScale;
  final double dialogueScale;
  final double aiCardScale;
  final double loreScale;

  static ParagraphStyleScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ParagraphStyleScope>() ??
      defaults;

  static const defaults = ParagraphStyleScope(
    lineHeight: 1.75,
    paragraphSpacing: 10,
    firstLineIndent: true,
    serif: false,
    dialogueStyled: true,
    bodyScale: 1,
    headingScale: 1,
    dialogueScale: 1,
    aiCardScale: 1,
    loreScale: 1,
    child: SizedBox.shrink(),
  );

  double scaleOf(TypeCategory category) => switch (category) {
    TypeCategory.heading => headingScale,
    TypeCategory.body => bodyScale,
    TypeCategory.dialogue => dialogueScale,
    TypeCategory.aiCard => aiCardScale,
    TypeCategory.lore => loreScale,
  };

  /// 正文的排版样式：字号由 [AppTextStyle.body] 起算，行高与字体族由这里决定。
  TextStyle bodyStyle(BuildContext context, {Color? color}) {
    final base = AppTextStyle.body.of(context);
    final sized = base.copyWith(
      fontSize: base.fontSize! * bodyScale,
      height: lineHeight,
      color: color ?? context.scheme.onSurface,
      fontFamily: serif ? serifFallback.first : null,
      fontFamilyFallback: serif ? serifFallback : null,
    );
    return sized;
  }

  /// 人物对话：缩进一格、颜色略淡，跟正文区分开。
  TextStyle dialogueStyle(BuildContext context) {
    final base = bodyStyle(context);
    if (!dialogueStyled) return base;
    return base.copyWith(
      color: context.scheme.onSurfaceVariant,
      fontStyle: FontStyle.normal,
    );
  }

  TextStyle headingStyle(BuildContext context) {
    final base = AppTextStyle.title2.of(context);
    return base.copyWith(
      fontSize: (base.fontSize ?? 22) * headingScale,
      height: 1.4,
      color: context.scheme.onSurface,
      fontFamily: serif ? serifFallback.first : null,
      fontFamilyFallback: serif ? serifFallback : null,
    );
  }

  @override
  bool updateShouldNotify(ParagraphStyleScope oldWidget) =>
      oldWidget.lineHeight != lineHeight ||
      oldWidget.paragraphSpacing != paragraphSpacing ||
      oldWidget.firstLineIndent != firstLineIndent ||
      oldWidget.serif != serif ||
      oldWidget.dialogueStyled != dialogueStyled ||
      oldWidget.bodyScale != bodyScale ||
      oldWidget.headingScale != headingScale ||
      oldWidget.dialogueScale != dialogueScale ||
      oldWidget.aiCardScale != aiCardScale ||
      oldWidget.loreScale != loreScale;
}
