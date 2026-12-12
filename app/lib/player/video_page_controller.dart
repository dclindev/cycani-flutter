// 播放页的页面控制器，对应 Kazumi 的 VideoPageController。
// 管站点这一侧的事：分集列表、线路、取播放地址、续播判定、进度记录、追番、发弹幕。
// 进页面要快：拉分集和取播放地址同时发，续播点直接用详情页带过来的，不再单独拉观看历史。
// 「现在播哪一集」只有最后一次请求算数，晚到的响应靠 AsyncSession 作废。

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';
import '../data/resume_store.dart';
import '../services/error_log.dart';
import '../theme.dart';
import 'async_session.dart';
import 'playback_controller.dart';
import 'player_controller.dart';
import 'player_models.dart';
import 'progress_recorder.dart';

/// 视频直链请求头。站点不校验，带上只是为了和网页端保持一致。
const Map<String, String> kVideoHeaders = <String, String>{
  'Referer': 'https://www.cycani.org/',
  'Origin': 'https://www.cycani.org',
  'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
};

/// 一条弹幕最多几个字。
const int kMaxDanmakuLength = 60;

class VideoPageController extends ChangeNotifier {
  VideoPageController({
    required this.detail,
    required this.api,
    required this.settings,
    required this.player,
    this._source,
    this._hintSectionId,
    this._hintProgressSeconds,
    this._hintUpdatedAt,
    ResumeStore? resumeStore,
    ProgressRecorder? recorder,
  }) {
    _resumeStore = resumeStore ?? const PrefsResumeStore();
    _recorder = recorder ??
        ProgressRecorder(videoId: detail.base.id, store: _resumeStore, report: _reportProgress);
    player.onTick = _onPlayerTick;
    player.onCompleted = _onPlayerCompleted;
    player.onPaused = _recorder.flush;
    player.onSeekCompleted = _recorder.flush;
  }

  final AnimeDetail detail;
  final CycApi api;
  final AppSettings settings;

  /// 播放器本体。页面只负责告诉它「打开哪个地址」。
  final PlayerController player;

  /// 给用户看的一条短提示（SnackBar / toast），由页面接走。
  void Function(String message)? onToast;

  late final ResumeStore _resumeStore;
  late final ProgressRecorder _recorder;

  /// 详情页给的续播点，也就是服务端的观看记录：哪一集、看到几秒、什么时候看的。
  final int? _hintSectionId;
  final int? _hintProgressSeconds;
  final DateTime? _hintUpdatedAt;

  /// 出画面后隔几秒打一行流信息，见 [_logStartup]。
  Timer? _streamLogTimer;

  final AsyncSessionOwner _sessions = AsyncSessionOwner();
  final AsyncSessionOwner _danmakuSessions = AsyncSessionOwner();

  PlaySource? _source;
  List<AnimeSection> _sections = const <AnimeSection>[];
  int _selectedIndex = 0;
  int? _playingIndex;
  bool _loading = true;
  bool _needLogin = false;
  String? _errorMessage;
  bool _favorited = false;
  bool _disposed = false;
  bool _syncFailed = false;

  /// 当前的播放线路。
  PlaySource? get source => _source;

  /// 该线路下的全部分集。
  List<AnimeSection> get sections => _sections;

  /// 用户选中的那一集。加载期间它就是「正在加载的那一集」。
  int get selectedIndex => _selectedIndex;

  /// 真正播起来的那一集；解析地址或加载中为 null。
  int? get playingIndex => _playingIndex;

  AnimeSection? get selectedSection =>
      _selectedIndex < _sections.length ? _sections[_selectedIndex] : null;

  bool get loading => _loading;

  /// 非空表示这一集打不开，播放器区域应当显示错误面板。
  String? get errorMessage => _errorMessage;

  /// 错误原因是没登录，错误面板应给「去登录」而不是「重试」。
  bool get needLogin => _needLogin;

  bool get favorited => _favorited;

  bool get hasNextEpisode => _selectedIndex + 1 < _sections.length;

  /// 网页版的播放地址。
  String get webUrl {
    final AnimeSection? section = selectedSection;
    return '${CycApi.origin}/anime/${detail.base.id}/play/${section?.id ?? 0}';
  }

