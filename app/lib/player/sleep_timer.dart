// 定时关闭：倒计时结束后暂停播放（Kazumi 的 TimedShutdownService 简化成页面级对象）。

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../kazumi/format.dart';

class SleepTimer extends ChangeNotifier {
  SleepTimer({this._onExpired, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final void Function()? _onExpired;
  final DateTime Function() _now;
  Timer? _timer;
  DateTime? _deadline;

  bool get isActive => _timer != null;

  /// 还剩多久；没在计时时为 null。
  Duration? get remaining {
    final DateTime? deadline = _deadline;
    if (deadline == null) {
      return null;
    }
    return deadline.difference(_now());
  }

  String get label {
    final Duration? value = remaining;
    if (value == null || value <= Duration.zero) {
      return '定时关闭';
    }
    return '定时关闭 (${durationToString(value)})';
  }

  void start(Duration duration) {
    _timer?.cancel();
    _deadline = _now().add(duration);
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer _) => _onTick());
    notifyListeners();
  }

  void _onTick() {
    if ((remaining ?? Duration.zero) <= Duration.zero) {
      cancel();
      _onExpired?.call();
      return;
    }
    notifyListeners();
  }

  void cancel() {
    if (_timer == null) {
      return;
    }
    _timer!.cancel();
    _timer = null;
    _deadline = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
