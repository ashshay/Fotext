import 'package:flutter/foundation.dart';

/// 顶栏 / 底栏滚动隐藏与底栏双击刷新的联动控制器。
///
/// 四格（书架 / 酒馆 / 工坊 / 我的）各有一个刷新计数，页面只监听自己那个；
/// [hidden] 是顶底栏共用的显隐状态，由 [ChromeScrollListener] 驱动。
class ChromeController extends ChangeNotifier {
  bool _hidden = false;
  int _shelfRefresh = 0;
  int _tavernRefresh = 0;
  int _workshopRefresh = 0;
  int _studioRefresh = 0;

  bool get hidden => _hidden;
  int get shelfRefreshCount => _shelfRefresh;
  int get tavernRefreshCount => _tavernRefresh;
  int get workshopRefreshCount => _workshopRefresh;
  int get studioRefreshCount => _studioRefresh;

  void setHidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    notifyListeners();
  }

  void requestShelfRefresh() {
    _shelfRefresh++;
    notifyListeners();
  }

  void requestTavernRefresh() {
    _tavernRefresh++;
    notifyListeners();
  }

  void requestWorkshopRefresh() {
    _workshopRefresh++;
    notifyListeners();
  }

  void requestStudioRefresh() {
    _studioRefresh++;
    notifyListeners();
  }
}