  /// 进入页面后的第一次加载：拉分集的同时先把播放地址取了 → 决定起播点 → 打开。
  Future<void> load() async {
    final AsyncSession session = _sessions.begin();
    final Stopwatch clock = Stopwatch()..start();
    _beginLoading();
    try {
      final PlaySource? source = _source ?? (detail.sources.isNotEmpty ? detail.sources.first : null);
      if (source == null) {
        throw const ApiException('没有可用的播放线路', code: 404, status: 404);
      }
      _source = source;

      // 要播哪一集不看分集列表也能猜出个八九不离十：有续播记录就是那一集，没有就是第一集。
      // 猜着先把播放地址取了，和拉分集同时进行；猜错了下面按分集列表再取一次，只是慢一点。
      final ResumePoint? local = await _readLocalPoint();
      if (session.isStale) {
        return;
      }
      final int? guessed = resumeSectionId(
            local: local,
            hintSectionId: _hintSectionId,
            hintProgressSeconds: _hintProgressSeconds,
            hintUpdatedAt: _hintUpdatedAt,
          ) ??
          (detail.sections.isNotEmpty ? detail.sections.first.id : null);
      final Future<PlayInfo?> prefetched =
          guessed == null ? Future<PlayInfo?>.value() : _fetchPlayUrl(guessed);

      final List<AnimeSection> sections = await api.allSections(detail.base.id, source.code);
      if (session.isStale) {
        return;
      }
      if (sections.isEmpty) {
        throw const ApiException('这条线路下没有可播放的分集', code: 404, status: 404);
      }
      _sections = sections;
      final int sectionsMs = clock.elapsedMilliseconds;
      final ResumePlan plan = resolveResume(
        sections: sections,
        local: local,
        hintSectionId: _hintSectionId,
        hintProgressSeconds: _hintProgressSeconds,
        hintUpdatedAt: _hintUpdatedAt,
      );
      if (session.isStale) {
        return;
      }

      PlayInfo? info;
      final bool guessedRight = sections[plan.index].id == guessed;
      if (guessedRight) {
        info = await prefetched;
        if (session.isStale) {
          return;
        }
      }
      await _open(plan.index, start: plan.start, session: session, info: info);
      if (session.isStale) {
        return;
      }
      _logStartup(
        clock: clock,
        sectionsMs: sectionsMs,
        reusedPrefetch: guessedRight && info != null,
        plan: plan,
      );
    } on ApiException catch (e) {
      if (session.isStale) {
        return;
      }
      _fail(e);
    } catch (e) {
      if (session.isStale) {
        return;
      }
      _fail(null, fallback: '加载失败：$e');
    }
  }

  Future<ResumePoint?> _readLocalPoint() async {
    try {
      return await _resumeStore.read(detail.base.id);
    } catch (_) {
      return null;
    }
  }

  /// 提前取播放地址。失败不抛，返回 null，由调用方按正常流程再取一次。
  Future<PlayInfo?> _fetchPlayUrl(int sectionId) async {
    try {
      return await api.playUrl(sectionId);
    } catch (_) {
      return null;
    }
  }

  /// 打一行「进播放页到出画面」的耗时，接口和内核各占多少。排查进页面慢就看这行。
  void _logStartup({
    required Stopwatch clock,
    required int sectionsMs,
    required bool reusedPrefetch,
    required ResumePlan plan,
  }) {
    final PlayerPlaybackController playback = player.playback;
    unawaited(playback.firstOutput.then((void _) {
      if (_disposed) {
        return;
      }
      final int untilOutput = clock.elapsedMilliseconds;
      final int loaded = playback.openToLoaded?.inMilliseconds ?? -1;
      final int output = playback.openToOutput?.inMilliseconds ?? -1;
      debugPrint(
        '[player] 进入到出画面 $untilOutput ms'
        '｜接口 ${untilOutput - output}（分集 $sectionsMs，播放地址${reusedPrefetch ? '和分集并行取好' : '串行取'}）'
        '｜内核：打开→加载 $loaded，加载→上屏 ${output - loaded}'
        '｜${plan.start > Duration.zero ? '从 ${plan.start.inSeconds}s 续播' : '从头播'}',
      );
      _streamLogTimer?.cancel();
      _streamLogTimer = Timer(const Duration(seconds: 3), () => unawaited(_logStream()));
    }));
  }

