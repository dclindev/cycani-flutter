// 播放器的共享常量与数据类，对应 Kazumi 的 player_models / player_aspect_ratio / constants。

import 'package:flutter/widgets.dart';

/// 视频画面比例（Kazumi 的 PlayerAspectRatio）。
/// 前三种只改 [fit]，画面相对整个舞台缩放，所以裁切和拉伸是真实生效的；
/// 4:3 是把舞台本身固定成 4:3。
enum PlayerAspectRatio {
  automatic(storageValue: 1, label: '自动', fit: BoxFit.contain),
  crop(storageValue: 2, label: '裁切填充', fit: BoxFit.cover),
  stretch(storageValue: 3, label: '拉伸填充', fit: BoxFit.fill),
  ratio4x3(
    storageValue: 4,
    label: '4:3',
    fit: BoxFit.fill,
    frameAspectRatio: 4 / 3,
  );

  const PlayerAspectRatio({
    required this.storageValue,
    required this.label,
    required this.fit,
    this.frameAspectRatio,
  });

  final int storageValue;
  final String label;
  final BoxFit fit;

  /// 非空表示舞台按这个比例排布，目前只有 4:3 模式用。
  final double? frameAspectRatio;

  static PlayerAspectRatio fromStorageValue(int value) => PlayerAspectRatio.values.firstWhere(
        (PlayerAspectRatio mode) => mode.storageValue == value,
        orElse: () => PlayerAspectRatio.automatic,
      );
}

/// 可选倍速（与 Kazumi 的 defaultPlaySpeedList 一致）。
const List<double> kPlaybackSpeeds = <double>[0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0];

/// 打开一个视频需要的全部参数（Kazumi 的 PlaybackInitParams）。
class PlaybackInitParams {
  const PlaybackInitParams({
    required this.url,
    required this.sectionId,
    required this.title,
    required this.episodeTitle,
    this.start = Duration.zero,
    this.httpHeaders = const <String, String>{},
  });

  final String url;

  /// 这一集在站点上的分集 id，进度上报和续播都认它。
  final int sectionId;
  final String title;
  final String episodeTitle;

  /// 续播点，交给 mpv 的 start 选项，比打开之后再 seek 可靠。
  final Duration start;
  final Map<String, String> httpHeaders;

  /// 顶栏显示的「番剧 · 第 N 集」
  String get mediaTitle => episodeTitle.isEmpty ? title : '$title · $episodeTitle';
}
