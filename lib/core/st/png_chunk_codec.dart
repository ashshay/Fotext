import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 纯 Dart PNG 文本块（`tEXt` / `zTXt` / `iTXt`）读写器。
///
/// SillyTavern 角色卡把 JSON 做 Base64 编码后嵌在 PNG 的 `ccv3`（Spec V3）或
/// `chara`（Spec V2）辅助块里；普通看图软件忽略未知文本块，本模块不依赖任何
/// 原生图片库即可完成无损解析与双块写回。
class PngChunkCodec {
  static const List<int> _signature = <int>[137, 80, 78, 71, 13, 10, 26, 10];

  /// 极简合法 1×1 透明 PNG，用于「无头像角色卡导出 PNG」时的兜底底图。
  static final Uint8List fallbackPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  static bool isPng(Uint8List bytes) {
    if (bytes.length < _signature.length) return false;
    for (var i = 0; i < _signature.length; i++) {
      if (bytes[i] != _signature[i]) return false;
    }
    return true;
  }

  /// 读取 PNG 中所有文本块，返回 `keyword -> text`（同名块后者覆盖前者）。
  static Map<String, String> readTextChunks(Uint8List bytes) {
    if (!isPng(bytes)) return const {};
    final data = ByteData.sublistView(bytes);
    final result = <String, String>{};
    var offset = 8;
    while (offset + 12 <= bytes.length) {
      final length = data.getUint32(offset);
      final typeOffset = offset + 4;
      final dataStart = offset + 8;
      final dataEnd = dataStart + length;
      if (dataEnd + 4 > bytes.length) break;

      final type = latin1.decode(bytes.sublist(typeOffset, typeOffset + 4));
      final chunkData = bytes.sublist(dataStart, dataEnd);

      if (type == 'tEXt') {
        final pair = _parseText(chunkData);
        if (pair != null) result[pair.key] = pair.value;
      } else if (type == 'zTXt') {
        final pair = _parseZtxt(chunkData);
        if (pair != null) result[pair.key] = pair.value;
      } else if (type == 'iTXt') {
        final pair = _parseItxt(chunkData);
        if (pair != null) result[pair.key] = pair.value;
      } else if (type == 'IEND') {
        break;
      }
      offset = dataEnd + 4;
    }
    return result;
  }

  /// 向 PNG 写入/替换若干 `tEXt` 文本块（插在 `IEND` 之前，同名旧块会被剔除）。
  static Uint8List writeTextChunks(
    Uint8List pngBytes,
    Map<String, String> chunks,
  ) {
    final source = isPng(pngBytes) ? pngBytes : fallbackPng;
    final data = ByteData.sublistView(source);
    final out = BytesBuilder(copy: false)..add(_signature);
    final dropKeys = chunks.keys.map((k) => k.toLowerCase()).toSet();

    var offset = 8;
    var wroteInjected = false;
    while (offset + 12 <= source.length) {
      final length = data.getUint32(offset);
      final typeOffset = offset + 4;
      final dataStart = offset + 8;
      final dataEnd = dataStart + length;
      if (dataEnd + 4 > source.length) break;

      final type = latin1.decode(source.sublist(typeOffset, typeOffset + 4));
      final chunkData = source.sublist(dataStart, dataEnd);

      if (type == 'IEND') {
        _appendTextChunks(out, chunks);
        wroteInjected = true;
        out.add(source.sublist(offset, dataEnd + 4));
        break;
      }

      if (type == 'tEXt' || type == 'zTXt' || type == 'iTXt') {
        final nul = chunkData.indexOf(0);
        if (nul > 0) {
          final key = latin1.decode(chunkData.sublist(0, nul)).toLowerCase();
          if (dropKeys.contains(key)) {
            offset = dataEnd + 4;
            continue;
          }
        }
      }

      out.add(source.sublist(offset, dataEnd + 4));
      offset = dataEnd + 4;
    }

    if (!wroteInjected) {
      _appendTextChunks(out, chunks);
      out.add(_encodeChunk('IEND', Uint8List(0)));
    }
    return out.takeBytes();
  }

  static void _appendTextChunks(
    BytesBuilder out,
    Map<String, String> chunks,
  ) {
    for (final entry in chunks.entries) {
      final payload = BytesBuilder(copy: false)
        ..add(latin1.encode(entry.key))
        ..addByte(0)
        ..add(latin1.encode(entry.value));
      out.add(_encodeChunk('tEXt', payload.takeBytes()));
    }
  }

  static Uint8List _encodeChunk(String type, Uint8List chunkData) {
    final typeBytes = latin1.encode(type);
    final crcInput = Uint8List(4 + chunkData.length)
      ..setRange(0, 4, typeBytes)
      ..setRange(4, 4 + chunkData.length, chunkData);
    final crc = getCrc32(crcInput);

    final out = Uint8List(12 + chunkData.length);
    final view = ByteData.sublistView(out);
    view.setUint32(0, chunkData.length);
    out.setRange(4, 8, typeBytes);
    out.setRange(8, 8 + chunkData.length, chunkData);
    view.setUint32(8 + chunkData.length, crc);
    return out;
  }

  static ({String key, String value})? _parseText(Uint8List data) {
    final nul = data.indexOf(0);
    if (nul <= 0) return null;
    final key = latin1.decode(data.sublist(0, nul));
    final value = utf8.decode(data.sublist(nul + 1), allowMalformed: true);
    return (key: key, value: value);
  }

  static ({String key, String value})? _parseZtxt(Uint8List data) {
    final nul = data.indexOf(0);
    if (nul <= 0 || nul + 2 > data.length) return null;
    final key = latin1.decode(data.sublist(0, nul));
    final method = data[nul + 1];
    if (method != 0) return null;
    try {
      final inflated = ZLibDecoder().decodeBytes(data.sublist(nul + 2));
      return (key: key, value: utf8.decode(inflated, allowMalformed: true));
    } on Object {
      return null;
    }
  }

  static ({String key, String value})? _parseItxt(Uint8List data) {
    final nul1 = data.indexOf(0);
    if (nul1 <= 0 || nul1 + 3 >= data.length) return null;
    final key = latin1.decode(data.sublist(0, nul1));
    final compressed = data[nul1 + 1] == 1;
    final method = data[nul1 + 2];
    final nul2 = data.indexOf(0, nul1 + 3);
    if (nul2 < 0) return null;
    final nul3 = data.indexOf(0, nul2 + 1);
    if (nul3 < 0) return null;
    final textBytes = data.sublist(nul3 + 1);
    try {
      final raw = compressed && method == 0
          ? ZLibDecoder().decodeBytes(textBytes)
          : textBytes;
      return (key: key, value: utf8.decode(raw, allowMalformed: true));
    } on Object {
      return null;
    }
  }
}