  /// 码率、下载速度要播一会儿才有意义，所以出画面后隔几秒再打。
  Future<void> _logStream() async {
    final Map<String, String> info = await player.playback.engine.describeStream();
    if (_disposed) {
      return;
    }
    final String bitrate = _perSecond(info['video-bitrate']);
    final String speed = _perSecond(info['cache-speed']);
    debugPrint(
      '[player] 流信息：${info['video-codec']} ${info['width']}x${info['height']} '
      '@${info['container-fps']}fps，硬解 ${info['hwdec-current']}，'
      'vo ${info['current-vo']}，'
      '码率 ${bitrate}kbps，下载 ${speed}KB/s',
    );
  }

  /// 把「每秒多少」的原始值变成好读的整数（bit/s → kbps，byte/s → KB/s）。
  static String _perSecond(String? raw) {
    final double? value = double.tryParse(raw ?? '');
    return value == null ? '?' : '${(value / 1000).round()}';
  }

  /// 切到某一集。正在加载时连点，只有最后点的那集会播。
  Future<void> changeEpisode(int index) async {
    if (index < 0 || index >= _sections.length) {
      return;
    }
    final bool sameEpisodeLoading = index == _selectedIndex && _errorMessage == null && _loading;
    final bool sameEpisodePlaying = index == _playingIndex;
    if (sameEpisodeLoading || sameEpisodePlaying) {
      return;
    }
    await _open(index);
  }

  /// 错误面板上的「重试」。
  Future<void> retry() async {
    if (_sections.isEmpty) {
      await load();
    } else {
      await _open(_selectedIndex);
    }
  }

  /// 换线路。对齐到同一集、同一位置接着播。
  Future<void> switchSource(String code) async {
    PlaySource? target;
    for (final PlaySource candidate in detail.sources) {
      if (candidate.code == code) {
        target = candidate;
      }
    }
    if (target == null || target.code == _source?.code) {
      return;
    }
    final int keepOrder = selectedSection?.order ?? 1;
    final Duration keepPosition =
        player.playback.currentPosition > const Duration(seconds: kMinResumeSeconds)
            ? player.playback.currentPosition
            : Duration.zero;

    final AsyncSession session = _sessions.begin();
    _source = target;
    _sections = const <AnimeSection>[];
    _beginLoading();
    try {
      final List<AnimeSection> sections = await api.allSections(detail.base.id, target.code);
      if (session.isStale) {
        return;
      }
      if (sections.isEmpty) {
        throw const ApiException('这条线路下没有可播放的分集', code: 404, status: 404);
      }
      _sections = sections;
      int index = sections.indexWhere((AnimeSection s) => s.order == keepOrder);
      if (index < 0) {
        index = 0;
      }
      await _open(index, start: keepPosition, session: session);
    } on ApiException catch (e) {
      if (session.isStale) {
        return;
      }
      _fail(e);
    } catch (e) {
      if (session.isStale) {
        return;
      }
      _fail(null, fallback: '加载失败：$e');
    }
  }

  /// 打开某一集。[info] 是已经取好的播放地址，不传就现取。
  Future<void> _open(
    int index, {
    Duration start = Duration.zero,
    AsyncSession? session,
    PlayInfo? info,
  }) async {
    final AsyncSession active = session ?? _sessions.begin();
    // 上一集的进度先记下来再换集。快照在调用那一刻就取好，不会串到新的一集上。
    unawaited(_recorder.flush());
    _danmakuSessions.cancel();
    player.danmaku.beginLoad();
    // 上一集立刻停掉：取地址这段时间不能还在播它的画面和声音。
    // 但要等它停完再 open 新地址，否则 stop 和 open 会在 mpv 里交错落地。
    final Future<void> stopping = player.stopForSwitch();

    _selectedIndex = index;
    _playingIndex = null;
    _beginLoading();

    final AnimeSection section = _sections[index];
    try {
      final PlayInfo play = info ?? await api.playUrl(section.id);
      if (active.isStale) {
        return;
      }
      // 正常情况取地址比 stop 慢，这里 await 基本不增加延迟。
      await stopping;
      if (active.isStale) {
        return;
      }
      final bool opened = await player.init(PlaybackInitParams(
        url: play.url,
        title: detail.base.title,
        episodeTitle: section.title,
        start: start,
        httpHeaders: kVideoHeaders,
      ));
      if (active.isStale || !opened) {
        return;
      }
      _playingIndex = index;
      _loading = false;
      _notify();
      unawaited(_loadDanmaku(section, active));
    } on ApiException catch (e) {
      if (active.isStale) {
        return;
      }
      _fail(e);
    } catch (e) {
      if (active.isStale) {
        return;
      }
      _fail(null, fallback: '播放失败：$e');
    }
  }

