import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../chrome.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'image_picker_helper.dart';

/// 作品封面：有自定义图片时优先展示本地封面图，未设置或文件缺失时优雅降级为渐变封面。
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    this.previewBytes,
    this.hideImage = false,
    this.radius = AppCorner.md,
    this.showEditBadge = false,
  });

  final Book book;

  /// 编辑弹窗实时预览用的内存图片字节（确认保存前不落盘）。
  final Uint8List? previewBytes;

  /// 为 true 时强制忽略 [book.coverPath]，用于预览「恢复默认渐变封面」。
  final bool hideImage;
  final double radius;
  final bool showEditBadge;

  @override
  Widget build(BuildContext context) {
    final r = context.corner(radius);
    final trimmed = book.coverPath.trim();
    final hasPreview =
        !hideImage && previewBytes != null && previewBytes!.isNotEmpty;
    final hasFile =
        !hideImage &&
        !hasPreview &&
        trimmed.isNotEmpty &&
        File(trimmed).existsSync();

    Widget cover;
    if (hasPreview) {
      cover = _imageShell(
        context,
        r,
        Image.memory(
          previewBytes!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _gradientCover(context),
        ),
      );
    } else if (hasFile) {
      cover = _imageShell(
        context,
        r,
        Image.file(
          File(trimmed),
          key: ValueKey(trimmed),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _gradientCover(context),
        ),
      );
    } else {
      cover = _gradientCover(context);
    }

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(r), child: cover),
          if (showEditBadge)
            Positioned(
              right: 5,
              bottom: 5,
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: context.pageFill.withValues(alpha: 0.88),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: context.scheme.outlineVariant.withValues(alpha: 0.5),
                    width: 0.6,
                  ),
                ),
                child: GlyphIcon(
                  FrostedGlyphs.image,
                  size: 12,
                  color: context.accent,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _imageShell(BuildContext context, double r, Widget image) {
    return Stack(
      fit: StackFit.expand,
      children: [
        image,
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(r),
              border: Border.all(
                color: context.scheme.outlineVariant.withValues(alpha: 0.35),
                width: 0.6,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _gradientCover(BuildContext context) {
    final base = Color(book.accentArgb);
    final dark = context.isDark;
    final top = Color.lerp(base, const Color(0xFFFFFFFF), dark ? 0.08 : 0.24)!;
    final bottom = Color.lerp(
      base,
      const Color(0xFF000000),
      dark ? 0.42 : 0.24,
    )!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -18,
            top: -18,
            child: Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFFFFFFF).withValues(alpha: 0.12),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Text(
                book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: const Color(0xFFFFFFFF), height: 1.25),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 弹出「自定义书架封面」表单：支持选本地图片、切换默认渐变色板与恢复默认封面。
Future<Book?> showBookCoverSheet(
  BuildContext context, {
  required Book book,
}) {
  return showFormSheet<Book>(
    context: context,
    builder: (_) => _BookCoverSheet(book: book),
  );
}

class _BookCoverSheet extends StatefulWidget {
  const _BookCoverSheet({required this.book});

  final Book book;

  @override
  State<_BookCoverSheet> createState() => _BookCoverSheetState();
}

class _BookCoverSheetState extends State<_BookCoverSheet> {
  Uint8List? _pickedBytes;
  String _pickedExt = 'png';
  bool _clearedImage = false;
  late int _accentArgb = widget.book.accentArgb;
  bool _saving = false;

  bool get _hasActiveImage {
    if (_pickedBytes != null && _pickedBytes!.isNotEmpty) return true;
    if (_clearedImage) return false;
    final trimmed = widget.book.coverPath.trim();
    return trimmed.isNotEmpty && File(trimmed).existsSync();
  }

  Future<void> _pickImage() async {
    final picked = await pickImageBytes(context);
    if (picked == null || !mounted) return;
    setState(() {
      _pickedBytes = picked.bytes;
      _pickedExt = picked.ext;
      _clearedImage = false;
    });
  }

  void _clearImage() {
    setState(() {
      _pickedBytes = null;
      _clearedImage = true;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final oldPath = widget.book.coverPath;
      final repo = context.read<BookRepo>();
      final updated = await repo.updateBookCover(
        widget.book,
        imageBytes: _pickedBytes,
        imageExt: _pickedExt,
        clearImage: _clearedImage && _pickedBytes == null,
        accentArgb: _accentArgb,
      );
      if (oldPath.isNotEmpty && oldPath != updated.coverPath) {
        evictFileImageCache(oldPath);
      }
      if (!mounted) return;
      try {
        Provider.of<ChromeController>(
          context,
          listen: false,
        ).requestShelfRefresh();
      } on ProviderNotFoundException {
        // 独立单测未挂载 ChromeController 时静默忽略。
      }
      final toast = _pickedBytes != null
          ? '已更新自定义封面'
          : _clearedImage
          ? '已恢复默认渐变封面'
          : '已更新封面配色';
      showFrostedToast(context, toast);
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
    final previewBook = widget.book.copyWith(accentArgb: _accentArgb);
    final palette = <int>[
      ...BookRepo.coverPalette,
      if (!BookRepo.coverPalette.contains(widget.book.accentArgb))
        widget.book.accentArgb,
    ];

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
                        '自定义封面',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        widget.book.title,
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
            const SizedBox(height: 14),
            Center(
              child: GestureDetector(
                onTap: _saving ? null : _pickImage,
                child: SizedBox(
                  width: 112,
                  height: 158,
                  child: BookCover(
                    book: previewBook,
                    previewBytes: _pickedBytes,
                    hideImage: _clearedImage && _pickedBytes == null,
                    radius: AppCorner.lg,
                    showEditBadge: true,
                  ),
                ),
              ),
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
                            _hasActiveImage ? '更换封面图片' : '选择本地图片',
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
                        '恢复默认封面',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: context.inkSecondary),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  '渐变封面配色',
                  style: AppTextStyle.caption1.of(context, emphasized: true),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _hasActiveImage ? '清除封面图后生效' : '点击色块立即预览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkTertiary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final argb in palette)
                  _ColorSwatch(
                    argb: argb,
                    selected: _accentArgb == argb,
                    onTap: () => setState(() => _accentArgb = argb),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    required this.argb,
    required this.selected,
    required this.onTap,
  });

  final int argb;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey('book-cover-color-${argb.toRadixString(16)}'),
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: Color(argb),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? context.ink
                : context.scheme.outlineVariant.withValues(alpha: 0.4),
            width: selected ? 2.2 : 0.8,
          ),
        ),
        child: selected
            ? const Center(
                child: GlyphIcon(
                  Glyphs.check,
                  size: 16,
                  color: Color(0xFFFFFFFF),
                ),
              )
            : null,
      ),
    );
  }
}
