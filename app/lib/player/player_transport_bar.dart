// 底部传输条的排布，移植自 Kazumi 的 PlayerTransportBar。
// 窄屏（竖屏手机）是一行：播放、进度条、时间、全屏；
// 宽屏（横屏）是三行：时间在上、进度条居中、按钮在下。

import 'package:flutter/material.dart';

enum PlayerTimeLabelPlacement {
  aboveProgress,
  besideProgress,
  afterPlaybackButtons;

  /// 手机横屏 / 平板把时间放在进度条两侧，竖屏手机放在进度条上方（走 compact 分支）。
  static PlayerTimeLabelPlacement forViewport(Size viewport, {required bool desktop}) {
    if (desktop) return afterPlaybackButtons;
    final hasRoomForSideLabels =
        viewport.shortestSide >= 600 && viewport.shortestSide / viewport.longestSide >= 9 / 16;
    return hasRoomForSideLabels ? besideProgress : aboveProgress;
  }
}

class PlayerTransportBar extends StatelessWidget {
  const PlayerTransportBar({
    super.key,
    required this.compact,
    required this.playPause,
    required this.nextEpisode,
    required this.progressBuilder,
    required this.timeLabel,
    required this.timePlacement,
    required this.controls,
    required this.fullscreen,
  });

  final bool compact;
  final Widget playPause;
  final Widget nextEpisode;
  final Widget Function({required bool sideLabels}) progressBuilder;
  final Widget timeLabel;
  final PlayerTimeLabelPlacement timePlacement;
  final Widget controls;
  final Widget fullscreen;

  @override
  Widget build(BuildContext context) => compact
      ? Row(children: [
          playPause,
          Expanded(child: progressBuilder(sideLabels: false)),
          timeLabel,
          fullscreen,
        ])
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (timePlacement == PlayerTimeLabelPlacement.aboveProgress)
              Padding(
                padding: const EdgeInsets.only(left: 10, bottom: 10),
                child: timeLabel,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: progressBuilder(
                sideLabels: timePlacement == PlayerTimeLabelPlacement.besideProgress,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(children: [
                playPause,
                nextEpisode,
                if (timePlacement == PlayerTimeLabelPlacement.afterPlaybackButtons)
                  Padding(padding: const EdgeInsets.only(left: 10), child: timeLabel),
                Expanded(child: controls),
                fullscreen,
              ]),
            ),
            if (timePlacement != PlayerTimeLabelPlacement.aboveProgress)
              const SizedBox(height: 6),
          ],
        );
}
