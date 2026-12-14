import 'dart:io';

import 'package:flutter/services.dart';

/// 让 Dart 的 `HttpClient`（含 Dio）在 Android 上自动跟随系统 HTTP 代理。
///
/// Android 上走 TUN/VPN 时系统代理通常为空（直接返回 `DIRECT` 由 TUN 接管）；
/// 若用户在 Wi-Fi 或代理工具里开的是系统 HTTP 代理，原生 `ConnectivityManager`
/// 能读到 `host:port`，这里自动转成 `PROXY host:port; DIRECT`。
class FotextSystemProxy extends HttpOverrides {
  FotextSystemProxy._();

  static const MethodChannel _channel = MethodChannel('fotext/network');
  static final FotextSystemProxy instance = FotextSystemProxy._();

  String? _proxyDirective;

  static Future<void> initAndRefresh() async {
    if (!Platform.isAndroid) return;
    HttpOverrides.global = instance;
    await instance.refresh();
  }

  Future<void> refresh() async {
    if (!Platform.isAndroid) return;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getSystemProxy',
      );
      final host = '${raw?['host'] ?? ''}'.trim();
      final port = (raw?['port'] as num?)?.toInt() ?? 0;
      if (host.isNotEmpty && port > 0) {
        _proxyDirective = 'PROXY $host:$port; DIRECT';
      } else {
        _proxyDirective = null;
      }
    } on Object {
      // 单测或未注册平台通道时保持直连。
    }
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      final host = uri.host.toLowerCase();
      if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
        return 'DIRECT';
      }
      return _proxyDirective ?? HttpClient.findProxyFromEnvironment(uri);
    };
    return client;
  }
}
