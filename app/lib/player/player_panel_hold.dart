// 「先别隐藏面板」的凭证，移植自 Kazumi 的 player_panel_hold.dart（只保留触屏用得到的部分）。
// 菜单打开、弹幕输入框获得焦点时各拿一张 [PlayerPanelHold]，面板就不会在用户正操作时自动收起。

import 'package:flutter/material.dart';

import 'player_menu.dart';

/// 一次性的凭证，release 之后面板恢复「可以自动隐藏」。
class PlayerPanelHold {
  PlayerPanelHold({required this._onRelease});

  VoidCallback? _onRelease;

  bool get isReleased => _onRelease == null;

  void release() {
    final onRelease = _onRelease;
    if (onRelease == null) {
      return;
    }
    _onRelease = null;
    onRelease();
  }

  /// 控件被直接卸载（比如转屏）时用：不再回调，避免触发一次多余的隐藏计时。
  void releaseSilently() {
    _onRelease = null;
  }
}

/// 子树里的输入框获得焦点时持有凭证，失焦或卸载时归还。
class PlayerPanelHoldFocusRegion extends StatefulWidget {
  const PlayerPanelHoldFocusRegion({
    super.key,
    required this.acquirePlayerPanelHold,
    required this.child,
  });

  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final Widget child;

  @override
  State<PlayerPanelHoldFocusRegion> createState() => _PlayerPanelHoldFocusRegionState();
}

class _PlayerPanelHoldFocusRegionState extends State<PlayerPanelHoldFocusRegion> {
  PlayerPanelHold? _hold;

  void _onFocusChange(bool focused) {
    if (focused) {
      _hold ??= widget.acquirePlayerPanelHold();
    } else {
      _hold?.release();
      _hold = null;
    }
  }

  @override
  void dispose() {
    _hold?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: _onFocusChange,
      child: widget.child,
    );
  }
}

/// 菜单打开期间持有凭证的 [PlayerMenuButton]。
class PlayerPanelHoldMenuAnchor extends StatefulWidget {
  const PlayerPanelHoldMenuAnchor({
    super.key,
    required this.acquirePlayerPanelHold,
    required this.onVisibilityChanged,
    required this.builder,
    required this.menuChildren,
  });

  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final ValueChanged<bool> onVisibilityChanged;
  final PlayerMenuBuilder builder;
  final List<Widget> menuChildren;

  @override
  State<PlayerPanelHoldMenuAnchor> createState() => _PlayerPanelHoldMenuAnchorState();
}

class _PlayerPanelHoldMenuAnchorState extends State<PlayerPanelHoldMenuAnchor> {
  PlayerPanelHold? _hold;
  bool _isOpen = false;

  @override
  void dispose() {
    _handleClose();
    super.dispose();
  }

  void _handleOpen() {
    if (_isOpen) {
      return;
    }
    _isOpen = true;
    widget.onVisibilityChanged(true);
    _hold = widget.acquirePlayerPanelHold();
  }

  void _handleClose() {
    if (_isOpen) {
      _isOpen = false;
      widget.onVisibilityChanged(false);
    }
    _hold?.release();
    _hold = null;
  }

  @override
  Widget build(BuildContext context) {
    return PlayerMenuButton(
      onOpen: _handleOpen,
      onClose: _handleClose,
      builder: widget.builder,
      menuChildren: widget.menuChildren,
    );
  }
}
