// 平台能力探测。目前只用来决定 Android 上的视频输出：是否走 gpu-next。
//
// 与 Kazumi 的选择一致：Android 14（API 34）及以上用基于 Vulkan 的 gpu-next
// （着色器性能更好），13 及以下回落 gpu，避免部分机型 Vulkan 支持不佳导致黑屏。

import 'dart:io';

import 'package:flutter/services.dart';

class PlatformCaps {
  PlatformCaps._();

  /// Android API level（Build.VERSION.SDK_INT）；其它平台或读取失败时为 null。
  static int? androidSdk;

  /// OpenGL ES 版本字符串，形如 "3.2"；其它平台或读取失败时为 null。
  static String? openglesVersion;

  static const MethodChannel _channel = MethodChannel('cycani/platform');

  /// 首帧之后后台调用一次即可（main 里 unawaited），把 SDK level 缓存下来。
  /// 读的时候直接取；还没回来时是 null，播放器会退回 gpu（默认值）。
  static Future<void> load() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      androidSdk = await _channel.invokeMethod<int>('androidSdkInt');
    } catch (_) {
      androidSdk = null;
    }
    try {
      openglesVersion = await _channel.invokeMethod<String>('openglesVersion');
    } catch (_) {
      openglesVersion = null;
    }
  }

  /// OpenGL ES 是否 ≥ 3.1（3.1 才引入计算着色器/SSBO）。
  /// 用于决定 vo=gpu（GLES）路径能不能用 Anime4K 的 compute 变体。
  static bool get glesSupportsCompute {
    final String? v = openglesVersion;
    if (v == null) return false;
    final List<String> parts = v.split('.');
    final int major = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
    final int minor = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
    return major > 3 || (major == 3 && minor >= 1);
  }

  /// 默认视频输出 vo：统一用 gpu（OpenGL ES）。
  ///
  /// 官方 App 的播放器配置也是 `vo=gpu + gpu-context=android + opengl-es=yes`，
  /// 走 OpenGL ES 初始化明显更快；gpu-next（Vulkan + shaderc）首帧要多花 1–2 秒，
  /// 在网络已经不慢之后就成了起播的主要开销。需要 compute 着色器/超分性能时，
  /// 用户仍可在「播放设置」里手动选 gpu-next。
  static String get defaultVideoOutput => 'gpu';
}
