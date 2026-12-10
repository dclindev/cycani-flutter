// 记录根 Navigator 当前最上层的路由，供播放器判断「是否被一个整页路由盖住」。
// 播放器全屏时需要保持沉浸式；只有被真正的整页（如登录页）盖住才恢复系统栏，
// 而弹窗 / 底部弹层（PopupRoute）不应该让状态栏冒出来。

import 'package:flutter/widgets.dart';

class AppRouteObserver extends NavigatorObserver {
  AppRouteObserver._();

  static final AppRouteObserver instance = AppRouteObserver._();

  /// 根 Navigator 栈顶路由（无则为 null）。
  final ValueNotifier<Route<dynamic>?> topRoute = ValueNotifier<Route<dynamic>?>(null);

  final List<Route<dynamic>> _stack = <Route<dynamic>>[];

  void _syncTop() {
    topRoute.value = _stack.isEmpty ? null : _stack.last;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    _syncTop();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _syncTop();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _syncTop();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) {
      final int index = _stack.indexOf(oldRoute);
      if (index >= 0 && newRoute != null) {
        _stack[index] = newRoute;
      } else if (index >= 0) {
        _stack.removeAt(index);
      }
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
    _syncTop();
  }
}
