// 播放器的控制面板（顶栏、底栏、右侧锁定键、三个 HUD），移植自 Kazumi 的 PlayerItemPanel。
// 窄屏（竖屏手机）只留最常用的一层：返回、跳过片头、弹幕、追番、更多；
// 宽屏（横屏）才展开标题、下一集、弹幕输入框和倍速 / 画面比例按钮。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../kazumi/format.dart';
import '../kazumi/player_adjustment_hud.dart';
import '../kazumi/player_progress_bar.dart';
import '../theme.dart';
import '../widgets/loading_indicator.dart';
import 'player_controller.dart';
import 'player_menu.dart';
import 'player_models.dart';
import 'panel_controller.dart';
import 'player_panel_hold.dart';
import 'player_transport_bar.dart';
import 'sleep_timer.dart';
import 'super_resolution_dialog.dart';
import 'video_enhance.dart';
import 'video_page_controller.dart';

/// 面板要用、但不属于播放器和页面控制器的几个动作：导航、全屏和几个弹层。
class PlayerPanelActions {
  const PlayerPanelActions({
    required this.onBackPressed,
    required this.onToggleFullscreen,
    required this.isFullscreen,
    required this.onShowDanmakuSettings,
    required this.onShowDetails,
    required this.onCopyLink,
    required this.sleepTimer,
    this.onSwitchSource,
    this.onShowEpisodes,
  });

  final VoidCallback onBackPressed;
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;
  final VoidCallback onShowDanmakuSettings;
  final VoidCallback onShowDetails;
  final VoidCallback onCopyLink;
  final SleepTimer sleepTimer;

  /// 只有存在多条线路时才有。
  final VoidCallback? onSwitchSource;

  /// 全屏时打开选集面板；为空则不显示按钮。
  final VoidCallback? onShowEpisodes;
}

class PlayerItemPanel extends StatefulWidget {
  const PlayerItemPanel({
    super.key,
    required this.playerController,
    required this.pageController,
    required this.actions,
    required this.acquireHold,
    required this.panelVisibility,
    required this.onProgressBarDragStart,
    required this.onProgressBarDragEnd,
    required this.onToggleDanmaku,
    required this.onNextEpisode,
  });

  final PlayerController playerController;
  final VideoPageController pageController;
  final PlayerPanelActions actions;
  final PlayerPanelHold Function() acquireHold;

  /// 面板整体的显隐动画，顶栏、底栏、遮罩都跟着它滑入滑出。
  final AnimationController panelVisibility;
  final VoidCallback onProgressBarDragStart;
  final void Function(bool cancelled) onProgressBarDragEnd;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onNextEpisode;

  @override
  State<PlayerItemPanel> createState() => _PlayerItemPanelState();
}

class _PlayerItemPanelState extends State<PlayerItemPanel> {
  PlayerController get _player => widget.playerController;
  PlayerPanelController get _panel => _player.panel;
  VideoPageController get _page => widget.pageController;

  late final Animation<Offset> _topOffsetAnimation;
  late final Animation<Offset> _bottomOffsetAnimation;
  late final Animation<Offset> _rightOffsetAnimation;
  final TextEditingController _textController = TextEditingController();
  final FocusNode _textFieldFocus = FocusNode();

  /// 输弹幕时是不是这里按下的暂停。是的话失焦后才恢复播放。
  bool _pausedForDanmakuEdit = false;

