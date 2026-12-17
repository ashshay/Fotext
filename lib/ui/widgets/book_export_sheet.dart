import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/book_export.dart';
import '../../data/book_repo.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';

/// 书籍导出文件写入回调签名；默认调用 [FilePicker.platform.saveFile]，单测可替换。
typedef BookExportFileSaver =
    Future<String?> Function({
      required String dialogTitle,
      required String fileName,
      required Uint8List bytes,
    });

Future<String?> _defaultSaveFile({
  required String dialogTitle,
  required String fileName,
  required Uint8List bytes,
}) => FilePicker.platform.saveFile(
  dialogTitle: dialogTitle,
  fileName: fileName,
  bytes: bytes,
);

/// 弹出「导出书籍 / 导出分卷」面板：
/// 支持选择导出范围（整本书 / 单个分卷）、格式（合集 TXT / 单文件 Markdown /
/// 分章 TXT ZIP / 分章 Markdown ZIP）、书名简介、首行缩进、空章过滤与一键复制全文。
Future<void> showBookExportSheet(
  BuildContext context, {
  required BookWorkspace workspace,
  BookExportFormat initialFormat = BookExportFormat.txt,
  String? initialVolumeId,
  BookExportFileSaver? fileSaver,
}) {
  var defaultIndent = true;
  try {
    defaultIndent = Provider.of<FotextSettings>(
      context,
      listen: false,
    ).firstLineIndent;
  } on ProviderNotFoundException {
    defaultIndent = true;
  }
  return showFormSheet<void>(
    context: context,
    builder: (_) => _BookExportSheet(
      workspace: workspace,
      initialOptions: BookExportOptions(
        format: initialFormat,
        volumeId: initialVolumeId,
        paragraphIndent: defaultIndent,
      ),
      fileSaver: fileSaver ?? _defaultSaveFile,
    ),
  );
}

class _BookExportSheet extends StatefulWidget {
  const _BookExportSheet({
    required this.workspace,
    required this.initialOptions,
    required this.fileSaver,
  });

  final BookWorkspace workspace;
  final BookExportOptions initialOptions;
  final BookExportFileSaver fileSaver;

  @override
  State<_BookExportSheet> createState() => _BookExportSheetState();
}

class _BookExportSheetState extends State<_BookExportSheet> {
  late BookExportOptions _options = widget.initialOptions;
  bool _busy = false;

  BookExportStats get _stats => countBookExportStats(
    widget.workspace.book,
    widget.workspace.volumes,
    widget.workspace.chapters,
    _options,
  );

