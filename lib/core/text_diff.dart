/// 字词级文本差分（Myers 最短编辑脚本），驱动「AI 改写审阅卡」的增删高亮。
///
/// 设计边界：
/// * 只依赖 `dart:core` 与 `dart:math`，不引入任何第三方包，单测可直接跑；
/// * 中文友好：一个汉字 / 一个标点各算一个 token，连续英文单词、连续空白（含换行）各算一个；
/// * 性能护栏见 [wordDiff] 与 [kDiffTokenLimit]：先剥公共前后缀再跑 diff，
///   单侧 token 数超过阈值直接退化成「整段替换」，保证在手机上不卡死。
library;

import 'dart:math' as math;

/// 一行的差异类型。
enum DiffKind {
  /// 两侧一致，不上色。
  equal,

  /// 新稿多出来的内容（绿色）。
  insert,

  /// 旧稿被删掉的内容（红色删除线）。
  delete,
}

/// 一段差异片段：[kind] 为 [DiffKind.equal] 时 [text] 是两侧共有的原文。
class DiffSpan {
  const DiffSpan(this.kind, this.text);

  final DiffKind kind;
  final String text;

  /// 是否为公共部分；UI 用它决定要不要上色。
  bool get isEqual => kind == DiffKind.equal;

  @override
  String toString() => 'DiffSpan(${kind.name}, ${text.length}字)';
}

/// 单侧 token 数超过它就不再跑 Myers，直接返回「删旧全文 + 插新全文」。
///
/// 20000 个 token 大致相当于 2 万字的单章，远超正常章节体量；
/// 真到这个量级时，逐字高亮对人已经没有阅读价值，而 O(ND) 的最坏开销会拖垮 UI 线程。
const int kDiffTokenLimit = 20000;

/// 整次 diff 允许消耗的「单位工作量」上限（横竖扫描各计 1）。
///
/// token 数没超阈值也可能遇到「两稿完全不像」的极端输入（编辑距离接近 N+M，
/// 此时 Myers 退化为平方级）。预算耗尽后剩下的片段一律按整段替换处理，
/// 结果仍然满足「equal+insert = 新文本」，只是高亮粒度变粗。
const int _kWorkBudget = 24000000;

/// 递归深度上限：正常文本的中分递归深度是 O(log N)，这里只是防病态输入。
const int _kMaxDepth = 64;

// ---------------------------------------------------------------------------
// 公开 API
// ---------------------------------------------------------------------------

/// 字词级 diff：把文本切成 token（一个汉字 / 一个连续英文单词 / 一个标点 /
/// 一个空白串各算一个 token），在 token 序列上跑 Myers 最短编辑脚本，返回**未合并**的 spans。
///
/// * 两侧完全相同（含都为空串）时返回单个 [DiffKind.equal]，空串则返回空列表；
/// * 单侧 token 数超过 [kDiffTokenLimit] 时退化为「整段删除 + 整段插入」；
/// * 返回的 spans 按顺序拼接即可还原文本，不做相邻同类合并，UI 请用 [coalesce] 或
///   [diffForReview]。
List<DiffSpan> wordDiff(String oldText, String newText) {
  if (oldText == newText) {
    return oldText.isEmpty
        ? const <DiffSpan>[]
        : [DiffSpan(DiffKind.equal, oldText)];
  }
  final oldTokens = _tokenizeWords(oldText);
  final newTokens = _tokenizeWords(newText);
  final ops = _computeOps(oldTokens, newTokens);
  return _spansFromOps(ops, oldTokens, newTokens);
}

/// 以自然段为 token 的 diff（段落级差异，用于审稿报告）。
///
/// 每个 token 是「一段正文 + 它后面的换行串」，所以 spans 拼回去仍等于原文；
/// 段序调换会表现为一次 delete + 一次 insert，公共段落到 [DiffKind.equal]。
List<DiffSpan> paragraphDiff(String oldText, String newText) {
  if (oldText == newText) {
    return oldText.isEmpty
        ? const <DiffSpan>[]
        : [DiffSpan(DiffKind.equal, oldText)];
  }
  final oldTokens = _tokenizeParagraphs(oldText);
  final newTokens = _tokenizeParagraphs(newText);
  final ops = _computeOps(oldTokens, newTokens);
  return _spansFromOps(ops, oldTokens, newTokens);
}

