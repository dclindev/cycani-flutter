// 「视频详情」底部弹层，对应 Kazumi 的 video_details_sheet，精简为站点能用上的几项。

import 'package:flutter/material.dart';

import '../kazumi/format.dart';
import 'playback_engine.dart';
import 'player_controller.dart';
import 'video_page_controller.dart';

Future<void> showVideoDetailsSheet(
  BuildContext context, {
  required PlayerController playerController,
  required VideoPageController pageController,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '视频详情',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            _DetailRow(label: '番剧', value: pageController.detail.base.title),
            _DetailRow(label: '当前集', value: pageController.selectedSection?.title ?? '—'),
            _DetailRow(label: '线路', value: pageController.source?.title ?? '—'),
            _DetailRow(
              label: '集数',
              value: '第 ${pageController.selectedIndex + 1} / ${pageController.sections.length} 集',
            ),
            _DetailRow(label: '弹幕', value: '${playerController.danmaku.count} 条'),
            _DetailRow(label: '分辨率', value: _resolution(playerController)),
            _DetailRow(label: '时长', value: durationToString(playerController.playback.duration)),
            _DetailRow(label: '速度', value: '${playerController.playback.playerSpeed}x'),
          ],
        ),
      ),
    ),
  );
}

String _resolution(PlayerController playerController) {
  final PlaybackEngine engine = playerController.playback.engine;
  if (engine is! MediaKitEngine) {
    return '—';
  }
  final int? width = engine.player.state.width;
  final int? height = engine.player.state.height;
  if (width == null || height == null || width <= 0 || height <= 0) {
    return '—';
  }
  return '$width × $height';
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
