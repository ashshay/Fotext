import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'studio_state.dart';

/// 开一个「详情页」：平板双栏进右栏，手机推整页。
///
/// 同一个页面在两处都成立——它不关心自己是被 push 还是被塞进右栏，
/// 所以章节、作品概览、设定卡这些页面都可以这么开。
Future<void> openDetail(
  BuildContext context,
  Widget page, {
  Object? selection,
}) {
  final pane = DetailPaneScope.maybeOf(context);
  if (pane != null && context.canShowTwoPane) {
    pane.show((_) => page, selection: selection);
    return Future.value();
  }
  return Navigator.of(context).push(CardPageRoute<void>(builder: (_) => page));
}

/// 整页跳转（不参与双栏）。
Future<void> pushPage(BuildContext context, Widget page) =>
    Navigator.of(context).push(CardPageRoute<void>(builder: (_) => page));

/// 把当前作品与章节写进写作现场，再进工作台。
Future<void> openStudio(
  BuildContext context, {
  required StudioState studio,
  required String bookId,
  String? chapterId,
  required Widget Function() builder,
}) {
  studio.open(bookId: bookId, chapterId: chapterId);
  return openDetail(context, builder(), selection: bookId);
}
