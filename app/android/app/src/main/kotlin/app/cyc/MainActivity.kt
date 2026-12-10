package app.cyc

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 给 Dart 侧探测 Android API level（决定是否用 gpu-next）和 GLES 版本（决定 gpu 路径能否用 compute）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cycani/platform")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "androidSdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "openglesVersion" -> {
                        try {
                            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                            // 形如 "3.2"；拿不到时返回 null，Dart 侧按不支持处理。
                            result.success(am.deviceConfigurationInfo.glEsVersion)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
