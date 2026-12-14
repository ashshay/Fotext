import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'widgets/common.dart';

/// 用系统浏览器打开站外链接；失败时给一句能看懂的提示。
Future<void> openExternalUrl(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return;
  }
  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      showFrostedToast(context, '没有找到可用的浏览器', level: BannerLevel.warning);
    }
  } on Object {
    if (context.mounted) {
      showFrostedToast(context, '打开链接失败，请检查是否安装了浏览器', level: BannerLevel.error);
    }
  }
}
