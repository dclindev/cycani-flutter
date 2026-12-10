# Flutter 引擎通过 JNI 按类名/方法名访问部分 embedding 类，整体保留最稳妥。
-keep class io.flutter.** { *; }
# 各插件的注册入口由 GeneratedPluginRegistrant 直接引用，保留一层以防反射注册。
-keep class io.flutter.plugins.** { *; }
-keep class com.alexmercerind.** { *; }
-keep class com.github.dart_lang.jni.** { *; }

# Flutter 引擎里只有「Play 延迟组件」用到 Play Core，本工程不用；缺类仅告警。
-dontwarn com.google.android.play.core.**

# 只做裁剪、不做改名：崩溃堆栈仍可读，也避免 JNI/反射按名字找类时被改名坑到。
-dontobfuscate
