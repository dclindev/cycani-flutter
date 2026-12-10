// 播放器面板用的小部件，移植自 Kazumi 的 kazumi_menu.dart 和 play_pause_icon.dart。

import 'package:flutter/material.dart';

typedef PlayerMenuBuilder = Widget Function(BuildContext context, VoidCallback? toggle);

const ButtonStyle _menuItemStyle = ButtonStyle(
  minimumSize: WidgetStatePropertyAll<Size>(Size(144, 48)),
  padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(EdgeInsets.symmetric(horizontal: 16)),
  alignment: AlignmentDirectional.centerStart,
  visualDensity: VisualDensity.standard,
);

/// 带下拉菜单的按钮。普通菜单项和子菜单项用同一套最小尺寸，左右对齐。
class PlayerMenuButton extends StatelessWidget {
  const PlayerMenuButton({
    super.key,
    required this.builder,
    required this.menuChildren,
    this.onOpen,
    this.onClose,
    this.style,
  });

  final PlayerMenuBuilder builder;
  final List<Widget> menuChildren;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;
  final MenuStyle? style;

  @override
  Widget build(BuildContext context) {
    return MenuButtonTheme(
      data: MenuButtonThemeData(
        style: _menuItemStyle.merge(MenuButtonTheme.of(context).style),
      ),
      child: MenuAnchor(
        consumeOutsideTap: true,
        onOpen: onOpen,
        onClose: onClose,
        style: style,
        menuChildren: menuChildren,
        builder: (context, controller, _) => builder(
          context,
          menuChildren.isNotEmpty
              ? () => controller.isOpen ? controller.close() : controller.open()
              : null,
        ),
      ),
    );
  }
}

class PlayerMenuItem extends StatelessWidget {
  const PlayerMenuItem({
    super.key,
    required this.label,
    required this.onPressed,
    this.leadingIcon,
    this.selected,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? leadingIcon;

  /// null 表示这是一个动作；非 null 表示单选项，true 为当前选中。
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final Color? color = selected == true ? Theme.of(context).colorScheme.primary : null;
    return MenuItemButton(
      onPressed: onPressed,
      leadingIcon: leadingIcon,
      style: color == null
          ? null
          : ButtonStyle(
              foregroundColor: WidgetStatePropertyAll<Color>(color),
              iconColor: WidgetStatePropertyAll<Color>(color),
            ),
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: selected == null ? null : true,
        child: Text(label, textAlign: TextAlign.start),
      ),
    );
  }
}

/// 播放 / 暂停图标，切换时在两个图标之间过渡。
class PlayPauseIcon extends StatefulWidget {
  const PlayPauseIcon({super.key, required this.playing, this.iconSize = 25, this.iconColor});

  final bool playing;
  final double iconSize;
  final Color? iconColor;

  @override
  State<PlayPauseIcon> createState() => _PlayPauseIconState();
}

class _PlayPauseIconState extends State<PlayPauseIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: widget.playing ? 1.0 : 0.0,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PlayPauseIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing == widget.playing) {
      return;
    }
    if (widget.playing) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedIcon(
      color: widget.iconColor,
      size: widget.iconSize,
      icon: AnimatedIcons.play_pause,
      progress: _controller,
    );
  }
}
