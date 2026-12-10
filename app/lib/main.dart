import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'player/platform_caps.dart';
import 'services/error_log.dart';
import 'shell.dart';
import 'state/session.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 全局兜底：框架异常和未捕获的异步异常都落一份到「存储与日志 → 错误日志」。
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    ErrorLog.instance.error(
      'flutter',
      details.exceptionAsString(),
      error: details.exception,
      stack: details.stack,
    );
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    ErrorLog.instance.error('uncaught', error, error: error, stack: stack);
    return true;
  };

  // media_kit（libmpv）不在这里加载：它只在进播放页前用（见 DetailPage._play），
  // 冷启动不必为 22.8MB 的 .so 付这 100–300ms。
  // 桌面端（Windows）没有竖屏锁定与系统栏，这些调用在那里可能抛 MissingPluginException，
  // 不能让它挡住 runApp。
  try {
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ));
  } catch (e) {
    debugPrint('[startup] 设置窗口方向/系统栏失败（桌面端正常）：$e');
  }

  final session = Session();
  final settings = AppSettings();
  try {
    await Future.wait<void>(<Future<void>>[
      session.load(),
      settings.load(),
    ]);
  } catch (e, stack) {
    // 初始化失败也让界面起来，用默认值继续；错误留给「错误日志」排查。
    ErrorLog.instance.error('startup', '初始化失败', error: e, stack: stack);
  }

  // 平台能力探测只是给播放器选 vo 用，没必要挡住首帧：先发出去，等用户点开播放时早就回来了。
  unawaited(PlatformCaps.load());

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider<AppSettings>.value(value: settings),
      ],
      child: CycThemeBuilder(settings: settings, child: const AppShell()),
    ),
  );
}
