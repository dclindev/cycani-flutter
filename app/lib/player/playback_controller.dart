// 播放内核的状态与控制，对应 Kazumi 的 PlayerPlaybackController（mobx 换成 ChangeNotifier）。
// 只管「这一个视频文件」：加载、播放、进度、倍速、音量。它不认识站点和分集，那些在页面控制器里。

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'async_session.dart';
import 'player_devices.dart';
import 'playback_engine.dart';

/// 起播点离结尾不足这个时长时，视为「上次其实已经看完了」：
/// 播完后从头重播，而不是直接连播到下一集。
const Duration kNearEndThreshold = Duration(seconds: 5);

class PlayerPlaybackController extends ChangeNotifier {
  PlayerPlaybackController({
    required this.engine,
    this.loadTimeout = const Duration(seconds: 20),
  }) {
    _subscriptions = <StreamSubscription<void>>[
      engine.position.listen(_onPosition),
      engine.duration.listen(_onDuration),
      engine.buffer.listen((Duration value) {
        buffer = value;
        _notify();
      }),
      engine.playing.listen((bool value) {
        playing = value;
        _notify();
      }),
      engine.buffering.listen((bool value) {
        isBuffering = value;
        _notify();
      }),
      engine.completed.listen(_onCompleted),
      engine.loaded.listen((void _) => _onLoaded()),
      engine.errors.listen(_onError),
      engine.presented.listen((void _) => _onPresented()),
      engine.outputLost.listen((void _) => _onOutputLost()),
    ];
  }

  final PlaybackEngine engine;

  /// 打开后这么久还没加载成功，就按失败处理。
  final Duration loadTimeout;

  final AsyncSessionOwner _sessions = AsyncSessionOwner();
  late final List<StreamSubscription<void>> _subscriptions;
  final ValueNotifier<Duration> _position = ValueNotifier<Duration>(Duration.zero);
  Timer? _loadWatchdog;
  bool _disposed = false;

  /// 界面显示的位置：拖进度条期间是预览位置，其余时间跟随内核（已节流）。
  Duration get currentPosition => _position.value;
  ValueListenable<Duration> get position => _position;

  /// 内核的真实位置，不节流，拖动预览时也不变。快进 HUD 用它算偏移量。
  Duration playerPosition = Duration.zero;

  /// 拖动预览进行中：界面位置由预览值驱动。
  bool _previewing = false;

  /// 刚发完 seek 时内核的位置要过一会儿才跟上，这段时间界面先停在目标位置。
  Duration? _heldTarget;
  Timer? _holdTimer;

  /// 正在解析 / 打开，还没有可操作的画面。
  bool loading = true;
  bool playing = false;
  bool isBuffering = false;
  bool completed = false;
  Duration duration = Duration.zero;
  Duration buffer = Duration.zero;
  double playerSpeed = 1.0;

  /// 系统音量，0–100；-1 表示还没读到。
  double volume = -1;

  /// 手势调节时的精确音量，避免节流造成累计误差。
  double preciseVolume = -1;

  /// 本次打开的起播秒数（续播点）。
  int startOffset = 0;

  bool _started = false;

  /// 本次打开是否已经成功加载过。
  bool get started => _started;

  /// 非空表示这一集打不开，播放器应当显示错误面板。
  String? failure;

  /// 正在跳转：seek 发出去了、目标位置的画面还没上屏。播放器据此显示一个小转圈。
  ///
  /// 不能只看内核的 buffering——跳转前会先暂停，暂停状态下的 seek 往往不报 buffering，
  /// 本地/已缓存的位置更是瞬间完成；反过来 buffering 也会被网络抖动误触发。
  bool get seeking => _seeking;
  bool _seeking = false;
  Timer? _seekWatchdog;

  /// 本次跳转的目标位置。和 [_heldTarget] 分开：界面位置在靠近目标后就交还给内核，
  /// 但转圈要一直留到位置真正越过目标（新帧开始走）为止。
  Duration? _seekTarget;