/// 把相邻同类 span 合并，去掉空串；供 UI 直接上色。
///
/// 幂等：对已经合并过的结果再调用一次，返回值内容不变。
List<DiffSpan> coalesce(List<DiffSpan> spans) {
  final out = <DiffSpan>[];
  final buffer = StringBuffer();
  DiffKind? pending;
  for (final span in spans) {
    if (span.text.isEmpty) continue;
    if (pending != null && span.kind != pending) {
      out.add(DiffSpan(pending, buffer.toString()));
      buffer.clear();
    }
    pending = span.kind;
    buffer.write(span.text);
  }
  if (pending != null && buffer.isNotEmpty) {
    out.add(DiffSpan(pending, buffer.toString()));
  }
  return out;
}

/// 差异统计：新增 / 删除的字符数（按 `text.length` 计）。
///
/// 完全相同或都为空串时返回 `(added: 0, removed: 0)`；
/// 超长退化时 added 是新全文长度、removed 是旧全文长度。
({int added, int removed}) diffStats(String oldText, String newText) {
  final oldTokens = _tokenizeWords(oldText);
  final newTokens = _tokenizeWords(newText);
  final ops = _computeOps(oldTokens, newTokens);
  var added = 0;
  var removed = 0;
  var i = 0;
  var j = 0;
  for (final op in ops) {
    switch (op.kind) {
      case DiffKind.equal:
        i += op.count;
        j += op.count;
      case DiffKind.delete:
        for (var k = 0; k < op.count; k++) {
          removed += oldTokens[i + k].length;
        }
        i += op.count;
      case DiffKind.insert:
        for (var k = 0; k < op.count; k++) {
          added += newTokens[j + k].length;
        }
        j += op.count;
    }
  }
  return (added: added, removed: removed);
}

/// 合并后的字词级 diff（= `coalesce(wordDiff(...))`），审阅卡主要用这个。
List<DiffSpan> diffForReview(String oldText, String newText) =>
    coalesce(wordDiff(oldText, newText));

/// 相似度 0..1：完全一致为 1，完全不沾为 0。
///
/// 口径是「公共 token 数 / 较长序列的长度」：分母取两侧 token 数的较大者，
/// 所以多写一大段会把相似度拉低，删掉一半也同理。两侧都为空时视为完全一致。
double similarity(String oldText, String newText) {
  if (oldText == newText) return 1.0;
  final oldTokens = _tokenizeWords(oldText);
  final newTokens = _tokenizeWords(newText);
  final denominator = math.max(oldTokens.length, newTokens.length);
  if (denominator == 0) return 1.0;
  final ops = _computeOps(oldTokens, newTokens);
  var common = 0;
  for (final op in ops) {
    if (op.kind == DiffKind.equal) common += op.count;
  }
  return (common / denominator).clamp(0.0, 1.0);
}

/// 把 spans 还原成新文本（insert + equal 的拼接）。
///
/// 传 [wordDiff] / [paragraphDiff] / [coalesce] / [diffForReview] 的结果都可以。
String textOfNewSide(List<DiffSpan> spans) {
  final buffer = StringBuffer();
  for (final span in spans) {
    if (span.kind != DiffKind.delete) buffer.write(span.text);
  }
  return buffer.toString();
}

/// 把 spans 还原成旧文本（delete + equal 的拼接）。
String textOfOldSide(List<DiffSpan> spans) {
  final buffer = StringBuffer();
  for (final span in spans) {
    if (span.kind != DiffKind.insert) buffer.write(span.text);
  }
  return buffer.toString();
}

// ---------------------------------------------------------------------------
// 切词
// ---------------------------------------------------------------------------

/// 按「汉字 / 英文单词 / 标点 / 空白串」切 token，切出来的字符串首尾相接等于原文。
List<String> _tokenizeWords(String text) {
  final tokens = <String>[];
  final n = text.length;
  var i = 0;
  while (i < n) {
    final cu = text.codeUnitAt(i);
    final start = i;
    if (_isSpace(cu)) {
      i++;
      while (i < n && _isSpace(text.codeUnitAt(i))) {
        i++;
      }
    } else if (_isWordChar(cu)) {
      i++;
      while (i < n && _isWordChar(text.codeUnitAt(i))) {
        i++;
      }
    } else if (_isHighSurrogate(cu) &&
        i + 1 < n &&
        _isLowSurrogate(text.codeUnitAt(i + 1))) {
      // emoji 等增补平面字符整体算一个 token，避免把代理对劈开
      i += 2;
    } else {
      i++;
    }
    tokens.add(text.substring(start, i));
  }
  return tokens;
}