  @override
  void initState() {
    super.initState();
    final Animation<double> visibility =
        widget.panelVisibility.drive(CurveTween(curve: Curves.easeInOut));
    _topOffsetAnimation = visibility.drive(Tween<Offset>(
      begin: const Offset(0, -1),
      end: Offset.zero,
    ));
    _bottomOffsetAnimation = visibility.drive(Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ));
    _rightOffsetAnimation = visibility.drive(Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ));
    _textFieldFocus.addListener(_onDanmakuEditFocusChanged);
  }

  @override
  void dispose() {
    _textFieldFocus.removeListener(_onDanmakuEditFocusChanged);
    _textController.dispose();
    _textFieldFocus.dispose();
    super.dispose();
  }

  void _toast(String message) => _page.onToast?.call(message);

  // ------------------------------------------------------------------ 弹幕输入

  void _onDanmakuEditFocusChanged() {
    if (_textFieldFocus.hasFocus) {
      // 输弹幕的时候先暂停，免得一边打字一边错过画面。
      if (_player.playback.playing) {
        _pausedForDanmakuEdit = true;
        unawaited(_player.pause());
      }
    } else if (_pausedForDanmakuEdit) {
      _pausedForDanmakuEdit = false;
      unawaited(_player.play());
    }
  }

  Future<void> _submitDanmaku() async {
    final String message = _textController.text.trim();
    if (message.isEmpty) {
      _toast('弹幕内容为空');
      return;
    }
    if (_page.playingIndex == null) {
      _toast('视频还没准备好，稍后再发');
      return;
    }
    final bool sent = await _page.sendDanmaku(message);
    // 发送期间面板可能已经销毁（换集 / 退出），不能再碰已 dispose 的 TextEditingController。
    if (!mounted) return;
    if (sent) _textController.clear();
  }

  Widget _buildDanmakuTextField() {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return PlayerPanelHoldFocusRegion(
      acquirePlayerPanelHold: widget.acquireHold,
      child: Container(
        constraints: const BoxConstraints(maxHeight: 33),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: TextField(
          focusNode: _textFieldFocus,
          controller: _textController,
          style: const TextStyle(fontSize: 13, color: Colors.white),
          textAlignVertical: TextAlignVertical.center,
          maxLength: kMaxDanmakuLength,
          textInputAction: TextInputAction.send,
          onSubmitted: (String _) => unawaited(_submitDanmaku()),
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: Colors.white38,
            floatingLabelBehavior: FloatingLabelBehavior.never,
            hintText: '发个友善的弹幕见证当下',
            hintStyle: const TextStyle(fontSize: 13, color: Colors.white60),
            alignLabelWithHint: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(20),
            ),
            suffixIconConstraints: const BoxConstraints(minWidth: 0),
            suffixIcon: TextButton(
              onPressed: () => unawaited(_submitDanmaku()),
              style: TextButton.styleFrom(
                foregroundColor: colors.onPrimaryContainer,
                backgroundColor: colors.primaryContainer,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              ),
              child: const Text('发送'),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ 按钮

  Widget _buildDanmakuToggleButton() {
    return ListenableBuilder(
      listenable: _player.danmaku,
      builder: (context, _) {
        final bool loading = _player.danmaku.danmakuLoading;
        final bool on = _player.danmaku.danmakuOn;
        return IconButton(
          color: Colors.white,
          onPressed: loading ? null : widget.onToggleDanmaku,
          tooltip: loading ? '弹幕加载中' : (on ? '关闭弹幕' : '打开弹幕'),
          icon: loading
              ? const LoadingIndicator(size: 22, color: Colors.white)
              : Icon(
                  on ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
                  color: on ? videoOverlayAccent(Theme.of(context).colorScheme) : null,
                ),
        );
      },
    );
  }

  Widget get _danmakuSettingsButton => IconButton(
        color: Colors.white,
        onPressed: widget.actions.onShowDanmakuSettings,
        tooltip: '弹幕设置',
        icon: const Icon(Icons.tune_rounded),
      );

  Widget _buildFavoriteButton() {
    return ListenableBuilder(
      listenable: _page,
      builder: (context, _) {
        final bool favorited = _page.favorited;
        return IconButton(
          color: Colors.white,
          onPressed: () => unawaited(_page.toggleFavorite()),
          tooltip: favorited ? '取消追番' : '追番',
          icon: Icon(
            favorited ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: favorited ? videoOverlayAccent(Theme.of(context).colorScheme) : null,
          ),
        );
      },
    );
  }

  /// 「跳过片头」：点一下快进 N 秒，长按改秒数。
  Widget _buildForwardButton() {
    final int seconds = _player.settings.skipSeconds;
    return Tooltip(
      message: '快进 $seconds 秒，长按修改',
      child: GestureDetector(
        onLongPress: _showSkipSecondsDialog,
        child: IconButton(
          color: Colors.white,
          onPressed: () =>
              unawaited(_player.seekBy(Duration(seconds: seconds))),
          icon: _SkipIcon(seconds: seconds),
        ),
      ),
    );
  }

  void _showSkipSecondsDialog() {
    final TextEditingController input = TextEditingController(
      text: '${_player.settings.skipSeconds}',
    );
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('跳过秒数'),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(hintText: '80'),
          onSubmitted: (String _) => _applySkipSeconds(context, input),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => _applySkipSeconds(context, input),
            child: const Text('确定'),
          ),
        ],
      ),
    ).whenComplete(input.dispose);
  }

  Future<void> _applySkipSeconds(BuildContext context, TextEditingController input) async {
    final int? seconds = int.tryParse(input.text);
    if (seconds == null || seconds <= 0 || seconds > 600) {
      _toast('请输入 1–600 之间的秒数');
      return;
    }
    Navigator.of(context).pop();
    await _player.settings.setSkipSeconds(seconds);
  }

  // ------------------------------------------------------------------ 菜单

  List<Widget> _choiceItems<T>(
    Iterable<T> values, {
    required String Function(T) label,
    required bool Function(T) selected,
    required void Function(T) onSelected,
  }) =>
      <Widget>[
        for (final T value in values)
          PlayerMenuItem(
            label: label(value),
            selected: selected(value),
            onPressed: () => onSelected(value),
          ),
      ];

  List<Widget> get _aspectRatioItems => _choiceItems<PlayerAspectRatio>(
        PlayerAspectRatio.values,
        label: (PlayerAspectRatio mode) => mode.label,
        selected: (PlayerAspectRatio mode) => mode == _panel.aspectRatioMode,
        onSelected: (PlayerAspectRatio mode) => _panel.aspectRatioMode = mode,
      );

  List<Widget> get _speedItems => _choiceItems<double>(
        kPlaybackSpeeds,
        label: (double speed) => '${speed}x',
        selected: (double speed) => speed == _player.playback.playerSpeed,
        onSelected: (double speed) => unawaited(_player.setPlaybackSpeed(speed)),
      );

  Widget _menuButton({required Widget child, required List<Widget> items, String? tooltip}) {
    return PlayerPanelHoldMenuAnchor(
      acquirePlayerPanelHold: widget.acquireHold,
      onVisibilityChanged: (bool _) {},
      builder: (BuildContext context, VoidCallback? toggle) => tooltip == null
          ? TextButton(
              onPressed: toggle,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: child,
            )
          : IconButton(onPressed: toggle, tooltip: tooltip, color: Colors.white, icon: child),
      menuChildren: items,
    );
  }

  Widget _buildSleepTimerMenu() {
    final SleepTimer timer = widget.actions.sleepTimer;
    return SubmenuButton(
      menuChildren: <Widget>[
        PlayerMenuItem(
          label: '不开启',
          selected: !timer.isActive,
          onPressed: timer.cancel,
        ),
        for (final int minutes in const <int>[15, 30, 60])
          PlayerMenuItem(
            label: '$minutes 分钟',
            onPressed: () => timer.start(Duration(minutes: minutes)),
          ),
      ],
      child: ListenableBuilder(
        listenable: timer,
        builder: (BuildContext context, Widget? _) => Text(timer.label),
      ),
    );
  }

  List<Widget> _buildMoreMenu(bool compact) => <Widget>[
        PlayerMenuItem(label: '超分辨率', onPressed: () => unawaited(_openSuperResolutionDialog())),
        if (compact) ...<Widget>[
          SubmenuButton(menuChildren: _aspectRatioItems, child: const Text('视频比例')),
          SubmenuButton(
            menuChildren: _speedItems,
            child: Text(_player.playback.playerSpeed == 1 ? '倍速' : '${_player.playback.playerSpeed}x'),
          ),
        ],
        PlayerMenuItem(label: '弹幕设置', onPressed: widget.actions.onShowDanmakuSettings),
        PlayerMenuItem(label: '视频详情', onPressed: widget.actions.onShowDetails),
        if (widget.actions.onSwitchSource != null)
          PlayerMenuItem(label: '切换线路', onPressed: widget.actions.onSwitchSource),
        PlayerMenuItem(label: '复制网页版链接', onPressed: widget.actions.onCopyLink),
        _buildSleepTimerMenu(),
      ];

  Future<void> _openSuperResolutionDialog() async {
    // mediacodec_embed 直接贴 Surface，用不了超分，先弹兼容性提示（与 Kazumi 一致）。
    if (_player.settings.videoRenderer == 'mediacodec_embed') {
      await showMediacodecUnsupportedDialog(context);
      return;
    }
    final (SuperResolutionMode, SuperResolutionShader)? result = await showSuperResolutionDialog(
      context,
      mode: _player.settings.superResolution,
      shader: _player.settings.superResolutionShader,
    );
    if (result == null) {
      return;
    }
    await _player.setSuperResolutionSelection(result.$1, result.$2);
  }

  // ------------------------------------------------------------------ 整体排布

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => _buildPanel(
          constraints.maxWidth < MediaQuery.textScalerOf(context).scale(600),
        ),
      );

  Widget _buildPanel(bool compact) {
    return Stack(
      alignment: Alignment.center,
      children: <Widget>[
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _buildScrim(
            height: 50,
            colors: const <Color>[Colors.black45, Colors.transparent],
            offset: _topOffsetAnimation,
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: _buildScrim(
            height: 100,
            colors: const <Color>[Colors.transparent, Colors.black45],
            offset: _bottomOffsetAnimation,
          ),
        ),
        // 三个 HUD 叠在同一个位置（顶部居中），同一时间只会出现一个。
        Positioned(top: 25, left: 0, right: 0, child: _buildHuds()),
        // 锁定键只在横屏出现；但一旦处于锁定状态，竖屏也必须留着一个解锁的入口。
        ListenableBuilder(
          listenable: _panel,
          builder: (context, _) {
            final bool show = (!compact && widget.actions.isFullscreen) || _panel.lockPanel;
            if (!show) {
              return const SizedBox.shrink();
            }
            return Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: SlideTransition(
                position: _rightOffsetAnimation,
                child: _buildRightControls(),
              ),
            );
          },
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SlideTransition(
            position: _topOffsetAnimation,
            child: _buildTopControls(compact),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: SlideTransition(
            position: _bottomOffsetAnimation,
            child: _buildBottomControls(compact),
          ),
        ),
      ],
    );
  }

  /// 上下两条渐变遮罩。只是背景，点击要穿过去交给画面。
  Widget _buildScrim({
    required double height,
    required List<Color> colors,
    required Animation<Offset> offset,
  }) {
    return ListenableBuilder(
      listenable: _panel,
      builder: (context, _) {
        if (_panel.lockPanel) {
          return const SizedBox.shrink();
        }
        return SlideTransition(
          position: offset,
          child: IgnorePointer(
            child: Container(
              height: height,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: colors,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHuds() {
    return ListenableBuilder(
      listenable: _panel,
      builder: (context, _) {
        final bool showSeek = _panel.showSeekTime;
        final bool showVolume = _panel.showVolume;
        final bool showBrightness = _panel.showBrightness;
        // 三个 HUD 始终是同一批组件，只切换 visible，淡出动画才留得住；
        // 隐藏期间不订阅播放状态，不跟着每秒的进度刷新重建。
        return Stack(
          alignment: Alignment.topCenter,
          children: <Widget>[
            _WhenActiveBuilder(
              listenable: _player.playback.position,
              active: showSeek,
              builder: (BuildContext context) => PlayerSeekHud(
                visible: showSeek,
                currentPosition: showSeek ? _player.playback.currentPosition : Duration.zero,
                playerPosition: showSeek ? _player.playback.playerPosition : Duration.zero,
                duration: showSeek ? _player.playback.duration : Duration.zero,
                direction: _panel.seekDirection,
                cancelPending: _panel.seekCancelPending,
              ),
            ),
            _WhenActiveBuilder(
              listenable: _player.playback,
              active: showVolume || showBrightness,
              builder: (BuildContext context) => PlayerAdjustmentHud(
                visible: showVolume || showBrightness,
                type: showVolume
                    ? PlayerAdjustmentHudType.volume
                    : PlayerAdjustmentHudType.brightness,
                value: showVolume ? _player.playback.volume : _panel.brightness,
              ),
            ),
            PlayerSpeedHud(visible: _panel.showPlaySpeed, speed: _player.playback.playerSpeed),
          ],
        );
      },
    );
  }

  /// 锁定键。锁定之后顶栏底栏都收起，只剩它，点一下解锁。
  Widget _buildRightControls() {
    return SafeArea(
      top: false,
      bottom: false,
      left: widget.actions.isFullscreen,
      right: widget.actions.isFullscreen,
      child: ListenableBuilder(
        listenable: _panel,
        builder: (context, _) => Column(
          children: <Widget>[
            const Spacer(),
            IconButton(
              color: Colors.white,
              tooltip: _panel.lockPanel ? '解锁面板' : '锁定面板',
              onPressed: () => _panel.lockPanel = !_panel.lockPanel,
              icon: Icon(
                _panel.lockPanel ? Icons.lock_outline_rounded : Icons.lock_open_rounded,
              ),
            ),
            const Spacer(),
          ],
        ),
      ),
    );
  }

  Widget _buildTopControls(bool compact) {
    return SafeArea(
      top: false,
      bottom: false,
      left: !compact,
      right: !compact,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[_panel, _player.playback, _page]),
        builder: (context, _) {
          if (_panel.lockPanel) {
            return const SizedBox.shrink();
          }
          return Row(
            children: <Widget>[
              IconButton(
                color: Colors.white,
                tooltip: '返回',
                onPressed: widget.actions.onBackPressed,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(
                // 窄屏不显示标题（下面的选集面板里就有），只占位。
                child: compact
                    ? const SizedBox(height: 40)
                    : Text(
                        ' ${_player.mediaTitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: Theme.of(context).textTheme.titleMedium?.fontSize,
                        ),
                      ),
              ),
              _buildForwardButton(),
              if (compact) _buildDanmakuToggleButton(),
              _buildFavoriteButton(),
              PlayerPanelHoldMenuAnchor(
                acquirePlayerPanelHold: widget.acquireHold,
                onVisibilityChanged: (bool _) {},
                builder: (BuildContext context, VoidCallback? toggle) => IconButton(
                  onPressed: toggle,
                  tooltip: '更多选项',
                  color: Colors.white,
                  icon: const Icon(Icons.more_vert),
                ),
                menuChildren: _buildMoreMenu(compact),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFullscreenButton() {
    final bool fullscreen = widget.actions.isFullscreen;
    return IconButton(
      color: Colors.white,
      tooltip: fullscreen ? '退出全屏' : '全屏',
      onPressed: widget.actions.onToggleFullscreen,
      icon: Icon(fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
    );
  }

  /// 播放状态每次变化才重建，进度每秒的刷新不走这里。
  Widget _buildPlayPauseButton() {
    return ListenableBuilder(
      listenable: _player.playback,
      builder: (context, _) {
        final bool playing = _player.playback.playing;
        return IconButton(
          tooltip: playing ? '暂停' : '播放',
          onPressed: () => unawaited(_player.playOrPause()),
          icon: PlayPauseIcon(iconColor: Colors.white, playing: playing),
        );
      },
    );
  }

  Widget _buildProgressBar({required bool sideLabels}) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[_player.playback.position, _player.playback]),
      builder: (context, _) => PlayerProgressBar(
        sideLabels: sideLabels,
        progress: _player.playback.currentPosition,
        buffered: _player.playback.buffer,
        total: _player.playback.duration,
        onDragStart: widget.onProgressBarDragStart,
        onDragUpdate: (Duration position) =>
            _player.seeking.updateInteractiveSeek(position),
        onDragEnd: widget.onProgressBarDragEnd,
        onSeek: (Duration position) => unawaited(_player.seek(position)),
      ),
    );
  }

  Widget _buildTimeLabel(bool compact) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[_player.playback.position, _player.playback]),
      builder: (context, _) => Text(
        '${compact ? '    ' : ''}'
        '${durationToString(_player.playback.currentPosition)} / '
        '${durationToString(_player.playback.duration)}',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  /// 宽屏才显示的一排：弹幕开关、弹幕设置、弹幕输入框、倍速、画面比例。
  Widget _buildWideControls() {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[_player.danmaku, _player.playback, _panel]),
      builder: (context, _) => Row(
        children: <Widget>[
          _buildDanmakuToggleButton(),
          if (_player.danmaku.danmakuOn) ...<Widget>[
            _danmakuSettingsButton,
            Expanded(child: _buildDanmakuTextField()),
          ] else
            const Spacer(),
          TextButton(
            onPressed: () => unawaited(_openSuperResolutionDialog()),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: const Text('超分'),
          ),
          _menuButton(
            child: Text(
              _player.playback.playerSpeed == 1 ? '倍速' : '${_player.playback.playerSpeed}x',
            ),
            items: _speedItems,
          ),
          _menuButton(
            child: const Icon(Icons.aspect_ratio_rounded),
            tooltip: '视频比例',
            items: _aspectRatioItems,
          ),
          if (widget.actions.onShowEpisodes != null)
            IconButton(
              color: Colors.white,
              tooltip: '选集',
              onPressed: widget.actions.onShowEpisodes,
              icon: const Icon(Icons.menu_open_rounded),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomControls(bool compact) {
    return ListenableBuilder(
      listenable: _panel,
      builder: (BuildContext context, Widget? _) {
        // 锁定时上下两条栏都不画，屏幕上只剩右侧的解锁键。
        if (_panel.lockPanel) {
          return const SizedBox.shrink();
        }
        return SafeArea(
          top: false,
          bottom: !compact,
          left: !compact,
          right: !compact,
          child: PlayerTransportBar(
            compact: compact,
            timePlacement: PlayerTimeLabelPlacement.forViewport(
              MediaQuery.sizeOf(context),
              desktop: false,
            ),
            playPause: _buildPlayPauseButton(),
            nextEpisode: IconButton(
              color: Colors.white,
              tooltip: '下一集',
              onPressed: widget.onNextEpisode,
              icon: const Icon(Icons.skip_next_rounded),
            ),
            progressBuilder: ({required bool sideLabels}) =>
                _buildProgressBar(sideLabels: sideLabels),
            timeLabel: _buildTimeLabel(compact),
            controls: compact ? const SizedBox.shrink() : _buildWideControls(),
            fullscreen: _buildFullscreenButton(),
          ),
        );
      },
    );
  }
}

/// 只在 [active] 为 true 时才订阅 [listenable]。
/// 给 HUD 用：隐藏期间不受播放状态变化影响，显示期间照常刷新。
class _WhenActiveBuilder extends StatefulWidget {
  const _WhenActiveBuilder({
    required this.listenable,
    required this.active,
    required this.builder,
  });

  final Listenable listenable;
  final bool active;
  final Widget Function(BuildContext context) builder;

  @override
  State<_WhenActiveBuilder> createState() => _WhenActiveBuilderState();
}

class _WhenActiveBuilderState extends State<_WhenActiveBuilder> {
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _WhenActiveBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _sync();
    }
  }

  void _sync() {
    widget.listenable.removeListener(_onChanged);
    if (widget.active) {
      widget.listenable.addListener(_onChanged);
    }
  }

  void _onChanged() {
    setState(() {});
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// 「快进 N 秒」图标：带箭头的圆环，里面写秒数（对应 Kazumi 的 forward_80.png）。
class _SkipIcon extends StatelessWidget {
  const _SkipIcon({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 24,
      child: CustomPaint(
        painter: _SkipIconPainter(
          label: '$seconds',
          color: IconTheme.of(context).color ?? Colors.white,
        ),
      ),
    );
  }
}

class _SkipIconPainter extends CustomPainter {
  const _SkipIconPainter({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    const double radius = 10.5;

    // 圆环在正上方留一个口子放箭头。
    const double gap = 0.5;
    const double start = -math.pi / 2 + gap;
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      math.pi * 2 - gap * 2,
      false,
      stroke,
    );

    // 箭头在口子的右端，指向顺时针方向。
    final Offset ringPoint = center + Offset(math.cos(start), math.sin(start)) * radius;
    final Offset tangent = Offset(-math.sin(start), math.cos(start));
    final Offset normal = Offset(math.cos(start), math.sin(start));
    final Offset tip = ringPoint + tangent * 3.8;
    final Offset baseA = ringPoint - normal * 3.2;
    final Offset baseB = ringPoint + normal * 3.2;
    canvas.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(baseA.dx, baseA.dy)
        ..lineTo(baseB.dx, baseB.dy)
        ..close(),
      Paint()..color = color,
    );

    final TextPainter text = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          height: 1,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset(center.dx - text.width / 2, center.dy - text.height / 2 + 2));
    text.dispose();
  }

  @override
  bool shouldRepaint(_SkipIconPainter oldDelegate) =>
      oldDelegate.label != label || oldDelegate.color != color;
}