  Future<void> _exportFile() async {
    if (_busy) return;
    if (_stats.chapterCount == 0) {
      showFrostedToast(context, '当前范围没有可导出的章节');
      return;
    }
    setState(() => _busy = true);
    try {
      final payload = buildBookExportPayload(
        widget.workspace.book,
        widget.workspace.volumes,
        widget.workspace.chapters,
        _options,
      );
      final saved = await widget.fileSaver(
        dialogTitle: '导出《${widget.workspace.book.title}》',
        fileName: payload.fileName,
        bytes: payload.bytes,
      );
      if (!mounted) return;
      if (saved == null) {
        showFrostedToast(context, '已取消导出');
        return;
      }
      final displayTarget = saved.startsWith('content://')
          ? payload.fileName
          : saved;
      Navigator.of(context).pop();
      showFrostedToast(
        context,
        '已导出：$displayTarget（${payload.stats.chapterCount} 章）',
      );
    } on Object catch (error) {
      if (mounted) {
        showFrostedToast(context, cleanError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyText() async {
    if (_busy || _options.format.isZip) return;
    if (_stats.chapterCount == 0) {
      showFrostedToast(context, '当前范围没有可复制的章节');
      return;
    }
    final payload = buildBookExportPayload(
      widget.workspace.book,
      widget.workspace.volumes,
      widget.workspace.chapters,
      _options,
    );
    final text = payload.text;
    if (text == null || text.isEmpty) {
      showFrostedToast(context, '当前没有可复制的正文内容');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showFrostedToast(
      context,
      '已复制全文到剪贴板（${formatCount(payload.stats.wordCount)} 字）',
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final book = widget.workspace.book;
    final volumes = widget.workspace.volumes;
    final stats = _stats;
    final canExport = !_busy && stats.chapterCount > 0;
    final summary = stats.chapterCount == 0
        ? (stats.skippedEmptyChapters > 0
              ? '所选范围仅有 ${stats.skippedEmptyChapters} 个空章，可开启「包含空章节」'
              : '所选范围还没有章节')
        : '预计导出 ${stats.volumeCount} 卷 · ${stats.chapterCount} 章 · ${formatCount(stats.wordCount)} 字'
              '${stats.skippedEmptyChapters > 0 ? '（已跳过 ${stats.skippedEmptyChapters} 个空章）' : ''}';

    final maxHeight = (MediaQuery.sizeOf(context).height * 0.86).clamp(
      360.0,
      640.0,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FrostedGlyphs.share, size: 19, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _options.volumeId == null ? '导出书籍' : '导出分卷',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        '《${book.title}》',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const GlyphIcon(Glyphs.close, size: 19),
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  tooltip: '关闭',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: ShapeDecoration(
                color: stats.chapterCount > 0
                    ? context.accent.withValues(alpha: 0.08)
                    : context.scheme.surfaceContainerHighest.withValues(
                        alpha: 0.55,
                      ),
                shape: AppShape.all(context.corner(AppCorner.md)),
              ),
              child: Text(
                summary,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: stats.chapterCount > 0
                          ? context.accent
                          : context.inkSecondary,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (volumes.length > 1) ...[
                      Text(
                        '导出范围',
                        style: AppTextStyle.caption1.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 32,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            _scopeChip(
                              context,
                              label: '整本书',
                              selected: _options.volumeId == null,
                              onTap: () => setState(
                                () => _options = _options.copyWith(
                                  clearVolumeId: true,
                                ),
                              ),
                            ),
                            for (final volume in volumes)
                              _scopeChip(
                                context,
                                label: volume.title,
                                selected: _options.volumeId == volume.id,
                                onTap: () => setState(
                                  () => _options = _options.copyWith(
                                    volumeId: volume.id,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      '导出格式',
                      style: AppTextStyle.caption1.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final format in BookExportFormat.values) ...[
                      _FormatOptionRow(
                        format: format,
                        selected: _options.format == format,
                        enabled: !_busy,
                        onTap: () => setState(
                          () => _options = _options.copyWith(format: format),
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    const SizedBox(height: 4),
                    _SwitchOptionRow(
                      label: _options.format == BookExportFormat.markdown
                          ? '包含作品简介（前言）'
                          : '包含书名与简介',
                      value: _options.includeBookInfo,
                      onChanged: _busy
                          ? null
                          : (v) => setState(
                              () => _options = _options.copyWith(
                                includeBookInfo: v,
                              ),
                            ),
                    ),
                    if (_options.format.isTxt)
                      _SwitchOptionRow(
                        label: '正文段首缩进两格',
                        value: _options.paragraphIndent,
                        onChanged: _busy
                            ? null
                            : (v) => setState(
                                () => _options = _options.copyWith(
                                  paragraphIndent: v,
                                ),
                              ),
                      ),
                    _SwitchOptionRow(
                      label: '包含空章节',
                      value: _options.includeEmptyChapters,
                      onChanged: _busy
                          ? null
                          : (v) => setState(
                              () => _options = _options.copyWith(
                                includeEmptyChapters: v,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (!_options.format.isZip) ...[
                  Expanded(
                    child: FrostedTapSurface(
                      pill: true,
                      onPressed: canExport ? _copyText : null,
                      fill: context.cardFill,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            GlyphIcon(
                              FrostedGlyphs.copy,
                              size: 15,
                              color: canExport
                                  ? context.ink
                                  : context.inkTertiary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '复制全文',
                              style: AppTextStyle.subheadline
                                  .of(context)
                                  .copyWith(
                                    color: canExport
                                        ? context.ink
                                        : context.inkTertiary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: canExport ? _exportFile : null,
                    child: _busy
                        ? const ActivityIndicator(size: 16)
                        : Text('导出 .${_options.format.extension} 文件'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _scopeChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: FrostedTapSurface(
      pill: true,
      fill: selected
          ? context.accent.withValues(alpha: 0.16)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      onPressed: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.caption1
              .of(context)
              .copyWith(
                color: selected ? context.accent : context.inkSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
        ),
      ),
    ),
  );
}

class _FormatOptionRow extends StatelessWidget {
  const _FormatOptionRow({
    required this.format,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final BookExportFormat format;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FrostedTapSurface(
      radius: AppCorner.md,
      onPressed: enabled ? onTap : null,
      fill: selected
          ? context.accent.withValues(alpha: 0.12)
          : context.cardFill,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        format.label,
                        style: AppTextStyle.subheadline
                            .of(context, emphasized: selected)
                            .copyWith(
                              color: selected ? context.accent : context.ink,
                            ),
                      ),
                      const SizedBox(width: 6),
                      FrostedTag(
                        label: '.${format.extension}',
                        color: selected ? context.accent : context.inkTertiary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    format.description,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                ],
              ),
            ),
            if (selected)
              GlyphIcon(Glyphs.check, size: 17, color: context.accent),
          ],
        ),
      ),
    );
  }
}

class _SwitchOptionRow extends StatelessWidget {
  const _SwitchOptionRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label, style: AppTextStyle.footnote.of(context))),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }
}