/// 按自然段切 token：每段正文连同它后面的换行串一起构成一个 token。
List<String> _tokenizeParagraphs(String text) {
  final tokens = <String>[];
  final n = text.length;
  var i = 0;
  while (i < n) {
    final start = i;
    while (i < n && text.codeUnitAt(i) != 0x0A && text.codeUnitAt(i) != 0x0D) {
      i++;
    }
    while (i < n &&
        (text.codeUnitAt(i) == 0x0A || text.codeUnitAt(i) == 0x0D)) {
      i++;
    }
    tokens.add(text.substring(start, i));
  }
  return tokens;
}

bool _isSpace(int cu) =>
    cu == 0x20 || // 空格
    cu == 0x09 || // \t
    cu == 0x0A || // \n
    cu == 0x0B || // \v
    cu == 0x0C || // \f
    cu == 0x0D || // \r
    cu == 0xA0 || // 不换行空格
    cu == 0x3000; // 全角空格

bool _isWordChar(int cu) =>
    (cu >= 0x30 && cu <= 0x39) || // 0-9
    (cu >= 0x41 && cu <= 0x5A) || // A-Z
    (cu >= 0x61 && cu <= 0x7A) || // a-z
    cu == 0x5F || // _
    cu == 0x27; // '

bool _isHighSurrogate(int cu) => cu >= 0xD800 && cu <= 0xDBFF;

bool _isLowSurrogate(int cu) => cu >= 0xDC00 && cu <= 0xDFFF;

// ---------------------------------------------------------------------------
// Myers diff（线性空间，中分递归）
// ---------------------------------------------------------------------------

class _Op {
  const _Op(this.kind, this.count);

  final DiffKind kind;
  final int count;
}

class _Budget {
  _Budget(this.left);

  int left;

  bool get exhausted => left <= 0;

  void spend(int units) => left -= units;
}

/// 在 token id 序列上求最短编辑脚本，返回按顺序排列的 [_Op]。
///
/// 这里的 [oldTokens] / [newTokens] 只用于计数与退化判断，比较发生在 intern 后的 id 上。
List<_Op> _computeOps(List<String> oldTokens, List<String> newTokens) {
  final ops = <_Op>[];
  final n = oldTokens.length;
  final m = newTokens.length;
  if (n == 0 && m == 0) return ops;
  if (n > kDiffTokenLimit || m > kDiffTokenLimit) {
    // 超长退化：不跑 diff，整段替换
    if (n > 0) ops.add(_Op(DiffKind.delete, n));
    if (m > 0) ops.add(_Op(DiffKind.insert, m));
    return ops;
  }
  if (n == 0) {
    ops.add(_Op(DiffKind.insert, m));
    return ops;
  }
  if (m == 0) {
    ops.add(_Op(DiffKind.delete, n));
    return ops;
  }
  final table = <String, int>{};
  final a = _intern(oldTokens, table);
  final b = _intern(newTokens, table);
  _diffCore(a, 0, n, b, 0, m, ops, 0, _Budget(_kWorkBudget));
  return ops;
}

List<int> _intern(List<String> tokens, Map<String, int> table) {
  final ids = List<int>.filled(tokens.length, 0);
  for (var i = 0; i < tokens.length; i++) {
    final id = table.putIfAbsent(tokens[i], () => table.length);
    ids[i] = id;
  }
  return ids;
}

void _diffCore(
  List<int> a,
  int aLo,
  int aHi,
  List<int> b,
  int bLo,
  int bHi,
  List<_Op> out,
  int depth,
  _Budget budget,
) {
  final aStart = aLo;

  // 1) 剥掉公共前缀
  while (aLo < aHi && bLo < bHi && a[aLo] == b[bLo]) {
    aLo++;
    bLo++;
  }
  final prefix = aLo - aStart;

  // 2) 剥掉公共后缀
  final aEnd = aHi;
  while (aHi > aLo && bHi > bLo && a[aHi - 1] == b[bHi - 1]) {
    aHi--;
    bHi--;
  }
  final suffix = aEnd - aHi;

  if (prefix > 0) out.add(_Op(DiffKind.equal, prefix));

  if (aLo == aHi) {
    if (bHi > bLo) out.add(_Op(DiffKind.insert, bHi - bLo));
  } else if (bLo == bHi) {
    out.add(_Op(DiffKind.delete, aHi - aLo));
  } else if (depth >= _kMaxDepth || budget.exhausted) {
    out.add(_Op(DiffKind.delete, aHi - aLo));
    out.add(_Op(DiffKind.insert, bHi - bLo));
  } else {
    final split = _bisect(a, aLo, aHi, b, bLo, bHi, budget);
    final degenerate =
        (split.x <= aLo && split.y <= bLo) ||
        (split.x >= aHi && split.y >= bHi);
    if (degenerate) {
      out.add(_Op(DiffKind.delete, aHi - aLo));
      out.add(_Op(DiffKind.insert, bHi - bLo));
    } else {
      _diffCore(a, aLo, split.x, b, bLo, split.y, out, depth + 1, budget);
      _diffCore(a, split.x, aHi, b, split.y, bHi, out, depth + 1, budget);
    }
  }

  if (suffix > 0) out.add(_Op(DiffKind.equal, suffix));
}

