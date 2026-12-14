import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 酒馆角色 / 人设 / 群聊的圆角超椭圆头像（纯 Flutter，本地文件不存在时降级为渐变首字）。
class TavernAvatar extends StatelessWidget {
  const TavernAvatar({
    super.key,
    required this.name,
    this.imagePath = '',
    this.size = 44,
    this.radius = AppCorner.md,
  });

  final String name;
  final String imagePath;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final trimmed = imagePath.trim();
    final hasFile = trimmed.isNotEmpty && File(trimmed).existsSync();
    final r = context.corner(radius);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(r),
    );
    if (hasFile) {
      return ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: Image.file(
          File(trimmed),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(context, shape),
        ),
      );
    }
    return _fallback(context, shape);
  }

  Widget _fallback(BuildContext context, ShapeBorder shape) {
    final seed = name.codeUnits.fold<int>(0, (a, b) => a * 31 + b);
    const palette = <Color>[
      Color(0xFF4E9EF5),
      Color(0xFF7C6BF5),
      Color(0xFFE06C9F),
      Color(0xFFF29F3F),
      Color(0xFF3FB98A),
      Color(0xFF5AB0C9),
      Color(0xFFB07CE8),
      Color(0xFFE0574E),
    ];
    final base = palette[seed.abs() % palette.length];
    final letter = name.trim().isEmpty
        ? '?'
        : String.fromCharCode(name.trim().runes.first).toUpperCase();

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        shape: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, base.withValues(alpha: 0.72)],
        ),
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: (size * 0.42).clamp(12, 34),
          fontWeight: FontWeight.w700,
          color: const Color(0xFFFFFFFF),
          height: 1.0,
        ),
      ),
    );
  }
}
