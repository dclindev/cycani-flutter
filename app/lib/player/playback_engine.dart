// 播放内核的抽象与 media_kit 实现。
// 控制层只依赖 [PlaybackEngine]；mpv 的细节（属性观察、流转发）都收在 [MediaKitEngine] 里，
// 单测换成假实现即可，不需要真的起 mpv。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../services/error_log.dart';
import 'shader_assets.dart';
import 'platform_caps.dart';
import 'video_enhance.dart';
import 'media_proxy.dart';

abstract class PlaybackEngine {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<Duration> get buffer;
  Stream<bool> get playing;
  Stream<bool> get buffering;

  /// 播到片尾（mpv 的 eof-reached）。打开失败不会触发它。
  Stream<bool> get completed;

  /// 文件加载成功（mpv 的 file-loaded 事件）。
  Stream<void> get loaded;

  /// 内核吐出的 error 级日志。单次网络抖动、解码器回退也会出现在这里，不代表播放失败。
  Stream<String> get errors;

  /// 画面上屏了：seek 之后的第一帧已经画出来、音频起播（mpv 的 PLAYBACK_RESTART）。
  /// 每次重新起播都会报一次。
  ///
  /// 注意不是「解出了第一帧」：续播时内核会先解到目标所在分片的开头，离真正出画面可能还差几秒的下载。
  Stream<void> get presented;

  /// 画面被挪到了新的渲染表面上，新表面上还没有画面，要等下一次 [presented]。
  Stream<void> get outputLost;

  /// 出画面之后调，拿一些流信息（编码、硬解、码率、下载速度），只为排查「进页面慢」。
  Future<Map<String, String>> describeStream();

  /// 提前把要播的地址交给内核准备（例如本机代理先开始预取）。
  /// 默认什么都不做；[open] 会在真正打开前等它完成。
  Future<void> prepare(String url, {required Map<String, String> httpHeaders}) async {}

  /// 预告一个跳转目标，让内核/代理提前在目标附近准备数据。默认忽略。
  void hintSeek(Duration position) {}

  Future<void> open(
    String url, {
    required Map<String, String> httpHeaders,
    Duration start = Duration.zero,
    bool play = true,
  });

  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);

  /// 切换超分档位。[shader] 选择片段 / 计算着色器。
  /// 不支持实现的内核（例如测试里的假内核）什么都不做。
  Future<void> applySuperResolution(SuperResolutionMode mode, {SuperResolutionShader shader = SuperResolutionShader.fragment});

  Future<void> dispose();
}

class MediaKitEngine implements PlaybackEngine {
  /// 每次开播都会出现、且确认无影响的 mpv 日志，不写进错误日志，避免把真正的故障淹掉。
  static const List<String> _benignMpvLogParts = <String>[
    'Reading plaintext playlist',
    'due to custom io_open',
    'Both surface and native_window are NULL',
    'Found duplicated MOOV Atom',
    'is not supported by the current version of shaderc',
    // HLS 每个分片一条连接（custom io_open 关掉了 keep-alive），服务端正常关闭时
    // mbedtls_ssl_read 返回 0，mpv 会当成 error 记一条；后面的 HTTP read I/O error
    // 还会保留，真断流时不会漏掉。
    'mbedtls_ssl_read returned -0x0',
  ];

  static bool _isBenignMpvLog(String text) =>
      _benignMpvLogParts.any((String part) => text.contains(part));

