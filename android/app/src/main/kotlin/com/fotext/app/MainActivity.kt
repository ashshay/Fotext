package com.fotext.app

import android.content.Context
import android.net.ConnectivityManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fotext/network")
            .setMethodCallHandler { call, result ->
                if (call.method == "getSystemProxy") {
                    result.success(readSystemProxy())
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun readSystemProxy(): Map<String, Any>? {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val proxy = cm?.defaultProxy
            val host = proxy?.host?.trim().orEmpty()
            val port = proxy?.port ?: -1
            if (host.isNotEmpty() && port > 0) {
                return mapOf("host" to host, "port" to port)
            }
        } catch (_: Throwable) {
            // 某些 ROM 无权限读取 defaultProxy 时回退到 JVM 属性。
        }
        val propHost = System.getProperty("http.proxyHost")?.trim().orEmpty()
        val propPort = System.getProperty("http.proxyPort")?.trim()?.toIntOrNull() ?: -1
        if (propHost.isNotEmpty() && propPort > 0) {
            return mapOf("host" to propHost, "port" to propPort)
        }
        return null
    }
}