  /// 跳转最多等这么久，超时就把转圈收掉，免得卡住一直转。
  /// 网络慢的时候 mpv 跳过去要等到新位置的数据，5 秒经常不够。
  static const Duration _seekTimeout = Duration(seconds: 12);

  ///
  /// 以内核报的「seek 之后第一帧上屏」为准；内核没报的话，看位置有没有越过起播点。
  bool get hasOutput => _hasOutput;
  bool _hasOutput = false;

  /// 这次打开，从 [open] 到内核加载成功 / 画面上屏分别花了多久。排查「进页面慢」用。
  Duration? get openToLoaded => _openToLoaded;
  Duration? get openToOutput => _openToOutput;
  Duration? _openToLoaded;
  Duration? _openToOutput;
  Duration _openStart = Duration.zero;
  final Stopwatch _openClock = Stopwatch();

  /// 这次打开出画面时完成；没有正在进行的打开时立刻完成。
  Future<void> get firstOutput => _output?.future ?? Future<void>.value();
  Completer<void>? _output;


  /// 本次是从离结尾很近的地方续播的，播完不算「看完」。
  bool get resumedNearEnd {
    if (startOffset <= 0 || duration <= Duration.zero) {
      return false;
    }
    return Duration(seconds: startOffset) >= duration - kNearEndThreshold;
  }

  @override
  void dispose() {
    _disposed = true;
    _sessions.close();
    _loadWatchdog?.cancel();
    _seekWatchdog?.cancel();
    _holdTimer?.cancel();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _position.dispose();
    super.dispose();
  }

  /// 打开新视频。晚到的旧会话一律作废，只有最后一次 open 算数。
  Future<bool> open(
    String url, {
    required Map<String, String> httpHeaders,
    Duration start = Duration.zero,
    bool play = true,
  }) async {
    final session = _sessions.begin();
    startOffset = start.inSeconds;
    _resetForOpen(start);
    try {
      await engine.open(url, httpHeaders: httpHeaders, start: start, play: play);
    } catch (_) {
      if (session.isStale) {
        return false;
      }
      _fail('无法打开视频，请重试');
      return false;
    }
    if (session.isStale) {
      return false;
    }
    loading = false;
    _notify();
    return true;
  }

  /// 停止并清空状态。页面退出时调用。
  Future<void> stop() async {
    _sessions.cancel();
    _loadWatchdog?.cancel();
    _releaseHold();
    _previewing = false;
    loading = true;
    playing = false;
    isBuffering = false;
    completed = false;
    _started = false;
    failure = null;
    _hasOutput = false;
    // 首帧还没上屏就 stop（切集 / 退出）：等着的 firstOutput 不能就此变成永不完成的 Future。
    final Completer<void>? pending = _output;
    if (pending != null && !pending.isCompleted) pending.complete();
    _output = null;
    _seekWatchdog?.cancel();
    _seekWatchdog = null;
    _seeking = false;
    _seekTarget = null;
    _openToLoaded = null;
    _openToOutput = null;
    _openClock.stop();
    _position.value = Duration.zero;
    playerPosition = Duration.zero;
    duration = Duration.zero;
    buffer = Duration.zero;
    _notify();
    try {
      await engine.stop();
    } catch (_) {}
  }

  void _resetForOpen(Duration start) {
    _loadWatchdog?.cancel();
    _seekWatchdog?.cancel();
    _seekWatchdog = null;
    _seeking = false;
    _seekTarget = null;
    _hasOutput = false;
    final Completer<void>? previous = _output;
    if (previous != null && !previous.isCompleted) previous.complete();
    _output = Completer<void>();
    _openToLoaded = null;
    _openToOutput = null;
    _openStart = start;
    _openClock
      ..reset()
      ..start();
    _releaseHold();
    _previewing = false;
    _position.value = Duration.zero;
    playerPosition = Duration.zero;
    duration = Duration.zero;
    buffer = Duration.zero;
    playing = false;
    isBuffering = true;
    completed = false;
    _started = false;
    failure = null;
    loading = true;
    // 打开失败时 mpv 不会发任何「结束」信号，只能靠超时兜底。
    _loadWatchdog = Timer(loadTimeout, () {
      if (!_started) {
        _fail('加载超时，请重试或切换线路');
      }
    });
    _notify();
  }

