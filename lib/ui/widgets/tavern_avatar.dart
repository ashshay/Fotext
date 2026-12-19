import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/st_models.dart';
import '../../data/tavern_repo.dart';
import '../chrome.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'image_picker_helper.dart';

/// 酒馆角色 / 人设 / 群聊的圆角超椭圆头像（纯 Flutter，本地文件不存在时降级为渐变首字）。
class TavernAvatar extends StatelessWidget {
  const TavernAvatar({
    super.key,
    required this.name,
    this.imagePath = '',
    this.previewBytes,
    this.hideImage = false,
    this.size = 44,
    this.radius = AppCorner.md,
    this.showEditBadge = false,
  });

  final String name;
  final String imagePath;

  /// 编辑弹窗预览用的内存字节（保存前不写盘）。
  final Uint8List? previewBytes;

  /// 为 true 时忽略 [imagePath]，强制展示默认首字头像预览。
  final bool hideImage;
  final double size;
  final double radius;
  final bool showEditBadge;

  @override
  Widget build(BuildContext context) {
    final trimmed = imagePath.trim();
    final hasPreview =
        !hideImage && previewBytes != null && previewBytes!.isNotEmpty;
    final hasFile =
        !hideImage &&
        !hasPreview &&
        trimmed.isNotEmpty &&
        File(trimmed).existsSync();
    final r = context.corner(radius);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(r),
    );

    Widget avatar;
    if (hasPreview) {
      avatar = ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: Image.memory(
          previewBytes!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(context, shape),
        ),
      );
    } else if (hasFile) {
      avatar = ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: Image.file(
          File(trimmed),
          key: ValueKey(trimmed),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(context, shape),
        ),
      );
    } else {
      avatar = _fallback(context, shape);
    }

    if (!showEditBadge) return avatar;

    final badgeSize = (size * 0.32).clamp(18.0, 28.0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: avatar),
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: badgeSize,
              height: badgeSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.pageFill.withValues(alpha: 0.92),
                shape: BoxShape.circle,
                border: Border.all(
                  color: context.scheme.outlineVariant.withValues(alpha: 0.6),
                  width: 0.8,
                ),
              ),
              child: GlyphIcon(
                FrostedGlyphs.image,
                size: (badgeSize * 0.54).clamp(10.0, 15.0),
                color: context.accent,
              ),
            ),
          ),
        ],
      ),
    );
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

/// 弹出「自定义酒馆角色卡头像」表单：支持选本地图片预览、更换头像与恢复默认首字头像。
Future<StCharacter?> showCharacterAvatarSheet(
  BuildContext context, {
  required StCharacter character,
}) {
  return showFormSheet<StCharacter>(
    context: context,
    builder: (_) => _CharacterAvatarSheet(character: character),
  );
}

class _CharacterAvatarSheet extends StatefulWidget {
  const _CharacterAvatarSheet({required this.character});

  final StCharacter character;

  @override
  State<_CharacterAvatarSheet> createState() => _CharacterAvatarSheetState();
}

class _CharacterAvatarSheetState extends State<_CharacterAvatarSheet> {
  Uint8List? _pickedBytes;
  String _pickedExt = 'png';
  bool _clearedAvatar = false;
  bool _saving = false;

  bool get _hasActiveImage {
    if (_pickedBytes != null && _pickedBytes!.isNotEmpty) return true;
    if (_clearedAvatar) return false;
    final trimmed = widget.character.avatarPath.trim();
    return trimmed.isNotEmpty && File(trimmed).existsSync();
  }

  bool get _hasPendingChange => _pickedBytes != null || _clearedAvatar;

  Future<void> _pickImage() async {
    final picked = await pickImageBytes(context);
    if (picked == null || !mounted) return;
    setState(() {
      _pickedBytes = picked.bytes;
      _pickedExt = picked.ext;
      _clearedAvatar = false;
    });
  }

  void _clearImage() {
    setState(() {
      _pickedBytes = null;
      _clearedAvatar = true;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_hasPendingChange) {
      Navigator.of(context).pop(widget.character);
      return;
    }
    setState(() => _saving = true);
    try {
      final oldPath = widget.character.avatarPath;
      final repo = context.read<TavernRepo>();
      final updated = await repo.updateCharacterAvatar(
        widget.character,
        imageBytes: _pickedBytes,
        imageExt: _pickedExt,
        clearAvatar: _clearedAvatar && _pickedBytes == null,
      );
      if (oldPath.isNotEmpty && oldPath != updated.avatarPath) {
        evictFileImageCache(oldPath);
      }
      if (!mounted) return;
      try {
        Provider.of<ChromeController>(
          context,
          listen: false,
        ).requestTavernRefresh();
      } on ProviderNotFoundException {
        // 独立单测未挂载 ChromeController 时静默忽略。
      }
      showFrostedToast(
        context,
        _pickedBytes != null ? '已更新角色卡头像' : '已恢复默认头像',
      );
      Navigator.of(context).pop(updated);
    } on Object catch (err) {
      if (mounted) {
        setState(() => _saving = false);
        showFrostedToast(context, cleanError(err), level: BannerLevel.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FrostedGlyphs.image, size: 19, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '自定义角色头像',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        widget.character.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('保存'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Center(
              child: GestureDetector(
                onTap: _saving ? null : _pickImage,
                child: TavernAvatar(
                  name: widget.character.name,
                  imagePath: widget.character.avatarPath,
                  previewBytes: _pickedBytes,
                  hideImage: _clearedAvatar && _pickedBytes == null,
                  size: 116,
                  radius: AppCorner.lg,
                  showEditBadge: true,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '自定义头像会同步应用到角色库、角色详情、聊天室与 PNG 角色卡导出。',
              textAlign: TextAlign.center,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.inkTertiary),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FrostedTapSurface(
                    pill: true,
                    fill: context.accent.withValues(alpha: 0.14),
                    onPressed: _saving ? null : _pickImage,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          GlyphIcon(
                            FrostedGlyphs.image,
                            size: 16,
                            color: context.accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _hasActiveImage ? '更换头像图片' : '选择本地图片',
                            style: AppTextStyle.footnote
                                .of(context)
                                .copyWith(
                                  color: context.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_hasActiveImage) ...[
                  const SizedBox(width: 8),
                  FrostedTapSurface(
                    pill: true,
                    fill: context.cardFill,
                    onPressed: _saving ? null : _clearImage,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        '恢复默认头像',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
