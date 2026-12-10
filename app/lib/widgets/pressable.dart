// 统一的可点卡片：Material 打底 → InkWell 画涟漪 → 按压缩放。
// 关键点：不能把 InkWell 放在带背景色的 Container 外面，否则水波纹会被背景盖住，
// 点上去毫无反馈（Kazumi 那种“按压感”就是靠这个）。

import 'package:flutter/material.dart';

class PressableCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;
  final Color? splashColor;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final double pressedScale;

  const PressableCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color,
    this.splashColor,
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
    this.padding = EdgeInsets.zero,
    this.pressedScale = 0.975,
  });

  @override
  State<PressableCard> createState() => _PressableCardState();
}

class _PressableCardState extends State<PressableCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return AnimatedScale(
      scale: _pressed ? widget.pressedScale : 1.0,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOut,
      child: Material(
        color: widget.color ?? Colors.transparent,
        borderRadius: widget.borderRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          splashFactory: InkRipple.splashFactory,
          splashColor: widget.splashColor ?? Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
          highlightColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
          onHighlightChanged: enabled ? (value) => setState(() => _pressed = value) : null,
          child: Padding(padding: widget.padding, child: widget.child),
        ),
      ),
    );
  }
}
