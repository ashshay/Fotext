import 'package:flutter/foundation.dart';

/// 作品工作台右栏的四块面板。
enum StudioPanel {
  ai('AI 共创'),
  outline('细纲与记忆'),
  lore('设定集'),
  notes('快照与批注');

  const StudioPanel(this.label);

  final String label;
}

/// 当前打开的写作现场。
///
/// 平板双栏下右栏要显示「这本书、这一章」的 AI 对话 / 细纲 / 设定集 / 批注，
/// 主栏换章时右栏跟着换；手机单栏则用弹层呈现，同样读这一份状态。
/// 已写作 [writeMode]：false = 阅读态，true = 文本态——顶栏胶囊一键互切时
/// 两边看到的是同一段（[anchorOffset] 是共享的段落锚点）。
class StudioState extends ChangeNotifier {
  String _bookId = '';
  String _chapterId = '';
  StudioPanel _panel = StudioPanel.ai;
  bool _writeMode = true;
  bool _zenMode = false;
  bool _railCollapsed = false;
  int _anchorOffset = 0;

  /// 每投递一次 AI 请求就 +1，右栏的对话流据此决定是否滚动到底。
  int _aiTick = 0;

  String get bookId => _bookId;
  String get chapterId => _chapterId;
  StudioPanel get panel => _panel;
  bool get writeMode => _writeMode;
  bool get zenMode => _zenMode;
  bool get railCollapsed => _railCollapsed;
  int get anchorOffset => _anchorOffset;
  int get aiTick => _aiTick;

  void open({required String bookId, String? chapterId}) {
    var changed = false;
    if (_bookId != bookId) {
      _bookId = bookId;
      changed = true;
    }
    if (chapterId != null && _chapterId != chapterId) {
      _chapterId = chapterId;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void selectChapter(String chapterId) {
    if (_chapterId == chapterId) return;
    _chapterId = chapterId;
    _anchorOffset = 0;
    notifyListeners();
  }

  void setPanel(StudioPanel panel) {
    if (_panel == panel) return;
    _panel = panel;
    notifyListeners();
  }

  /// 文本态 ⇄ 阅读态：胶囊互切时把锚点带上，画面停在同一自然段。
  void setWriteMode(bool value) {
    if (_writeMode == value) return;
    _writeMode = value;
    notifyListeners();
  }

  void toggleWriteMode() => setWriteMode(!_writeMode);

  void setZenMode(bool value) {
    if (_zenMode == value) return;
    _zenMode = value;
    notifyListeners();
  }

  void toggleRail() {
    _railCollapsed = !_railCollapsed;
    notifyListeners();
  }

  void setAnchor(int offset) {
    if (_anchorOffset == offset) return;
    _anchorOffset = offset;
    notifyListeners();
  }

  void bumpAi() {
    _aiTick++;
    notifyListeners();
  }

  void close() {
    _bookId = '';
    _chapterId = '';
    _anchorOffset = 0;
    notifyListeners();
  }
}
