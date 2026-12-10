// 播放器测试用的假实现：不依赖 mpv 和平台通道，行为由测试自己触发。

import 'dart:async';

import 'package:cycani/data/api.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/player/playback_engine.dart';
import 'package:cycani/player/player_devices.dart';
import 'package:cycani/player/video_enhance.dart';
import 'package:cycani/data/resume_store.dart';

/// 假的播放内核。流由测试手动触发，open / seek / play 的调用都记下来。
class FakePlaybackEngine implements PlaybackEngine {
  final StreamController<Duration> _position = StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _duration = StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _buffer = StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(sync: true);
  final StreamController<bool> _buffering = StreamController<bool>.broadcast(sync: true);
  final StreamController<bool> _completed = StreamController<bool>.broadcast(sync: true);
  final StreamController<void> _loaded = StreamController<void>.broadcast(sync: true);
  final StreamController<void> _presented = StreamController<void>.broadcast(sync: true);
  final StreamController<void> _outputLost = StreamController<void>.broadcast(sync: true);
  final StreamController<String> _errors = StreamController<String>.broadcast(sync: true);

  final List<String> opened = <String>[];
  final List<Duration> starts = <Duration>[];
  final List<Duration> seeks = <Duration>[];
  final List<double> rates = <double>[];
  int playCalls = 0;
  int pauseCalls = 0;
  bool disposed = false;

  /// 非空时，下一次 open 等它完成，用来模拟慢请求。
  Completer<void>? openGate;
  bool failNextOpen = false;

  /// 提前准备过的地址、预告过的跳转位置，测试可以断言。
  final List<String> prepared = <String>[];
  final List<Duration> hints = <Duration>[];

  @override
  Future<void> prepare(String url, {required Map<String, String> httpHeaders}) async {
    prepared.add(url);
  }

  @override
  void hintSeek(Duration position) {
    hints.add(position);
  }

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<Duration> get buffer => _buffer.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<void> get loaded => _loaded.stream;
  @override
  Stream<void> get presented => _presented.stream;
  @override
  Stream<void> get outputLost => _outputLost.stream;
  @override
  Stream<String> get errors => _errors.stream;

  @override
  Future<Map<String, String>> describeStream() async => const <String, String>{
        'video-codec': 'H.264',
        'hwdec-current': 'mediacodec',
        'width': '1920',
        'height': '1080',
        'container-fps': '23.976',
        'video-bitrate': '3800000',
        'cache-speed': '2100000',
      };

  @override
  Future<void> open(
    String url, {
    required Map<String, String> httpHeaders,
    Duration start = Duration.zero,
    bool play = true,
  }) async {
    opened.add(url);
    starts.add(start);
    final Completer<void>? gate = openGate;
    openGate = null;
    if (gate != null) {
      await gate.future;
    }
    if (failNextOpen) {
      failNextOpen = false;
      throw StateError('open failed');
    }
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
  }

  @override
  Future<void> setRate(double rate) async {
    rates.add(rate);
  }

  /// 记录超分档位的调用，测试里核对。
  final List<SuperResolutionMode> superResolutions = <SuperResolutionMode>[];

  @override
  Future<void> applySuperResolution(SuperResolutionMode mode, {SuperResolutionShader shader = SuperResolutionShader.fragment}) async {
    superResolutions.add(mode);
  }

  @override
  Future<void> dispose() {
    disposed = true;
    return Future.wait<void>(<Future<void>>[
      _position.close(),
      _duration.close(),
      _buffer.close(),
      _playing.close(),
      _buffering.close(),
      _completed.close(),
      _loaded.close(),
      _presented.close(),
      _outputLost.close(),
      _errors.close(),
    ]);
  }

  void emitPosition(Duration value) => _position.add(value);
  void emitDuration(Duration value) => _duration.add(value);
  void emitBuffer(Duration value) => _buffer.add(value);
  void emitPlaying(bool value) => _playing.add(value);
  void emitBuffering(bool value) => _buffering.add(value);
  void emitCompleted(bool value) => _completed.add(value);
  void emitLoaded() => _loaded.add(null);

  /// 模拟内核报「seek 之后的第一帧上屏了」。
  void emitPresented() => _presented.add(null);

  /// 模拟渲染表面重建：新表面上还没有画面。
  void emitOutputLost() => _outputLost.add(null);
  void emitError(String message) => _errors.add(message);

  /// 一次正常的「加载成功、画面上屏、开始播放」。
  void loadNormally({Duration duration = const Duration(minutes: 24)}) {
    emitLoaded();
    emitDuration(duration);
    emitBuffering(false);
    emitPlaying(true);
    emitPresented();
  }
}