  void _onPosition(Duration value) {
    playerPosition = value;
    // 播放中要等位置真的越过目标再收转圈——`seeking` 变 false 只代表跳转命令结束，
    // 新位置的帧可能还要等网络和解码，早收会看到「转圈没了但画面还冻着」。
    // 注意用 [_seekTarget] 而不是 [_heldTarget]：界面位置在靠近目标后就交还内核了。
    final Duration? target = _seekTarget;
    if (_seeking && target != null && value >= target + const Duration(milliseconds: 150)) {
      _finishSeeking();
    }
    // 内核没报「上屏」时的兜底：位置越过起播点了，说明画面早就在走。
    // seek 期间内核报的位置就是起播点本身，所以必须「越过」才算。
    if (!_hasOutput && _started && value > _openStart + const Duration(milliseconds: 400)) {
      _markOutput();
    }
    // 内核追上目标位置了，把界面交还给内核。
    final Duration? held = _heldTarget;
    if (held != null && (value - held).abs() <= const Duration(seconds: 1)) {
      _releaseHold();
    }
    // 拖进度条 / 手势快进、以及刚发完 seek 的时候，界面位置不被内核的真实位置覆盖。
    if (_previewing || _heldTarget != null) {
      return;
    }
    // time-pos 每帧都在变，按媒体时间节流到约 20 次/秒；往回跳（seek）立即生效。
    final last = _position.value;
    if (value < last || value - last >= const Duration(milliseconds: 50)) {
      _position.value = value;
    }
  }

