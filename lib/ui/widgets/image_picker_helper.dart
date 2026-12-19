import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'common.dart';

/// 选中的本地图片结果。
typedef PickedImageBytes = ({String name, String ext, Uint8List bytes});

/// 图片选择回调签名（单测可注入替代系统文件选择器）。
typedef ImageBytesPicker = Future<PickedImageBytes?> Function();

/// 仅供测试注入的图片选择器覆写；生产环境始终为 null。
@visibleForTesting
ImageBytesPicker? debugImagePickerOverride;

/// 从图片文件名或字节魔数推断安全扩展名。
String inferImageExtension(Uint8List bytes, {String fileName = ''}) {
  const allowed = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};
  final dot = fileName.lastIndexOf('.');
  if (dot >= 0 && dot + 1 < fileName.length) {
    final ext = fileName.substring(dot + 1).trim().toLowerCase();
    if (allowed.contains(ext)) {
      return ext == 'jpeg' ? 'jpg' : ext;
    }
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'jpg';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'webp';
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return 'gif';
  }
  return 'png';
}

/// 驱逐指定本地文件路径在 Flutter 图片缓存中的旧条目，避免替换/删除后残留内存缓存。
void evictFileImageCache(String filePath) {
  final trimmed = filePath.trim();
  if (trimmed.isEmpty) return;
  try {
    PaintingBinding.instance.imageCache.evict(FileImage(File(trimmed)));
  } on Object {
    // 非 Flutter 绑定环境下静默忽略。
  }
}

/// 统一的本地图片选择工具：兼容 `file.bytes` 与 `file.path` 两种系统回调形态。
Future<PickedImageBytes?> pickImageBytes(BuildContext context) async {
  final override = debugImagePickerOverride;
  if (override != null) {
    return override();
  }
  try {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null) return null;
    var bytes = file.bytes;
    if ((bytes == null || bytes.isEmpty) && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null || bytes.isEmpty) {
      if (context.mounted) {
        showFrostedToast(
          context,
          '读不到这张图片的内容，请换一张再试',
          level: BannerLevel.error,
        );
      }
      return null;
    }
    final ext = inferImageExtension(bytes, fileName: file.name);
    return (name: file.name, ext: ext, bytes: bytes);
  } on Object catch (err) {
    if (context.mounted) {
      showFrostedToast(context, cleanError(err), level: BannerLevel.error);
    }
    return null;
  }
}
