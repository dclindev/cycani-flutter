// 播放器舞台：视频画面、弹幕、点击层、控制面板、手势层叠在一起，移植自 Kazumi 的 PlayerItem。
// 这一层管「交互」：单击 / 双击 / 长按、横滑快进、纵滑调亮度和音量、面板自动隐藏。

import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';

import 'player_controller.dart';
import 'player_gesture_detector.dart';
import 'player_item_panel.dart';
import 'player_item_surface.dart';
import 'panel_controller.dart';
import 'player_panel_hold.dart';
import 'playback_controller.dart';
import 'video_page_controller.dart';
import '../widgets/loading_indicator.dart';
import '../theme.dart';

/// 面板弹出后这么久没有任何操作就自动收起（Kazumi 默认值）。
const Duration _kPanelHideDelay = Duration(milliseconds: 4000);

/// 手势结束后，亮度 / 音量 HUD 再停留一会儿才淡出。
const Duration _kAdjustmentHudLinger = Duration(milliseconds: 650);

/// 横滑快进：整屏宽度对应三分钟。
const double _kSeekMsPerScreen = 180000;

class PlayerItem extends StatefulWidget {
  const PlayerItem({
    super.key,
    required this.playerController,
    required this.pageController,
    required this.actions,
    required this.fillsWindow,
    this.placeholder,
    this.debugFrame,
  });

  final PlayerController playerController;
  final VideoPageController pageController;

  /// 返回、全屏和几个弹层，由页面提供。
  final PlayerPanelActions actions;

  /// 视频是否占满整个窗口（全屏或横屏）。占满时才显示标题、下一集、弹幕输入框和锁定键。
  final bool fillsWindow;

  /// 画面出来之前垫在视频区的东西（见 [StartupCover]）。不传就只有黑底。
  final Widget? placeholder;

  /// 只用于预览和组件测试，见 [PlayerItemSurface.debugFrame]。
  final Widget? debugFrame;

  @override
  State<PlayerItem> createState() => _PlayerItemState();
}

class _PlayerItemState extends State<PlayerItem> with WidgetsBindingObserver, TickerProviderStateMixin {
  PlayerController get _player => widget.playerController;
  PlayerPanelController get _panel => _player.panel;

  late final AnimationController _panelVisibilityController;
  Timer? _hideTimer;

  /// 已经处理过的「隐藏控件」请求序号。
  int _lastHideControlsRequest = 0;
  Timer? _adjustmentHudHideTimer;

  /// 正在使用面板的凭证：菜单开着、输入框有焦点、进度条被拖着……有凭证时不自动隐藏。
  final Set<PlayerPanelHold> _holds = <PlayerPanelHold>{};
  PlayerPanelHold? _progressBarDragHold;

  /// 长按前的倍速，松手后还原。
  double _speedBeforeLongPress = 1.0;

  /// 上一次收到内核通知时是否在播，用来认出「暂停 → 播放」这一下。
  bool _wasPlaying = false;