  void _releaseHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _heldTarget = null;
  }

  void _onDuration(Duration value) {
    duration = value;
    if (value > Duration.zero) {
      _markStarted();
    }
    _notify();
  }

  void _onCompleted(bool value) {
    completed = value;
    if (value) {
      playing = false;
    }
    _notify();
  }

  void _onLoaded() {
    if (!_started) {
      _markStarted();
      _openClock.stop();
      _openToLoaded = _openClock.elapsed;
      _openClock.start();
    }
    _notify();
  }

  /// 内核报：seek 之后的第一帧上屏了。还没加载成功时收到的上报不算。
  void _onPresented() {
    if (!_started) {
      return;
    }
    _markOutput();
    // 播放中不在这里收转圈：mpv 的 seeking=false 可能早于新帧真正上屏。
    // 暂停时没有位置推进，只能以上屏为准。
    if (!playing) {
      _finishSeeking();
    }
  }

  /// 发出 seek 时调用：进入「跳转中」。
  void beginSeeking() {
    _seekWatchdog?.cancel();
    if (!_seeking) {
      _seeking = true;
      // holdPositionAt 一般已经设过目标；没有的话用当前界面位置兜底。
      _seekTarget ??= _position.value;
      _notify();
    }
    _seekWatchdog = Timer(_seekTimeout, _finishSeeking);
  }

  void _finishSeeking() {
    _seekWatchdog?.cancel();
    _seekWatchdog = null;
    _seekTarget = null;
    if (!_seeking) {
      return;
    }
    _seeking = false;
    _notify();
  }

  /// 渲染表面换了（比如内核解出第一帧后按视频尺寸重建表面）：新表面上还没有画面。
  void _onOutputLost() {
    if (!_hasOutput) {
      return;
    }
    _hasOutput = false;
    _notify();
  }

  void _markOutput() {
    if (_hasOutput) {
      return;
    }
    _hasOutput = true;
    // 一次打开只记第一次上屏的耗时，表面重建之后再上屏不计。
    if (_openToOutput == null) {
      _openClock.stop();
      _openToOutput = _openClock.elapsed;
      final Completer<void>? output = _output;
      if (output != null && !output.isCompleted) {
        output.complete();
      }
    }
    _notify();
  }

  void _markStarted() {
    if (_started) {
      return;
    }
    _started = true;
    _loadWatchdog?.cancel();
    // 之前可能因为加载超时 / 瞬时错误置过 failure，但内核随后真的加载成功了：
    // 这里解除错误态，否则错误遮罩会一直挡着，进度记录和自动连播也会被一起拦住。
    if (failure != null) {
      failure = null;
      loading = false;
    }
  }

  void _onError(String message) {
    // 已经播起来了：这时候的错误日志多半是单次网络抖动或解码器回退，不打断播放。
    if (_started || failure != null) {
      return;
    }
    final reason = _describeOpenError(message);
    if (reason != null) {
      _fail(reason);
    }
  }

  /// 把 mpv 的错误日志翻成用户看得懂的原因；看不出来路的消息返回 null，等超时兜底。
  static String? _describeOpenError(String message) {
    if (message.contains('Failed to recognize file format')) {
      return '无法识别视频格式，请切换线路';
    }
    if (message.contains('Failed to resolve')) {
      return '域名解析失败，请检查网络';
    }
    if (message.contains('Server returned')) {
      return '视频源拒绝了请求，链接可能已过期，请重试';
    }
    if (message.contains('Connection refused') ||
        message.contains('Connection timed out') ||
        message.contains('Connection reset') ||
        message.contains('Network is unreachable') ||
        message.contains('Failed to open')) {
      return '连接视频源失败，请重试或切换线路';
    }
    return null;
  }

  void _fail(String reason) {
    _loadWatchdog?.cancel();
    loading = false;
    failure = reason;
    _notify();
  }

  /// 从头重播当前视频。[startOffset] 在重播落地后才归零，
  /// 避免自动连播在这期间抢先触发。
  Future<void> restartFromBeginning() async {
    try {
      await engine.seek(Duration.zero);
      await engine.play();
    } catch (_) {
      return;
    }
    startOffset = 0;
  }

  Future<void> setPlaybackSpeed(double speed) async {
    playerSpeed = speed;
    _notify();
    try {
      await engine.setRate(speed);
    } catch (_) {}
  }

  /// 手势过程中只改本地数值，真正写系统音量由 [syncVolumeToDevice] 防抖后做。
  void updateVolume(double value) {
    value = value.clamp(0.0, 100.0);
    preciseVolume = value;
    // 整数部分没变就不重建界面，HUD 本来也只显示到 1%。
    if (volume.toInt() == value.toInt()) {
      return;
    }
    volume = value;
    _notify();
  }

  /// 音量被按键、控制中心等外部因素改变时同步，并清掉手势缓存的精确值。
  void applyExternalVolume(double value) {
    preciseVolume = -1;
    volume = value.clamp(0.0, 100.0);
    _notify();
  }

  void invalidatePreciseVolume() {
    preciseVolume = -1;
  }

  Future<void> syncVolumeToDevice(SystemVolume systemVolume, [double? value]) async {
    final target = (value ?? volume).clamp(0.0, 100.0);
    if (target < 0) {
      return;
    }
    try {
      await systemVolume.setVolume(target);
    } catch (_) {}
  }

  /// 发出 seek 的同时调用：界面立刻跳到 [target] 并停住，等内核报到目标附近的位置再放手。
  /// seek 没生效时两秒后也会放手，免得界面永远停在一个到不了的位置。
  void holdPositionAt(Duration target) {
    _releaseHold();
    _heldTarget = target;
    _seekTarget = target;
    _position.value = target;
    engine.hintSeek(target);
    _holdTimer = Timer(const Duration(seconds: 2), _releaseHold);
  }

  /// 拖动预览期间：界面位置不再跟随内核，改由 [setPreviewPosition] 驱动。
  void beginPreview() {
    _previewing = true;
  }

  void setPreviewPosition(Duration target) {
    _position.value = target;
    // 拖动过程中就让代理在目标附近预取，松手后 mpv 的 seek 会快很多。
    engine.hintSeek(target);
  }

  void endPreview() {
    _previewing = false;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}
