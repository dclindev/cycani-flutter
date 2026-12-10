// 封面图磁盘缓存：Flutter 的 ImageCache 只存在于内存（约 100MB），
// 一旦被淘汰，返回列表时封面就要重新走网络 —— 看起来就是“页面重载”。
// 这里用 flutter_cache_manager 落盘，二次进入直接从磁盘解码。
//
// 另外，站点封面源图很大（实测 2912×4096 / 2MB 一张），按原尺寸解码一张就要
// ~47MB 内存，十几张就能打满 ImageCache。所以解码宽度按「显示宽度 × dpr」来取，
// 见 [coverDecodeWidth]。

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// 站点图片走百度图床代理，带上站点 Referer/UA 更稳（部分 CDN 对裸 UA 限流）。
const Map<String, String> kImageHeaders = <String, String>{
  'Referer': 'https://www.cycani.org/',
  'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
};

/// 把显示宽度（逻辑像素）换算成解码宽度（物理像素）。
///
/// 源图动辄 2912×4096，按显示尺寸解码能把单张从 ~47MB 降到 1MB 以内。
/// 按 64px 分桶，避免同一张图因 1–2px 的布局差异产生多份解码结果。
int coverDecodeWidth(double logicalWidth, double devicePixelRatio, {int max = 1440}) {
  // 网格里常见 `double.infinity`（宽度由父级决定），不能直接取整。
  if (!logicalWidth.isFinite || logicalWidth <= 0) return max;
  final int px = (logicalWidth * devicePixelRatio).round();
  final int bucketed = ((px + 63) ~/ 64) * 64;
  return bucketed.clamp(64, max);
}

class CoverImageProvider extends ImageProvider<CoverImageProvider> {
  final String url;

  /// 解码宽度（物理像素）；null 表示按原图尺寸解码。
  final int? cacheWidth;

  const CoverImageProvider(this.url, {this.cacheWidth});

  static final Map<String, Future<ui.Codec>> _inflight = <String, Future<ui.Codec>>{};

  /// 同一张图在不同显示尺寸下要分开解码，所以缓存键要带上解码宽度。
  String get _key => cacheWidth == null ? url : '$url@$cacheWidth';

  @override
  Future<CoverImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CoverImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(CoverImageProvider key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _loadCodec(key._key, key.url, key.cacheWidth, decode),
      scale: 1.0,
      debugLabel: key.url,
    );
  }

  static Future<ui.Codec> _loadCodec(String key, String url, int? cacheWidth, ImageDecoderCallback decode) {
    // 同一张图并发请求时只解码一次
    final running = _inflight[key];
    if (running != null) return running;
    final future = _decode(url, cacheWidth, decode);
    _inflight[key] = future;
    future.whenComplete(() => _inflight.remove(key));
    return future;
  }

  static Future<ui.Codec> _decode(String url, int? cacheWidth, ImageDecoderCallback decode) async {
    final file = await DefaultCacheManager().getSingleFile(url, headers: kImageHeaders);
    // 直接从文件建 buffer，省掉 readAsBytes 那份整图拷贝。
    ui.ImmutableBuffer buffer;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    } catch (_) {
      buffer = await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes());
    }
    if (cacheWidth == null) {
      return decode(buffer);
    }
    return decode(buffer, getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
      // 只缩不放：源图本来就更小的时候保持原样。
      if (intrinsicWidth <= cacheWidth) {
        return ui.TargetImageSize(width: intrinsicWidth, height: intrinsicHeight);
      }
      final double scale = cacheWidth / intrinsicWidth;
      return ui.TargetImageSize(
        width: cacheWidth,
        height: (intrinsicHeight * scale).round().clamp(1, intrinsicHeight),
      );
    });
  }

  @override
  bool operator ==(Object other) =>
      other is CoverImageProvider && other.url == url && other.cacheWidth == cacheWidth;

  @override
  int get hashCode => Object.hash(url, cacheWidth);
}
