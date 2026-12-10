// 视频画面，对应 Kazumi 的 PlayerItemSurface。

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_engine.dart';
import 'player_controller.dart';
import 'player_models.dart';

class PlayerItemSurface extends StatelessWidget {
  const PlayerItemSurface({
    super.key,
    required this.playerController,
    this.debugFrame,
  });

  final PlayerController playerController;

  /// 只用于预览和组件测试：内核不是 media_kit 时用它代替视频画面。
  final Widget? debugFrame;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: playerController.panel,
      builder: (context, _) {
        final PlayerAspectRatio mode = playerController.panel.aspectRatioMode;
        final engine = playerController.playback.engine;
        final Widget video = engine is MediaKitEngine
            ? Video(
                controller: engine.videoController,
                controls: NoVideoControls,
                // 退到后台是否暂停由 PlayerItem 统一决定，这里不重复处理。
                pauseUponEnteringBackgroundMode: false,
                fit: mode.fit,
              )
            : debugFrame ?? const SizedBox.expand();

        // 前三种比例只改 fit，画面相对舞台缩放；4:3 是把舞台本身固定成 4:3。
        final double? frameAspectRatio = mode.frameAspectRatio;
        if (frameAspectRatio == null) {
          return video;
        }
        return AspectRatio(aspectRatio: frameAspectRatio, child: video);
      },
    );
  }
}
