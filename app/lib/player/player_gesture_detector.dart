// 播放器手势层：横向拖动快进快退、纵向拖动调亮度 / 音量。
// 移植自 Kazumi 的 PlayerGestureDetector，另外在拖动开始时锁定左右半屏
//（Kazumi 是每次移动重新判断，手指划过中线会从调亮度变成调音量）。

import 'package:flutter/widgets.dart';

/// 屏幕左右边缘这么宽的范围内起手，视为系统返回手势的区域。
const double _kHorizontalEdgeSlop = 20;

class PlayerGestureDetector extends StatefulWidget {
  const PlayerGestureDetector({
    super.key,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
  });

  final VoidCallback onSeekStart;

  /// [delta] 是这一帧横向移动的像素数；
  /// [cancelPending] 为 true 表示手指正贴着屏幕边缘，松手会取消这次快进。
  final void Function(double delta, bool cancelPending) onSeekUpdate;
  final void Function(bool cancelled) onSeekEnd;

  /// [isLeft] 在拖动开始时就定好了：左半屏调亮度，右半屏调音量。
  final void Function(DragUpdateDetails details, {required bool isLeft})? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final GestureDragCancelCallback? onVerticalDragCancel;

  @override
  State<PlayerGestureDetector> createState() => _PlayerGestureDetectorState();
}

class _PlayerGestureDetectorState extends State<PlayerGestureDetector> {
  bool? _cancelPending;
  bool _verticalIsLeft = false;

  void _endSeek({bool cancelled = false}) {
    final cancelPending = _cancelPending;
    if (cancelPending == null) return;
    _cancelPending = null;
    widget.onSeekEnd(cancelled || cancelPending);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        bool isAtEdge(Offset position) =>
            position.dx <= _kHorizontalEdgeSlop ||
            position.dx >= constraints.maxWidth - _kHorizontalEdgeSlop;

        return Listener(
          behavior: HitTestBehavior.translucent,
          // 被系统手势抢走指针时 GestureDetector 不一定回调，靠这里收尾。
          onPointerCancel: (_) => _endSeek(cancelled: true),
          child: GestureDetector(
            onHorizontalDragStart: (DragStartDetails details) {
              final bool cancelPending = isAtEdge(details.localPosition);
              _cancelPending = cancelPending;
              widget.onSeekStart();
              // 拖动被识别的那一刻 Flutter 只回调 start 不回调 update，
              // 这里补一个零位移的，快进 HUD 不用等手指再动一下才出现。
              widget.onSeekUpdate(0, cancelPending);
            },
            onHorizontalDragUpdate: (DragUpdateDetails details) {
              final wasCancelPending = _cancelPending;
              if (wasCancelPending == null) return;
              final cancelPending = isAtEdge(details.localPosition);
              // 贴边期间不累计位移，免得松手时一下跳很远。
              final delta =
                  cancelPending || wasCancelPending ? 0.0 : details.delta.dx;
              _cancelPending = cancelPending;
              widget.onSeekUpdate(delta, cancelPending);
            },
            onHorizontalDragEnd: (DragEndDetails _) => _endSeek(),
            onHorizontalDragCancel: () => _endSeek(cancelled: true),
            onVerticalDragStart: (DragStartDetails details) {
              _verticalIsLeft = details.localPosition.dx < constraints.maxWidth / 2;
            },
            onVerticalDragUpdate: (DragUpdateDetails details) =>
                widget.onVerticalDragUpdate?.call(details, isLeft: _verticalIsLeft),
            onVerticalDragEnd: widget.onVerticalDragEnd,
            onVerticalDragCancel: widget.onVerticalDragCancel,
          ),
        );
      },
    );
  }
}