/// 假的系统音量。
class FakeSystemVolume implements SystemVolume {
  double value = 40;
  final List<double> sets = <double>[];
  final List<void Function(double volume)> listeners = <void Function(double volume)>[];
  bool? showSystemUi;

  @override
  Future<double> getVolume() async => value;

  @override
  Future<void> setVolume(double volume) async {
    sets.add(volume);
    value = volume;
  }

  @override
  void listen(void Function(double volume) listener) => listeners.add(listener);

  @override
  void removeListener() => listeners.clear();

  @override
  Future<void> setShowSystemUI(bool shown) async {
    showSystemUi = shown;
  }

  /// 模拟用户按了音量键。
  void nudge(double next) {
    value = next;
    for (final void Function(double volume) listener in listeners) {
      listener(next);
    }
  }
}

/// 假的屏幕亮度。
class FakeBrightness implements DisplayBrightness {
  double value = 0.3;
  final List<double> sets = <double>[];
  int resets = 0;

  @override
  Future<double> get() async => value;

  @override
  Future<void> set(double value) async {
    sets.add(value);
    this.value = value;
  }

  @override
  Future<void> reset() async {
    resets++;
  }
}

/// 内存里的续播记录。
class MemoryResumeStore implements ResumeStore {
  final Map<int, ResumePoint> points = <int, ResumePoint>{};

  @override
  Future<ResumePoint?> read(int videoId) async => points[videoId];

  @override
  Future<void> write(int videoId, ResumePoint point) async {
    points[videoId] = point;
  }
}

/// 假的站点接口：不联网，返回固定数据，调用都记下来。
class FakeApi extends CycApi {
  List<AnimeSection> sections = const <AnimeSection>[];
  final List<int> playUrlRequests = <int>[];

  /// 非空时，下一次 allSections 等它完成。
  Completer<void>? sectionsGate;

  /// 非空时，下一次 playUrl 等它完成。
  Completer<void>? playUrlGate;

  /// 非空时，之后每次 playUrl 都抛它（模拟没登录）。
  ApiException? failPlayUrl;

  /// 非空时，只有下一次 playUrl 抛它（模拟网络抖动）。
  ApiException? failNextPlayUrl;

  /// 进播放页不该再拉观看历史，数着它有没有被调。
  int historiesRequests = 0;
  final List<(int, int, int)> reports = <(int, int, int)>[];

  int sectionsRequests = 0;

  @override
  Future<List<AnimeSection>> allSections(int videoId, String playerCode) async {
    sectionsRequests++;
    final Completer<void>? gate = sectionsGate;
    sectionsGate = null;
    if (gate != null) {
      await gate.future;
    }
    return sections;
  }

  @override
  Future<PlayInfo> playUrl(int sectionId) async {
    playUrlRequests.add(sectionId);
    final Completer<void>? gate = playUrlGate;
    playUrlGate = null;
    if (gate != null) {
      await gate.future;
    }
    final ApiException? error = failPlayUrl ?? failNextPlayUrl;
    failNextPlayUrl = null;
    if (error != null) {
      throw error;
    }
    return PlayInfo(name: '默认线路', url: 'https://video.example/$sectionId.m3u8');
  }

  @override
  Future<List<DanmakuItem>> danmaku(int sectionId) async => const <DanmakuItem>[];

  @override
  Future<List<Map<String, dynamic>>> histories({int pageSize = 20}) async {
    historiesRequests++;
    return const <Map<String, dynamic>>[];
  }
  @override
  Future<void> reportProgress({
    required int sectionId,
    required int progressSeconds,
    required int durationSeconds,
  }) async {
    reports.add((sectionId, progressSeconds, durationSeconds));
  }

  @override
  Future<bool> isFavorite(int videoId) async => false;
}

/// 一部三集的测试番剧，分集 id 101 / 102 / 103。[withBackupLine] 时多一条备用线路。
AnimeDetail testDetail({bool withBackupLine = false}) => AnimeDetail.fromJson(<String, dynamic>{
      'id': 3935,
      'title': '测试番剧',
      'play_from': <Map<String, dynamic>>[
        <String, dynamic>{'code': 'main', 'title': '主线', 'count': 3},
        if (withBackupLine) <String, dynamic>{'code': 'backup', 'title': '备用', 'count': 3},
      ],
      'sections': <Map<String, dynamic>>[
        <String, dynamic>{'id': 101, 'title': '第01集'},
        <String, dynamic>{'id': 102, 'title': '第02集'},
        <String, dynamic>{'id': 103, 'title': '第03集'},
      ],
    });

AnimeSection section(int id, String title, int order) =>
    AnimeSection.fromJson(<String, dynamic>{'id': id, 'title': title}, order - 1);