  Future<void> _loadDanmaku(AnimeSection section, AsyncSession session) async {
    final AsyncSession danmakuSession = _danmakuSessions.begin();
    try {
      final List<DanmakuItem> items = await api.danmaku(section.id);
      if (session.isStale || danmakuSession.isStale) {
        return;
      }
      player.danmaku.apply(items, enabled: settings.danmakuOn);
    } catch (_) {
      if (session.isStale || danmakuSession.isStale) {
        return;
      }
      player.danmaku.finishLoad(disable: true);
    }
  }

  void _onPlayerTick(Duration position, Duration duration) {
    final int? index = _playingIndex;
    if (index == null || index >= _sections.length) {
      return;
    }
    final AnimeSection section = _sections[index];
    _recorder.update(
      sectionId: section.id,
      order: section.order,
      position: position,
      duration: duration,
    );
  }

  Future<void> _onPlayerCompleted() async {
    unawaited(_recorder.flush());
    // 上次是从离结尾很近的地方续播的：这集其实没看完，播完从头再来，不连播。
    if (player.playback.resumedNearEnd) {
      await player.playback.restartFromBeginning();
      return;
    }
    if (!settings.autoNext || !hasNextEpisode) {
      return;
    }
    final int next = _selectedIndex + 1;
    onToast?.call('正在加载 ${_sections[next].title}');
    await _open(next);
  }

  Future<void> _reportProgress(ResumePoint point, int durationSeconds) async {
    try {
      await api.reportProgress(
        sectionId: point.sectionId,
        progressSeconds: point.position,
        durationSeconds: durationSeconds,
      );
      // 上报成功后让历史页的缓存失效，回去就能看到这条记录。
      CatalogCache.instance.invalidate('user.histories');
    } on ApiException catch (e) {
      // 只提示一次，免得断网时一直弹。
      if (!_syncFailed) {
        _syncFailed = true;
        onToast?.call('进度同步失败：${e.message}');
      }
    }
  }

  /// 初始的追番状态。
  Future<void> loadFavorite() async {
    try {
      _favorited = await api.isFavorite(detail.base.id);
      _notify();
    } on ApiException {
      // 拿不到就不显示为已追，不影响播放。
    }
  }

  /// 追番 / 取消追番。先改界面，失败了再改回去。
  Future<void> toggleFavorite() async {
    final bool next = !_favorited;
    _favorited = next;
    _notify();
    try {
      if (next) {
        await api.setFavorite(detail.base.id);
      } else {
        await api.removeFavorite(detail.base.id);
      }
      CatalogCache.instance.invalidate('user.favorites');
    } on ApiException catch (e) {
      if (_disposed) {
        return;
      }
      _favorited = !next;
      _notify();
      onToast?.call(e.unauthorized ? '登录后才能追番' : '操作失败：${e.message}');
    }
  }

  /// 发一条弹幕。成功后立刻上屏，返回是否发送成功。
  Future<bool> sendDanmaku(String content) async {
    final int? index = _playingIndex;
    final String text = content.trim();
    if (index == null || index >= _sections.length || text.isEmpty) {
      return false;
    }
    final AnimeSection section = _sections[index];
    try {
      await api.sendDanmaku(
        sectionId: section.id,
        content: text,
        timePoint: player.playback.currentPosition.inMilliseconds / 1000,
      );
    } on ApiException catch (e) {
      onToast?.call(e.unauthorized ? '登录后才能发送弹幕' : '弹幕发送失败：${e.message}');
      return false;
    }
    player.danmaku.addLocal(text);
    return true;
  }

  void _beginLoading() {
    _loading = true;
    _needLogin = false;
    _errorMessage = null;
    _notify();
  }

  void _fail(ApiException? error, {String? fallback}) {
    _loading = false;
    _needLogin = error?.unauthorized ?? false;
    _errorMessage = error?.message ?? fallback ?? '播放失败，请重试';
    ErrorLog.instance.error('player', _errorMessage ?? '播放失败，请重试', error: error);
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sessions.close();
    _danmakuSessions.close();
    player.onTick = null;
    player.onCompleted = null;
    player.onPaused = null;
    player.onSeekCompleted = null;
    onToast = null;
    _streamLogTimer?.cancel();
    unawaited(_recorder.flush());
    super.dispose();
  }
}
