// 播放控制器（页面级），对应 Kazumi 的 PlayerController。
// 把内核、seek、面板、弹幕四个控制器组合起来，对外回答「播放器现在能做什么」。
// 站点相关的事（取播放地址、分集、进度上报）不在这里，页面控制器通过回调接进来。

import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart';

import '../theme.dart';
import 'async_session.dart';
import 'danmaku_controller.dart';
import 'panel_controller.dart';
import 'playback_controller.dart';
import 'playback_engine.dart';
import 'platform_caps.dart';
import 'player_devices.dart';
import 'player_models.dart';
import 'seek_controller.dart';
import 'video_enhance.dart';

class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.settings,
    PlaybackEngine? engine,
    SystemVolume? systemVolume,
    DisplayBrightness? brightness,
    Duration loadTimeout = const Duration(seconds: 20),
    Duration tick = const Duration(seconds: 1),
  })  : _systemVolume = systemVolume ?? const FlutterSystemVolume(),
        _display = brightness ?? const ScreenBrightnessGateway() {
    // 按设置决定视频输出与硬解。
    // auto 的取舍：平时走 gpu（OpenGL ES）保起播速度；但只要开了超分、且设备支持
    // Vulkan（Android 14+/API 34+），就切 gpu-next —— 超分才能走 compute、每帧更省。
    final String renderer = settings.videoRenderer;
    final String vo = renderer == 'auto' ? _autoVideoOutput(settings) : renderer;
    final String hwdec = !settings.hwdecEnabled
        ? 'no'
        : (vo == 'mediacodec_embed' ? 'mediacodec' : settings.hardwareDecoder);
    playback = PlayerPlaybackController(
      engine: engine ??
          MediaKitEngine(vo: vo, hwdec: hwdec, lowLatencyAudio: settings.lowLatencyAudio),
      loadTimeout: loadTimeout,
    );
    danmaku = PlayerDanmakuController(option: danmakuOption);
    playback.addListener(_onPlaybackChanged);
    _systemVolume.listen(_onSystemVolume);
    _ticker = Timer.periodic(tick, (_) => _onTick());
  }

  /// auto 渲染器实际用哪个 vo：
  /// - 开了超分 + 设备支持 Vulkan（API 34+）→ gpu-next，超分可走 compute、每帧更省；
  /// - 否则 → gpu（OpenGL ES），保证起播速度；SDK<34 的 Vulkan 驱动不稳，也回落 gpu。
  static String _autoVideoOutput(AppSettings settings) {
    final int sdk = PlatformCaps.androidSdk ?? 0;
    if (settings.superResolution.isOn && sdk >= 34) {
      debugPrint('[player] 超分已开 + API $sdk：auto 改用 gpu-next（compute 可用）');
      return 'gpu-next';
    }
    return PlatformCaps.defaultVideoOutput;
  }

  final AppSettings settings;


  /// 内核状态：进度、时长、是否在播、是否缓冲。
  late final PlayerPlaybackController playback;
  final SystemVolume _systemVolume;
  final DisplayBrightness _display;
  final AsyncSessionOwner _sessions = AsyncSessionOwner();

  /// 界面状态：面板显隐、HUD、画面比例。
  late final PlayerPanelController panel = PlayerPanelController();

  /// 弹幕数据与投放。
  late final PlayerDanmakuController danmaku;

  /// 进度条拖动、横滑快进这类交互式 seek。
  late final PlayerSeekController seeking = PlayerSeekController(
    playback: playback,
    danmaku: danmaku,
    pause: pause,
    play: play,
    onSeekCompleted: () async {
      await onSeekCompleted?.call();
    },
  );

  /// 每秒一次，把当前进度交给页面去记录（页面据此写本地续播点、上报服务端）。
  void Function(Duration position, Duration duration)? onTick;

  /// 播到片尾。怎么处理（连播还是重播）由页面决定。
  Future<void> Function()? onCompleted;

  /// 用户主动暂停时（页面借此立刻保存进度）。
  Future<void> Function()? onPaused;

  /// 一次跳转完成后（页面借此立刻保存进度）。
  Future<void> Function()? onSeekCompleted;

  /// 正在播放的文件地址，以及它在站点上对应的分集。
  String videoUrl = '';
  int sectionId = 0;
  String _title = '';
  String _episodeTitle = '';

  /// 顶栏显示的「番剧 · 第 N 集」
  String get mediaTitle => _episodeTitle.isEmpty ? _title : '$_title · $_episodeTitle';

  Timer? _ticker;
  Timer? _volumeGestureTimer;
  double? _pendingGestureVolume;
  Future<void>? _shutdownFuture;
  bool _completedHandled = false;

  /// 打开一个视频。被更新的打开请求取代时返回 false，调用方不应再做任何收尾。
  Future<bool> init(PlaybackInitParams params) async {
    final session = _sessions.begin();
    // 尽早把地址交给本机代理开始预取，和下面的音量 / 倍速 / 着色器初始化并行。
    // 代理注册可能还在跑，open 里会等它。
    final Future<void> prepared =
        playback.engine.prepare(params.url, httpHeaders: params.httpHeaders);
    videoUrl = params.url;
    sectionId = params.sectionId;
    _title = params.title;
    _episodeTitle = params.episodeTitle;
    _completedHandled = false;
    seeking.invalidateInteractiveSeek();

    if (playback.volume < 0) {
      try {
        playback.volume = await _systemVolume.getVolume();
      } catch (_) {
        playback.volume = 100;
      }
    }
    if (session.isStale) {
      return false;
    }
    // 播放期间不弹系统自己的音量条，音量变化由播放器的 HUD 显示。
    unawaited(_systemVolume.setShowSystemUI(false).catchError((Object _) {}));
    panel.aspectRatioMode = settings.aspectRatio;
    danmaku.updateOption(danmakuOption);
    await setPlaybackSpeed(settings.defaultSpeed);
    if (session.isStale) {
      return false;
    }
    // 着色器先设好，第一帧出来就是处理过的画面（和 Kazumi 一样在 open 之前设）。
    try {
      await playback.engine.applySuperResolution(settings.superResolution, shader: settings.superResolutionShader);
    } catch (_) {}
    if (session.isStale) {
      return false;
    }
    await prepared;
    if (session.isStale) {
      return false;
    }
    final opened = await playback.open(
      params.url,
      httpHeaders: params.httpHeaders,
      start: params.start,
    );
    return opened && session.isActive;
  }

  /// 切换超分档位：存设置并立刻作用到当前内核。
  Future<void> setSuperResolution(SuperResolutionMode mode) async {
    await settings.setSuperResolution(mode);
    try {
      await playback.engine.applySuperResolution(mode, shader: settings.superResolutionShader);
    } catch (_) {}
  }

  /// 同时设置档位 + 着色器类型，并立刻作用到当前内核。
  Future<void> setSuperResolutionSelection(SuperResolutionMode mode, SuperResolutionShader shader) async {
    await settings.setSuperResolutionShader(shader);
    await settings.setSuperResolution(mode);
    try {
      await playback.engine.applySuperResolution(mode, shader: shader);
    } catch (_) {}
  }

  Future<void> setPlaybackSpeed(double speed) async {
    await playback.setPlaybackSpeed(speed);
    danmaku.updateOption(danmakuOption);
  }

  Future<void> playOrPause() async {
    // 播完之后按播放 = 从头重播。
    if (playback.completed) {
      await playback.restartFromBeginning();
      return;
    }
    if (playback.playing) {
      await pause();
      await _notifyPaused();
    } else {
      await play();
    }
  }

  /// 退到后台时调用：暂停并把进度立刻记下来。
  Future<void> pauseInBackground() async {
    await pause();
    await _notifyPaused();
  }

  Future<void> seek(Duration target) => seeking.seekTo(target);

  /// 换集时调用：停掉当前这集。新的地址要等 [init] 才会打开。
  Future<void> stopForSwitch() {
    seeking.invalidateInteractiveSeek();
    return playback.stop();
  }

  Future<void> seekBy(Duration offset) => seeking.seekTo(playback.currentPosition + offset);

  Future<void> pause() async {
    try {
      await playback.engine.pause();
    } catch (_) {
      return;
    }
  }

  Future<void> play() async {
    try {
      await playback.engine.play();
    } catch (_) {
      return;
    }
  }

  /// 弹幕画布跟着真实的播放状态走：暂停时停，恢复时续上。
  void _onPlaybackChanged() {
    danmaku.setPlaying(playback.playing);
  }

  /// 手势过程中只更新本地数值，写系统音量由 80ms 的防抖统一做，手势结束再补一次。
  void setVolumeDuringGesture(double value) {
    _pendingGestureVolume = value.clamp(0.0, 100.0);
    playback.updateVolume(_pendingGestureVolume!);
    _volumeGestureTimer?.cancel();
    _volumeGestureTimer = Timer(const Duration(milliseconds: 80), () {
      final volume = _pendingGestureVolume;
      if (volume == null) {
        return;
      }
      unawaited(playback.syncVolumeToDevice(_systemVolume, volume));
    });
  }

  Future<void> finishVolumeGesture() async {
    _volumeGestureTimer?.cancel();
    _volumeGestureTimer = null;
    final volume = _pendingGestureVolume;
    _pendingGestureVolume = null;
    playback.invalidatePreciseVolume();
    await playback.syncVolumeToDevice(_systemVolume, volume ?? playback.volume);
  }

  Future<void> setVolume(double value) async {
    playback.updateVolume(value);
    final target = playback.preciseVolume >= 0 ? playback.preciseVolume : playback.volume;
    await playback.syncVolumeToDevice(_systemVolume, target);
  }

  void _onSystemVolume(double value) {
    // 自己正在拖音量时，系统回报的是刚写进去的值，不用再同步回来。
    if (panel.volumeSeeking) {
      return;
    }
    playback.applyExternalVolume(value);
  }

  Future<void> setBrightness(double value) async {
    panel.brightness = value;
    try {
      await _display.set(value);
    } catch (_) {}
  }

  /// 把系统当前亮度同步到面板（手势开始前调用，HUD 才能从真实值起步）。
  Future<void> syncBrightness() async {
    if (panel.brightnessSeeking) {
      return;
    }
    try {
      panel.brightness = await _display.get();
    } catch (_) {}
  }

  /// 弹幕开关，返回现在是否开着。没有弹幕的剧集打不开。
  bool handleDanmaku() {
    danmaku.clear();
    if (danmaku.danmakuOn) {
      danmaku.danmakuOn = false;
      unawaited(settings.setDanmakuOn(false));
      return false;
    }
    if (!danmaku.hasDanmaku) {
      return false;
    }
    danmaku.danmakuOn = true;
    unawaited(settings.setDanmakuOn(true));
    return true;
  }

  /// 由设置生成弹幕的显示参数。开了「跟随倍速」时，弹幕飞行时长按倍速缩短。
  DanmakuOption get danmakuOption {
    final follow = settings.danmakuFollowSpeed ? playback.playerSpeed : 1.0;
    return DanmakuOption(
      fontSize: settings.danmakuFontSize,
      opacity: settings.danmakuOpacity,
      area: settings.danmakuArea,
      duration: settings.danmakuDuration / follow,
      hideTop: !settings.danmakuTop,
      hideScroll: !settings.danmakuScroll,
      hideBottom: !settings.danmakuBottom,
      strokeWidth: settings.danmakuBorder ? 1.5 : 0,
      lineHeight: settings.danmakuLineHeight,
    );
  }

  void _onTick() {
    if (playback.loading || playback.failure != null) {
      return;
    }
    final position = playback.currentPosition;
    danmaku.emitUpTo(position);
    onTick?.call(position, playback.duration);
    if (playback.completed) {
      if (!_completedHandled) {
        _completedHandled = true;
        unawaited(_complete());
      }
    } else {
      _completedHandled = false;
    }
  }

  Future<void> _complete() async {
    try {
      await onCompleted?.call();
    } catch (_) {}
  }

  Future<void> _notifyPaused() async {
    try {
      await onPaused?.call();
    } catch (_) {}
  }

  /// 页面退出时调用。所有权当场摘掉，原生资源的释放可以在路由动画之后才完成。
  void beginShutdown() {
    if (_shutdownFuture != null) {
      return;
    }
    _sessions.close();
    _ticker?.cancel();
    _volumeGestureTimer?.cancel();
    seeking.invalidateInteractiveSeek();
    _systemVolume.removeListener();
    unawaited(_systemVolume.setShowSystemUI(true).catchError((Object _) {}));
    unawaited(_display.reset().catchError((Object _) {}));
    _shutdownFuture = playback.stop().catchError((Object _) {});
  }

  @override
  void dispose() {
    beginShutdown();
    playback.removeListener(_onPlaybackChanged);
    _ticker?.cancel();
    _volumeGestureTimer?.cancel();
    playback.dispose();
    danmaku.dispose();
    panel.dispose();
    // 释放 mpv 内核。走到这里时画面组件已经卸载（子组件先于页面销毁），可以直接放；
    // 等上面的 stop 落地再放，不然每进一次播放页就漏一个内核实例。
    unawaited(
      _shutdownFuture!.then((Object? _) => playback.engine.dispose()).catchError((Object _) {}),
    );
    super.dispose();
  }
}
