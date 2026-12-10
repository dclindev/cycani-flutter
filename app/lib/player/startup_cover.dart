// 出画面之前垫在视频区的东西。取播放地址、内核找分片解码的这几秒里，
// 视频区本来是黑的；垫上封面，等待就没那么像卡死。

import 'dart:ui';

import 'package:flutter/material.dart';

/// 「正在载入」的封面垫层：模糊放大的封面当背景，正中放清楚的封面，再整体压暗一点。
///
/// 竖屏时视频区是 16:9，横屏是整个屏幕，比例差很多。所以正中的封面用 [BoxFit.contain]
/// 保证始终完整，背景那层用 [BoxFit.cover] 铺满，换什么比例都不会出现没盖住的黑角。
///
/// 传进来的 [cover] 由调用方按屏宽设置好解码尺寸（见 coverDecodeWidth）。
class StartupCover extends StatelessWidget {
  const StartupCover({super.key, required this.cover});

  final ImageProvider cover;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // 背景铺满并模糊；封面还没解码出来或者加载失败时就是纯黑，不影响使用。
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Image(
              image: cover,
              fit: BoxFit.cover,
              errorBuilder: (BuildContext _, Object __, StackTrace? ___) => const SizedBox.shrink(),
            ),
          ),
          const ColoredBox(color: Color(0x59000000)),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image(
                  image: cover,
                  fit: BoxFit.contain,
                  errorBuilder: (BuildContext _, Object __, StackTrace? ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
