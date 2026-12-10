// 把打包进 assets 的 Anime4K 着色器复制到应用目录，再把绝对路径交给 mpv。
// mpv 不能直接读 Flutter 的 assets，必须先落成真实文件（Kazumi 的 ShaderAssetService 同思路）。
//
// 不再在启动时拷贝：只有第一次真正开启超分时才落盘（见 [ensurePrepared]），
// 避免每次冷启动都做一遍文件 IO。

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'video_enhance.dart';

class ShaderAssets {
  ShaderAssets._();

  static String? _directory;

  /// 着色器所在目录；还没准备好时为 null。
  static String? get directory => _directory;

  static Future<void>? _preparing;

  /// 需要着色器时调用一次：把 assets/shaders 下的 glsl 写到 <应用支持目录>/anime_shaders。
  /// 失败不抛（比如桌面平台没配好），只是超分不可用。重复 / 并发调用安全。
  static Future<void> prepare() {
    if (_directory != null) return Future<void>.value();
    return _preparing ??= _doPrepare().whenComplete(() => _preparing = null);
  }

  /// 准备并返回目录；失败返回 null。
  static Future<String?> ensurePrepared() async {
    if (_directory == null) await prepare();
    return _directory;
  }

  static Future<void> _doPrepare() async {
    try {
      final Directory base = await getApplicationSupportDirectory();
      final Directory dir = Directory('${base.path}/anime_shaders');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      for (final String name in kShaderAssets) {
        final File target = File('${dir.path}/$name');
        final ByteData data = await rootBundle.load('assets/shaders/$name');
        final Uint8List bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        // 总是覆盖写：升级后 shader 内容可能变化但长度接近，按长度跳过会留下旧文件。
        await target.writeAsBytes(bytes, flush: true);
      }
      _directory = dir.path;
    } catch (_) {
      _directory = null;
    }
  }
}