  /// 上一次面板是不是锁着的，用来认出「锁定 / 解锁」这两下。
  bool _wasLocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasPlaying = _player.playback.playing;
    _wasLocked = _panel.lockPanel;
    _player.playback.addListener(_onPlaybackChanged);
    _panel.addListener(_onPanelChanged);
    _panelVisibilityController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    showVideoController(restartHideTimer: false);
    // 舞台建出来时视频可能已经在播（没经历「开始播放」那一下），自动收起的计时也得走起来。
    if (_player.playback.playing) {
      _startHideTimer();
    }
    unawaited(_player.syncBrightness());
  }

  @override
  void didUpdateWidget(covariant PlayerItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fillsWindow == widget.fillsWindow) {
      return;
    }
    // 画面尺寸变了，屏幕上残留的弹幕位置已经不对；转屏也可能直接卸载了持凭证的控件。
    _releaseHolds();
    _player.danmaku.clear();
    _startHideTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player.playback.removeListener(_onPlaybackChanged);
    // 先摘掉再 reset，不然 reset 的通知会让下面的 showVideoController 去动已经要销毁的动画。
    _panel.removeListener(_onPanelChanged);
    _hideTimer?.cancel();
    _adjustmentHudHideTimer?.cancel();
    _player.seeking.invalidateInteractiveSeek();
    _panelVisibilityController.dispose();
    _panel.reset();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.paused && state != AppLifecycleState.detached) {
      return;
    }
    if (_player.playback.playing) {
      unawaited(_player.pauseInBackground());
    }
  }

  void _onPlaybackChanged() {
    // 从暂停恢复播放时，重新开始「自动收起」的计时。
    // 只认「暂停 → 播放」这一下：内核播放中会不停报缓冲进度，
    // 每次通知都重置计时的话，面板永远收不起来（拖过进度之后尤其明显）。
    final bool playing = _player.playback.playing;
    final bool resumed = playing && !_wasPlaying;
    _wasPlaying = playing;
    if (resumed && _panel.showVideoController && _canHidePanel) {
      _startHideTimer();
    }
  }

  void _onPanelChanged() {
    if (_panel.hideControlsRequest != _lastHideControlsRequest) {
      _lastHideControlsRequest = _panel.hideControlsRequest;
      _hideAfter(const Duration(seconds: 3));
    }
    final bool locked = _panel.lockPanel;
    if (locked == _wasLocked) {
      return;
    }
    _wasLocked = locked;
    if (locked) {
      // 锁定后重新计时：解锁键跟着面板一起停留一会儿再淡出，点一下屏幕又会出来。
      _startHideTimer();
    } else {
      // 解锁后把面板叫出来，不然解了锁屏幕上还是什么都没有。
      showVideoController();
    }
  }

  // ------------------------------------------------------------------ 面板显隐

  bool get _canHidePanel => _panel.canHidePlayerPanel && _holds.isEmpty;

  void showVideoController({bool restartHideTimer = true}) {
    // 已经在显示就不重复 forward，那会让动画重跑、掉一帧。
    if (!_panelVisibilityController.isForwardOrCompleted) {
      _panelVisibilityController.forward();
    }
    _panel.showVideoController = true;
    if (restartHideTimer && _canHidePanel) {
      _startHideTimer();
    }
  }

  void hideVideoController() {
    if (!_canHidePanel) {
      return;
    }
    _panelVisibilityController.reverse();
    _cancelHideTimer();
    _panel.showVideoController = false;
  }

  void _toggleVideoController() {
    if (_panel.showVideoController) {
      hideVideoController();
    } else {
      showVideoController();
    }
  }

  void _startHideTimer() {
    _cancelHideTimer();
    if (!_canHidePanel) {
      return;
    }
    _hideTimer = Timer(_kPanelHideDelay, () {
      _hideTimer = null;
      // 暂停的时候控件留在屏幕上，方便接着按播放。
      if (mounted && _player.playback.playing) {
        hideVideoController();
      }
    });
  }

  /// 面板弹出后过一会儿把控件收掉，视频区保持干净。
  void _hideAfter(Duration delay) {
    _cancelHideTimer();
    _hideTimer = Timer(delay, () {
      _hideTimer = null;
      if (mounted) hideVideoController();
    });
  }

  void _cancelHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  /// 拿一张「先别隐藏」的凭证。用完必须 release，否则面板再也不收起。
  PlayerPanelHold acquireHold() {
    late final PlayerPanelHold hold;
    hold = PlayerPanelHold(
      onRelease: () {
        if (!mounted) {
          return;
        }
        _holds.remove(hold);
        if (_holds.isNotEmpty) {
          return;
        }
        _panel.canHidePlayerPanel = true;
        _startHideTimer();
      },
    );
    _holds.add(hold);
    _panel.canHidePlayerPanel = false;
    _cancelHideTimer();
    showVideoController(restartHideTimer: false);
    return hold;
  }

  /// 转屏这类情况会直接卸载持凭证的控件，这里统一作废。
  void _releaseHolds() {
    for (final PlayerPanelHold hold in _holds.toList()) {
      hold.releaseSilently();
    }
    _holds.clear();
    _progressBarDragHold = null;
    _panel.canHidePlayerPanel = true;
    _startHideTimer();
  }

  // ------------------------------------------------------------------ 点击 / 长按

  void _onLongPressStart(LongPressStartDetails _) {
    _speedBeforeLongPress = _player.playback.playerSpeed;
    _panel.showPlaySpeed = true;
    unawaited(_player.setPlaybackSpeed(_player.settings.longPressSpeed));
  }

  void _onLongPressEnd(LongPressEndDetails _) {
    _panel.showPlaySpeed = false;
    unawaited(_player.setPlaybackSpeed(_speedBeforeLongPress));
  }

  Future<void> _goNextEpisode() async {
    final VideoPageController page = widget.pageController;
    if (!page.hasNextEpisode) {
      page.onToast?.call('已经是最新一集');
      return;
    }
    await page.changeEpisode(page.selectedIndex + 1);
  }

  void _handleDanmaku() {
    final bool wasOn = _player.danmaku.danmakuOn;
    final bool nowOn = _player.handleDanmaku();
    if (!wasOn && !nowOn) {
      widget.pageController.onToast?.call('当前剧集没有弹幕');
    }
  }

  // ------------------------------------------------------------------ 交互式 seek

  void _beginInteractiveSeek() {
    _progressBarDragHold?.release();
    _progressBarDragHold = null;
    _cancelHideTimer();
    _player.seeking.beginInteractiveSeek();
  }

  /// 返回这次收尾是否真正完成；被更新的拖动取代时返回 false，由那一次负责收尾。
  Future<bool> _finishInteractiveSeek({bool cancelled = false}) async {
    var completed = false;
    try {
      completed = await _player.seeking.finishInteractiveSeek(cancelled: cancelled);
    } catch (_) {}
    if (!mounted) {
      return false;
    }
    if (!completed && _player.seeking.hasActiveInteractiveSeek) {
      return false;
    }
    _progressBarDragHold?.release();
    _progressBarDragHold = null;
    _startHideTimer();
    return completed;
  }

  void handleProgressBarDragStart() {
    _beginInteractiveSeek();
    _progressBarDragHold = acquireHold();
  }

  Future<void> handleProgressBarDragEnd(bool cancelled) async {
    await _finishInteractiveSeek(cancelled: cancelled);
  }

  // ------------------------------------------------------------------ 亮度 / 音量手势

  void _cancelAdjustmentHudHideTimer() {
    _adjustmentHudHideTimer?.cancel();
    _adjustmentHudHideTimer = null;
  }

  void _showVolumeAdjustmentHud() {
    _cancelAdjustmentHudHideTimer();
    _panel.showBrightness = false;
    _panel.showVolume = true;
  }

  void _showBrightnessAdjustmentHud() {
    _cancelAdjustmentHudHideTimer();
    _panel.showVolume = false;
    _panel.showBrightness = true;
  }

  void _scheduleAdjustmentHudHide() {
    _cancelAdjustmentHudHideTimer();
    _adjustmentHudHideTimer = Timer(_kAdjustmentHudLinger, () {
      _adjustmentHudHideTimer = null;
      if (mounted) {
        _panel.showVolume = false;
        _panel.showBrightness = false;
      }
    });
  }

  void _finishAdjustmentGesture() {
    if (_panel.volumeSeeking) {
      _panel.volumeSeeking = false;
      unawaited(_player.finishVolumeGesture());
    }
    if (_panel.brightnessSeeking) {
      _panel.brightnessSeeking = false;
      unawaited(_player.syncBrightness());
    }
    _scheduleAdjustmentHudHide();
  }

  void _onVerticalDrag(DragUpdateDetails details, {required bool isLeft}) {
    final double totalHeight = MediaQuery.sizeOf(context).height;
    if (isLeft) {
      // 整屏高度滑两遍，走完 0–100%。
      _panel.brightnessSeeking = true;
      _showBrightnessAdjustmentHud();
      final double next =
          (_panel.brightness - details.delta.dy / (totalHeight * 2)).clamp(0.0, 1.0);
      unawaited(_player.setBrightness(next));
    } else {
      // 整屏高度滑一遍，音量变化约 33%。
      _showVolumeAdjustmentHud();
      if (!_panel.volumeSeeking) {
        _panel.volumeSeeking = true;
        _player.playback.invalidatePreciseVolume();
      }
      final PlayerPlaybackController playback = _player.playback;
      final double baseVolume = playback.preciseVolume >= 0 ? playback.preciseVolume : playback.volume;
      if (baseVolume < 0) {
        // 还没读到系统音量，不做猜测。
        return;
      }
      _player.setVolumeDuringGesture(baseVolume - details.delta.dy / (totalHeight * 0.03));
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Positioned.fill(
              child: PlayerItemSurface(playerController: _player, debugFrame: widget.debugFrame),
            ),
            Positioned.fill(
              child: _OutputGate(playback: _player.playback, placeholder: widget.placeholder),
            ),
            Positioned.fill(child: _BufferingIndicator(playback: _player.playback)),
            // 点击层在弹幕和控制面板下面：点到按钮归按钮，点到空白处才归这里。
            Positioned.fill(
              child: ListenableBuilder(
                listenable: _panel,
                builder: (context, _) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleVideoController,
                  onDoubleTap: _panel.lockPanel ? null : () => unawaited(_player.playOrPause()),
                  onLongPressStart: _panel.lockPanel ? null : _onLongPressStart,
                  onLongPressEnd: _panel.lockPanel ? null : _onLongPressEnd,
                ),
              ),
            ),
            // 画面还没出来时（垫着封面）不画弹幕：上一集剩下的、提前取到的弹幕
            // 出现在封面上很奇怪。画布一直挂着不销毁，只是透明，出来画面就照常显示。
            Positioned.fill(
              child: ListenableBuilder(
                listenable: _player.playback,
                builder: (context, _) => Opacity(
                  opacity: _player.playback.hasOutput ? 1 : 0,
                  child: DanmakuScreen<String>(
                    createdController: _player.danmaku.attachCanvas,
                    option: _player.danmaku.option,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: PlayerItemPanel(
                playerController: _player,
                pageController: widget.pageController,
                actions: widget.actions,
                acquireHold: acquireHold,
                panelVisibility: _panelVisibilityController,
                onProgressBarDragStart: handleProgressBarDragStart,
                onProgressBarDragEnd: handleProgressBarDragEnd,
                onToggleDanmaku: _handleDanmaku,
                onNextEpisode: () => unawaited(_goNextEpisode()),
              ),
            ),
            // 手势层在最上面，留出边缘给系统手势。
            Positioned.fill(
              left: 16,
              top: 25,
              right: 15,
              bottom: 15,
              child: ListenableBuilder(
                listenable: _panel,
                builder: (context, _) => _panel.lockPanel
                    ? const SizedBox.shrink()
                    : PlayerGestureDetector(
                        onSeekStart: () {
                          _panel.seekDirection = 0;
                          _panel.seekCancelPending = false;
                          _beginInteractiveSeek();
                        },
                        onSeekUpdate: (double delta, bool cancelPending) {
                          _panel.showSeekTime = true;
                          _panel.seekCancelPending = cancelPending;
                          if (delta == 0) {
                            return;
                          }
                          _panel.seekDirection = delta > 0 ? 1 : -1;
                          final double msPerPx =
                              _kSeekMsPerScreen / MediaQuery.sizeOf(context).width;
                          _player.seeking.updateInteractiveSeek(
                            _player.playback.currentPosition +
                                Duration(milliseconds: (delta * msPerPx).round()),
                          );
                        },
                        onSeekEnd: (bool cancelled) {
                          _panel.showSeekTime = false;
                          _panel.seekCancelPending = false;
                          _panel.seekDirection = 0;
                          unawaited(_finishInteractiveSeek(cancelled: cancelled));
                        },
                        onVerticalDragUpdate: _onVerticalDrag,
                        onVerticalDragEnd: (DragEndDetails _) => _finishAdjustmentGesture(),
                        onVerticalDragCancel: _finishAdjustmentGesture,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 画面出来之前把 [placeholder] 铺在视频区，出来之后淡出。
///
/// 「出来」以内核报的「第一帧已经上屏」为准。内核解出第一帧时会重建渲染表面，
/// 那一瞬间新表面上还没有画面，这层要跟着再挡一会儿，见 [PlaybackEngine.outputLost]。
class _OutputGate extends StatelessWidget {
  const _OutputGate({required this.playback, required this.placeholder});

  final PlayerPlaybackController playback;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final Widget? cover = placeholder;
    if (cover == null) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        // 封面要铺满整个视频区，所以给紧约束；淡出中的旧组件也得铺满，否则淡出时会缩一下。
        layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
          fit: StackFit.expand,
          children: <Widget>[...previous, if (current != null) current],
        ),
        child: ListenableBuilder(
          listenable: playback,
          builder: (BuildContext context, Widget? _) => playback.hasOutput
              ? const SizedBox.shrink(key: ValueKey<String>('shown'))
              : KeyedSubtree(key: const ValueKey<String>('waiting'), child: cover),
        ),
      ),
    );
  }
}

/// 画面正中的转圈，三种情况共用：
/// - 还没出画面（首次加载 / 切集）：立刻出现，垫在封面上，用 M3E 动画；
/// - 跳转中（拖完进度条松手）：立刻出现，小圆圈；
/// - 播放中卡一下的缓冲：等它持续一小会儿才显示，免得进度条一跳就闪。
class _BufferingIndicator extends StatefulWidget {
  const _BufferingIndicator({required this.playback});

  final PlayerPlaybackController playback;

  @override
  State<_BufferingIndicator> createState() => _BufferingIndicatorState();
}

class _BufferingIndicatorState extends State<_BufferingIndicator> {
  Timer? _timer;

  /// 已经显示出来了。
  bool _visible = false;

  /// 显示之后至少留这么久再收：跳转很快时也不至于闪一下就没。
  Timer? _minShowTimer;
  DateTime? _shownAt;
  static const Duration _minShow = Duration(milliseconds: 320);

  @override
  void initState() {
    super.initState();
    widget.playback.addListener(_onChanged);
    _onChanged();
  }

  @override
  void dispose() {
    widget.playback.removeListener(_onChanged);
    _timer?.cancel();
    _minShowTimer?.cancel();
    super.dispose();
  }

  /// 这次要不要显示、能不能立刻显示。
  ({bool show, bool immediate}) _wanted() {
    final PlayerPlaybackController playback = widget.playback;
    if (playback.failure != null) {
      return (show: false, immediate: false);
    }
    // 还没出画面：等加载，立刻显示。
    if (!playback.hasOutput) {
      return (show: true, immediate: true);
    }
    // 跳转中：也立刻显示，不然跳过去那几百毫秒像卡住。
    if (playback.seeking) {
      return (show: true, immediate: true);
    }
    // 普通缓冲：防抖，避免拖进度条时闪一下。
    return (show: playback.isBuffering && !playback.completed, immediate: false);
  }

  void _onChanged() {
    final ({bool show, bool immediate}) want = _wanted();
    if (!want.show) {
      _timer?.cancel();
      _timer = null;
      _hideSoon();
      return;
    }
    if (_visible) {
      return;
    }
    if (want.immediate) {
      _timer?.cancel();
      _timer = null;
      _show();
      return;
    }
    if (_timer != null) {
      return;
    }
    _timer = Timer(const Duration(milliseconds: 250), () {
      _timer = null;
      if (mounted && _wanted().show) {
        _show();
      }
    });
  }

  void _show() {
    _shownAt = DateTime.now();
    setState(() => _visible = true);
  }

  void _hideSoon() {
    if (!_visible) {
      return;
    }
    final DateTime? shownAt = _shownAt;
    final Duration elapsed = shownAt == null ? _minShow : DateTime.now().difference(shownAt);
    final Duration left = _minShow - elapsed;
    if (left <= Duration.zero) {
      _minShowTimer?.cancel();
      _minShowTimer = null;
      setState(() => _visible = false);
      return;
    }
    if (_minShowTimer != null) {
      return;
    }
    _minShowTimer = Timer(left, () {
      _minShowTimer = null;
      if (mounted && !_wanted().show) {
        setState(() => _visible = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) {
      return const SizedBox.shrink();
    }
    // 等画面 / 缓冲 / 跳转中都用同一个 M3E 加载图标，颜色跟随主题的提亮强调色。
    return Center(
      child: LoadingIndicator(size: 44, color: videoOverlayAccent(Theme.of(context).colorScheme)),
    );
  }
}
