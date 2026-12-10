// 手势要用到的两个系统能力：媒体音量、屏幕亮度。
// 抽成接口是为了让播放控制器能脱离平台通道做单测。

import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:screen_brightness/screen_brightness.dart';

/// 系统媒体音量，范围 0–100。Android 上调的是媒体音量，
/// 播放期间会关掉系统自己的音量条，由播放器的 HUD 来显示。
abstract class SystemVolume {
  Future<double> getVolume();
  Future<void> setVolume(double volume);

  /// 音量被按键等外部因素改变时回调。
  void listen(void Function(double volume) listener);
  void removeListener();

  /// 是否允许系统在调音量时弹自己的音量条。
  Future<void> setShowSystemUI(bool shown);
}

class FlutterSystemVolume implements SystemVolume {
  const FlutterSystemVolume();

  @override
  Future<double> getVolume() async => ((await FlutterVolumeController.getVolume()) ?? 0) * 100;

  @override
  Future<void> setVolume(double volume) =>
      FlutterVolumeController.setVolume(volume.clamp(0.0, 100.0) / 100);

  @override
  void listen(void Function(double volume) listener) {
    FlutterVolumeController.addListener((double? value) => listener((value ?? 0) * 100));
  }

  @override
  void removeListener() => FlutterVolumeController.removeListener();

  @override
  Future<void> setShowSystemUI(bool shown) => FlutterVolumeController.updateShowSystemUI(shown);
}

/// 应用窗口亮度，范围 0–1。只影响当前窗口，退出播放页时恢复。
abstract class DisplayBrightness {
  Future<double> get();
  Future<void> set(double value);
  Future<void> reset();
}

class ScreenBrightnessGateway implements DisplayBrightness {
  const ScreenBrightnessGateway();

  @override
  Future<double> get() => ScreenBrightness.instance.application;

  @override
  Future<void> set(double value) => ScreenBrightness.instance.setApplicationScreenBrightness(value);

  @override
  Future<void> reset() => ScreenBrightness.instance.resetApplicationScreenBrightness();
}