/// Myers 论文里的「中分」（middle snake）：前向与反向同时跑，找到重叠点。
///
/// 只开两个 `2 * maxD` 的数组，空间是 O(N + M)；找不到重叠点（或预算耗尽）时返回
/// 区间末端，调用方据此退化成整段替换。
({int x, int y}) _bisect(
  List<int> a,
  int aLo,
  int aHi,
  List<int> b,
  int bLo,
  int bHi,
  _Budget budget,
) {
  final n = aHi - aLo;
  final m = bHi - bLo;
  final maxD = (n + m + 1) ~/ 2;
  final vLength = 2 * maxD + 2;
  final vOffset = maxD;
  final v1 = List<int>.filled(vLength, -1);
  final v2 = List<int>.filled(vLength, -1);
  v1[vOffset + 1] = 0;
  v2[vOffset + 1] = 0;
  final delta = n - m;
  final front = delta.isOdd;

  var k1start = 0;
  var k1end = 0;
  var k2start = 0;
  var k2end = 0;

  for (var d = 0; d < maxD; d++) {
    budget.spend(4 * d + 4);
    if (budget.exhausted) return (x: aHi, y: bHi);

    for (var k1 = -d + k1start; k1 <= d - k1end; k1 += 2) {
      final k1Offset = vOffset + k1;
      int x1;
      if (k1 == -d || (k1 != d && v1[k1Offset - 1] < v1[k1Offset + 1])) {
        x1 = v1[k1Offset + 1];
      } else {
        x1 = v1[k1Offset - 1] + 1;
      }
      var y1 = x1 - k1;
      while (x1 < n && y1 < m && a[aLo + x1] == b[bLo + y1]) {
        x1++;
        y1++;
      }
      v1[k1Offset] = x1;
      if (x1 > n) {
        k1end += 2;
      } else if (y1 > m) {
        k1start += 2;
      } else if (front) {
        final k2Offset = vOffset + delta - k1;
        if (k2Offset >= 0 && k2Offset < vLength && v2[k2Offset] != -1) {
          final x2 = n - v2[k2Offset];
          if (x1 >= x2) return (x: aLo + x1, y: bLo + y1);
        }
      }
    }

    for (var k2 = -d + k2start; k2 <= d - k2end; k2 += 2) {
      final k2Offset = vOffset + k2;
      int x2;
      if (k2 == -d || (k2 != d && v2[k2Offset - 1] < v2[k2Offset + 1])) {
        x2 = v2[k2Offset + 1];
      } else {
        x2 = v2[k2Offset - 1] + 1;
      }
      var y2 = x2 - k2;
      while (x2 < n && y2 < m && a[aHi - x2 - 1] == b[bHi - y2 - 1]) {
        x2++;
        y2++;
      }
      v2[k2Offset] = x2;
      if (x2 > n) {
        k2end += 2;
      } else if (y2 > m) {
        k2start += 2;
      } else if (!front) {
        final k1Offset = vOffset + delta - k2;
        if (k1Offset >= 0 && k1Offset < vLength && v1[k1Offset] != -1) {
          final x1 = v1[k1Offset];
          final y1 = x1 - (k1Offset - vOffset);
          final x2Abs = n - x2;
          if (x1 >= x2Abs) return (x: aLo + x1, y: bLo + y1);
        }
      }
    }
  }
  return (x: aHi, y: bHi);
}

List<DiffSpan> _spansFromOps(
  List<_Op> ops,
  List<String> oldTokens,
  List<String> newTokens,
) {
  final spans = <DiffSpan>[];
  var i = 0;
  var j = 0;
  for (final op in ops) {
    if (op.count <= 0) continue;
    switch (op.kind) {
      case DiffKind.equal:
        spans.add(
          DiffSpan(DiffKind.equal, oldTokens.sublist(i, i + op.count).join()),
        );
        i += op.count;
        j += op.count;
      case DiffKind.delete:
        spans.add(
          DiffSpan(DiffKind.delete, oldTokens.sublist(i, i + op.count).join()),
        );
        i += op.count;
      case DiffKind.insert:
        spans.add(
          DiffSpan(DiffKind.insert, newTokens.sublist(j, j + op.count).join()),
        );
        j += op.count;
    }
  }
  return spans;
}