  /// [vo] 视频输出（gpu / gpu-next / mediacodec_embed）。传 null 时按平台自动选：
  /// Android 14+ 用 gpu-next（libmpv 由 third_party/media_kit 的构建 hook 提供，
  /// 含 libplacebo/Vulkan/shaderc），其余用 gpu。[hwdec] 硬解方式（auto-safe / mediacodec / no）。
  /// [lowLatencyAudio] 开 = OpenSLES，关 = `audiotrack,opensles`（官方 App 同款，AudioTrack 优先）。
  MediaKitEngine({String? vo, String hwdec = 'auto-safe', bool lowLatencyAudio = false}) {
    final String resolvedVo = vo ?? PlatformCaps.defaultVideoOutput;
    _vo = resolvedVo;
    debugPrint('[player] vo=$resolvedVo, hwdec=$hwdec, lowLatencyAudio=$lowLatencyAudio (androidSdk=${PlatformCaps.androidSdk})');
    // warn 级别的 mpv 日志也收：解码器/VO 的告警（如 surface 未就绪）对真机排查很有用。
    player = Player(configuration: const PlayerConfiguration(osc: false, logLevel: MPVLogLevel.warn));
    _diskCacheTuned = _tuneDiskCache();
    videoController = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        vo: resolvedVo,
        hwdec: hwdec,
        enableHardwareAcceleration: hwdec != 'no',
        // 与 Kazumi 一致：不用 SurfaceProducer（走 SurfaceTexture），且让 mpv 自己在视频参数就绪后再挂 surface。
        enableAndroidSurfaceProducer: false,
        androidAttachSurfaceAfterVideoParameters: false,
      ),
    );
    // media_kit 在解出第一帧时会按视频尺寸重建渲染表面，那一瞬间新表面上是没有画面的。
    videoController.rect.addListener(_onSurfaceChanged);
    _subscriptions = <StreamSubscription<void>>[
      player.stream.position.listen(_position.add),
      player.stream.duration.listen(_duration.add),
      player.stream.buffer.listen(_buffer.add),
      player.stream.playing.listen(_playing.add),
      player.stream.buffering.listen(_buffering.add),
      player.stream.completed.listen(_completed.add),
      player.stream.error.listen((String error) {
        _errors.add(error);
        ErrorLog.instance.error('player', error);
      }),
      // mpv 自己的 warn/error（着色器编译失败、VO 初始化失败等）默认只进 Dart 流，
      // 收进错误日志，方便在「存储与日志」里回看真机上的播放问题。
      player.stream.log.listen((PlayerLog e) {
        if (_isBenignMpvLog(e.text)) return;
        if (e.level == 'error') {
          ErrorLog.instance.error('mpv', e.text);
        } else if (e.level == 'warn') {
          ErrorLog.instance.warn('mpv', e.text);
        }
      }),
    ];
    unawaited(_observe('file-loaded', _flagTrue, _loaded));
    unawaited(_observe('seeking', _flagFalse, _presented));
    unawaited(_tuneSeeking());
    unawaited(_tuneAudio(lowLatencyAudio));
    unawaited(_tuneAndroidGpu());
    unawaited(_tuneShaderCache());
  }

  late final Player player;

  /// 当前视频输出，用来判断是否支持超分（mediacodec_embed 不支持）。
  late final String _vo;

  /// 交给 media_kit_video 的 Video 组件去画画面。
  late final VideoController videoController;

  late final List<StreamSubscription<void>> _subscriptions;
  late final Future<void> _diskCacheTuned;
  final StreamController<void> _presented = StreamController<void>.broadcast(sync: true);
  final StreamController<void> _outputLost = StreamController<void>.broadcast(sync: true);
  final StreamController<Duration> _position = StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _duration = StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _buffer = StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(sync: true);
  final StreamController<bool> _buffering = StreamController<bool>.broadcast(sync: true);
  final StreamController<bool> _completed = StreamController<bool>.broadcast(sync: true);
  final StreamController<void> _loaded = StreamController<void>.broadcast(sync: true);
  final StreamController<String> _errors = StreamController<String>.broadcast(sync: true);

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
  Stream<String> get errors => _errors.stream;

  @override
  Stream<void> get presented => _presented.stream;

  @override
  Stream<void> get outputLost => _outputLost.stream;

  /// 本次 open 的计时，用来在真机日志里看内核各阶段各花了多久。
  final Stopwatch _openClock = Stopwatch();

  /// 本机分段代理：远端地址在这里并发预取，mpv 只打开 127.0.0.1。
  final MediaProxy _proxy = MediaProxy.instance;
  Uri? _proxyUri;
  String? _preparedSource;
  Future<void>? _prepareTask;

  @override
  Future<void> prepare(String url, {required Map<String, String> httpHeaders}) {
    return _prepareTask = _registerProxy(url, httpHeaders);
  }

  @override
  void hintSeek(Duration position) {
    _proxy.hintSeek(_proxyUri, position, player.state.duration);
  }

  Future<void> _registerProxy(String url, Map<String, String> headers) async {
    if (_preparedSource == url && _proxyUri != null) {
      return;
    }
    _proxy.release(_proxyUri);
    _proxyUri = null;
    _preparedSource = url;
    final Uri remote = Uri.parse(url);
    // 官方 App 的国内 CDN（vhub.babel.gold）本身够快，mpv 直连就是 2 秒级；
    // 本机代理只留给历史上会返回的海外 *.cycstream.com 节点，那里的单连接太慢。
    if (!remote.host.endsWith('cycstream.com')) {
      return;
    }
    try {
      _proxyUri = await _proxy.register(remote: remote, headers: headers);
      debugPrint('[player] 本机代理 ${_proxyUri ?? '不可用，直连'}');
    } catch (e) {
      _proxyUri = null;
      debugPrint('[player] 代理注册失败，直连：$e');
    }
  }

  @override
  Future<void> open(
    String url, {
    required Map<String, String> httpHeaders,
    Duration start = Duration.zero,
    bool play = true,
  }) async {
    _openClock
      ..reset()
      ..start();

    // 代理注册可能已经在 [prepare] 里跑起来了（和音量、倍速、着色器初始化并行）。
    final Future<void>? prepared = _prepareTask;
    if (prepared != null && _preparedSource == url) {
      await prepared;
    } else {
      await (_prepareTask = _registerProxy(url, httpHeaders));
    }
    final String playUrl = _proxyUri?.toString() ?? url;
    // 走本机代理时远端请求头由代理带上，mpv 对本机地址不需要再设一遍。
    final Map<String, String> playHeaders =
        playUrl == url ? httpHeaders : const <String, String>{};

    // media_kit 默认 cache-on-disk=yes，但 Android 上没配 cache-dir，mpv 每次开播都会报
    // "Failed to create file cache"；本工程已有 media_proxy 的磁盘缓存，这里确定关掉再打开。
    await _diskCacheTuned;
    await player.open(Media(playUrl, httpHeaders: playHeaders, start: start), play: play);
    debugPrint('[player] 内核 打开命令返回 @${_openClock.elapsedMilliseconds}ms');
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    _proxy.release(_proxyUri);
    _proxyUri = null;
    _preparedSource = null;
    _prepareTask = null;
    await player.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    // 拖动 / 点进度条时提前让代理在目标附近准备数据，mpv 真跳的时候就不必再冷启动。
    _proxy.hintSeek(_proxyUri, position, player.state.duration);
    return player.seek(position);
  }

  @override
  Future<void> setRate(double rate) => player.setRate(rate);

  /// 把对应档位的 Anime4K 着色器设给 mpv；关闭档清空。
  /// 着色器第一次真正用到时才从 assets 落到应用目录（见 [ShaderAssets]），这里只传绝对路径。
  @override
  Future<void> applySuperResolution(SuperResolutionMode mode, {SuperResolutionShader shader = SuperResolutionShader.fragment}) async {
    // mediacodec_embed 直接把解码帧贴 Surface，用不了 glsl-shaders。
    if (_vo == 'mediacodec_embed') {
      return;
    }
    try {
      final platform = player.platform;
      if (platform is! NativePlayer) {
        return;
      }
      // 关闭档不用着色器文件，直接清空，避免为了关超分去准备一堆文件。
      if (mode == SuperResolutionMode.off) {
        await platform.command(<String>['change-list', 'glsl-shaders', 'clr', '']);
        return;
      }
      // 首次开启超分才拷贝（启动时不再做）。
      final String? dir = await ShaderAssets.ensurePrepared();
      if (dir == null) {
        ErrorLog.instance.warn('player', '超分：着色器准备失败（应用目录不可写？）');
        return;
      }
      // compute 着色器（标准 //!COMPUTE）只有 gpu-next（libplacebo）能跑；vo=gpu 上 mpv 自带的
      // 用户着色器解析器不认 compute/SSBO 指令（会报 Unrecognized command 且超分不生效），
      // 所以 gpu 一律退回片段着色器，保证超分一定有效。
      final bool canCompute = _vo == 'gpu-next';
      final SuperResolutionShader effective = canCompute ? shader : SuperResolutionShader.fragment;
      final List<String> files = anime4kShaders(mode, effective);
      // mpv 的列表用 ':' 分隔；Windows 下是 ';'，这里只跑安卓/桌面 Unix，用 ':'。
      final String paths = files.map((String f) => '$dir/$f').join(':');
      await platform.command(<String>['change-list', 'glsl-shaders', 'set', paths]);
      debugPrint('[player] 超分 ${mode.label} / ${effective.label}：${files.length} 个 shader'
          '（vo=$_vo, GLES=${PlatformCaps.openglesVersion ?? '?'}）');
    } catch (e) {
      ErrorLog.instance.error('player', '超分设置失败', error: e);
    }
  }

  @override
  Future<Map<String, String>> describeStream() async {
    final Map<String, String> info = <String, String>{};
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        for (final String name in const <String>[
          'video-codec',
          'current-vo',
          'hwdec-current',
          'width',
          'height',
          'container-fps',
          'video-bitrate',
          'cache-speed',
        ]) {
          try {
            info[name] = await platform.getProperty(name);
          } catch (_) {}
        }
      }
    } catch (_) {}
    return info;
  }

  @override
  Future<void> dispose() async {
    _proxy.release(_proxyUri);
    _proxyUri = null;
    videoController.rect.removeListener(_onSurfaceChanged);
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await Future.wait<void>(<Future<void>>[
      _presented.close(),
      _outputLost.close(),
      _position.close(),
      _duration.close(),
      _buffer.close(),
      _playing.close(),
      _buffering.close(),
      _completed.close(),
      _loaded.close(),
      _errors.close(),
    ]);
    await player.dispose();
  }

  void _onSurfaceChanged() {
    if (!_outputLost.isClosed) {
      _outputLost.add(null);
    }
  }

  /// mpv 的 flag 属性转成字符串是 yes / no（有的版本是 true / false），两种都认。
  static bool _flagTrue(String value) {
    final String v = value.trim().toLowerCase();
    return v == 'yes' || v == 'true' || v == '1';
  }

  static bool _flagFalse(String value) {
    final String v = value.trim().toLowerCase();
    return v == 'no' || v == 'false' || v == '0';
  }

  /// 盯一个 mpv 属性，它满足 [matches] 时往 [sink] 报一下。观察失败不影响播放：
  /// file-loaded 没了，「加载失败」还有超时兜底；seeking 没了，控制器会看位置有没有往前走。
  Future<void> _observe(
    String property,
    bool Function(String value) matches,
    StreamController<void> sink,
  ) async {
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.observeProperty(property, (String value) async {
          if (matches(value) && !sink.isClosed) {
            debugPrint('[player] 内核 $property @${_openClock.elapsedMilliseconds}ms');
            sink.add(null);
          }
        });
      }
    } catch (_) {}
  }

  /// 续播、拖进度时让解封装器直接跳到目标所在的分片。
  ///
  /// mpv 做精确 seek 时默认让解封装器先退 10 秒（hr-seek-demuxer-offset），防的是有的格式
  /// 跳不到目标之前的关键帧。这里的视频是 HLS，FFmpeg 的 HLS 解封装器本来就是「跳到目标所在
  /// 分片的开头、从分片的第一个关键帧开始给数据」，所以多退的 10 秒只会多下载（跨分片时整整
  /// 多下一个分片），再白白解码 10 秒画面。去掉之后续播和拖进度都快一截。
  Future<void> _tuneSeeking() async {
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('hr-seek-demuxer-offset', '0');
        debugPrint('[player] hr-seek-demuxer-offset='
            '${await platform.getProperty('hr-seek-demuxer-offset')}');
      }
    } catch (e) {
      debugPrint('[player] 设置 hr-seek-demuxer-offset 失败：$e');
    }
  }

  /// 音频输出：低延迟用 OpenSLES，否则 AudioTrack（与官方 App 的 `ao=audiotrack,opensles` 一致）。
  /// 桌面端没有这两个 AO，交给 mpv 自己选（wasapi），设了反而没声音。
  Future<void> _tuneAudio(bool lowLatency) async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        // 官方 App 用 `audiotrack,opensles`：优先 AudioTrack，设备不支持时自动回退。
        await platform.setProperty('ao', lowLatency ? 'opensles' : 'audiotrack,opensles');
        debugPrint('[player] ao=${await platform.getProperty('ao')}');
      }
    } catch (e) {
      debugPrint('[player] 设置 ao 失败：$e');
    }
  }

  /// 默认的 vo=gpu 显式走 Android 的 OpenGL ES，和官方 App 的
  /// `vo=gpu + gpu-context=android + opengl-es=yes` 保持一致。
  Future<void> _tuneAndroidGpu() async {
    if (_vo != 'gpu' || PlatformCaps.androidSdk == null) {
      return;
    }
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('gpu-context', 'android');
        await platform.setProperty('opengl-es', 'yes');
      }
    } catch (e) {
      debugPrint('[player] 设置 gpu-context 失败：$e');
    }
  }

  /// 关掉 mpv 自带的磁盘缓存。
  /// media_kit 初始化时固定 `cache-on-disk=yes`，但 Android 上没有给 `cache-dir`，
  /// mpv 建缓存文件会失败并每次开播写一条 error；网络缓存走内存 + media_proxy 的磁盘缓存即可。
  Future<void> _tuneDiskCache() async {
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('cache-on-disk', 'no');
      }
    } catch (e) {
      ErrorLog.instance.warn('player', '关闭 mpv 磁盘缓存失败', error: e);
    }
  }

  /// 打开 mpv 的着色器磁盘缓存：超分（尤其质量档 VL 大模型）首帧要现场编译 shader，
  /// 缓存到应用目录后，同一档位第二次起可复用、切档也更顺。缓存目录放应用支持目录下。
  /// mpv 0.41 认 `gpu-shader-cache` / `gpu-shader-cache-dir`；设失败只打日志，不影响播放。
  Future<void> _tuneShaderCache() async {
    try {
      final platform = player.platform;
      if (platform is! NativePlayer) {
        return;
      }
      final Directory base = await getApplicationSupportDirectory();
      final Directory dir = Directory('${base.path}/mpv-shader-cache');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      await platform.setProperty('gpu-shader-cache', 'yes');
      await platform.setProperty('gpu-shader-cache-dir', dir.path);
      debugPrint('[player] gpu-shader-cache=${await platform.getProperty('gpu-shader-cache')} dir=${await platform.getProperty('gpu-shader-cache-dir')}');
    } catch (e) {
      debugPrint('[player] 设置 shader cache 失败：$e');
    }
  }
}
