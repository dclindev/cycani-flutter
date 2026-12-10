// 进度记录与续播判定。
//
// 「上次看到哪」有两个来源：本机的续播记录、详情页给的续播点（也就是服务端的观看记录），
// 两者都带时间戳，取更新的那个。本机记录每次播放都会写，所以同一台设备上永远是它最新；换了设备就是服务端更新。
// 进播放页不再单独拉观看历史：详情页已经带了服务端的续播点，少一次请求。
//
// 进度每秒更新一次，但落盘和上报都做了节流；暂停、拖动、切集、退出时立刻 flush。
// 每次落盘、上报用的都是「当时那一刻」的快照，所以不会把 A 集的位置记到 B 集头上。

import 'dart:async';
import 'dart:math' as math;

import '../data/models.dart';
import 'async_session.dart';
import '../data/resume_store.dart';

/// 进度不足这个秒数就不据此续播，从头播。
const int kMinResumeSeconds = 5;

/// 离结尾不足这个秒数就当这一集看完了。
const int kFinishThresholdSeconds = 5;

/// 进度不足这个秒数不上报服务端，避免把「点开就退」也记成观看历史。
const int kMinReportSeconds = 3;

/// 本机和服务端的时钟可能有小偏差，差距在这个范围内信本机的记录。
const Duration kClockSkewTolerance = Duration(minutes: 2);

/// 开播前定下的起播点。
class ResumePlan {
  const ResumePlan({required this.index, required this.start});

  /// 分集列表里的下标。
  final int index;
  final Duration start;

  static const ResumePlan fromBeginning = ResumePlan(index: 0, start: Duration.zero);
}

/// 详情页给的续播点，也就是服务端的观看记录。
/// 站点没给 [updatedAt] 时按「拿到详情页那一刻」算；这种记录和本机记录比先后时不算数，见 [newestPoint]。
ResumePoint? hintPoint({
  required int? sectionId,
  int? progressSeconds,
  DateTime? updatedAt,
  DateTime? now,
}) {
  if (sectionId == null || sectionId <= 0) {
    return null;
  }
  return ResumePoint(
    sectionId: sectionId,
    order: 0,
    position: progressSeconds ?? 0,
    updatedAt: updatedAt ?? now ?? DateTime.now(),
  );
}

/// 本机和服务端两条记录里该续播的那条。
/// 服务端明显更新才用它，差距太小时可能只是时钟偏差或上报延迟。
///
/// [serverDated] 为 false 表示服务端那条没带时间、说不清谁先谁后：
/// 这时有本机记录就信本机的（这台设备上最后看的一定是它），没有才用服务端的。
ResumePoint? newestPoint(ResumePoint? local, ResumePoint? server, {bool serverDated = true}) {
  if (local == null) {
    return server;
  }
  if (server == null) {
    return local;
  }
  final bool serverNewer =
      serverDated && server.updatedAt.isAfter(local.updatedAt.add(kClockSkewTolerance));
  return serverNewer ? server : local;
}

/// 不看分集列表，猜一下要播的是哪一集（给「提前取播放地址」用）。一条记录都没有时返回 null。
int? resumeSectionId({
  ResumePoint? local,
  int? hintSectionId,
  int? hintProgressSeconds,
  DateTime? hintUpdatedAt,
  DateTime? now,
}) =>
    newestPoint(
      local,
      hintPoint(
        sectionId: hintSectionId,
        progressSeconds: hintProgressSeconds,
        updatedAt: hintUpdatedAt,
        now: now,
      ),
      serverDated: hintUpdatedAt != null,
    )?.sectionId;

/// 决定从哪一集的哪一秒开始。
///
/// [local] 是本机续播记录，[hint*] 是详情页给的续播点（服务端记录），两者取更新的那条。
ResumePlan resolveResume({
  required List<AnimeSection> sections,
  ResumePoint? local,
  int? hintSectionId,
  int? hintProgressSeconds,
  DateTime? hintUpdatedAt,
  DateTime? now,
}) {
  if (sections.isEmpty) {
    return ResumePlan.fromBeginning;
  }
  final ResumePoint? newest = newestPoint(
    local,
    hintPoint(
      sectionId: hintSectionId,
      progressSeconds: hintProgressSeconds,
      updatedAt: hintUpdatedAt,
      now: now,
    ),
    serverDated: hintUpdatedAt != null,
  );
  final ResumePlan? fromRecord = newest == null ? null : _planFromRecord(sections, newest);
  return fromRecord ?? ResumePlan.fromBeginning;
}

ResumePlan? _planFromRecord(List<AnimeSection> sections, ResumePoint point) {
  int index = sections.indexWhere((AnimeSection s) => s.id == point.sectionId);
  if (index < 0 && point.order > 0) {
    index = sections.indexWhere((AnimeSection s) => s.order == point.order);
  }
  if (index < 0) {
    return null;
  }
  if (point.finished) {
    // 看完的那集不再续播：有下一集就从下一集开头播，没有就重播这一集。
    return ResumePlan(index: math.min(index + 1, sections.length - 1), start: Duration.zero);
  }
  // 进度太短（点开就退了）：记着在看这一集，但从这一集开头播。
  final int seconds = point.position;
  return ResumePlan(
    index: index,
    start: Duration(seconds: seconds < kMinResumeSeconds ? 0 : seconds),
  );
}

/// 把播放进度写到本机，并按节流上报服务端。
class ProgressRecorder {
  ProgressRecorder({
    required this.videoId,
    required this._store,
    required this._report,
    this.localInterval = const Duration(seconds: 5),
    this.remoteInterval = const Duration(seconds: 15),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final int videoId;
  final ResumeStore _store;

  /// 把一条进度上报服务端。实现里自己处理失败，不抛异常。
  final Future<void> Function(ResumePoint point, int durationSeconds) _report;
  final Duration localInterval;
  final Duration remoteInterval;
  final DateTime Function() _now;
  final AsyncSerialQueue _queue = AsyncSerialQueue();

  ResumePoint? _snapshot;
  int _durationSeconds = 0;
  DateTime? _lastLocalWrite;
  DateTime? _lastRemoteReport;

  /// 上次落盘 / 上报之后进度又变了。没变的话 flush 什么都不做。
  bool _localDirty = false;
  bool _remoteDirty = false;

  /// 最近一次记下的进度；还没开始播放时为 null。
  ResumePoint? get snapshot => _snapshot;

  /// 播放中每秒调用一次。
  void update({
    required int sectionId,
    required int order,
    required Duration position,
    required Duration duration,
  }) {
    final int seconds = position.inSeconds;
    final int total = duration.inSeconds;
    if (total <= 0) {
      return;
    }
    // 位置没变（暂停、停在片尾）就不用重复记。
    final ResumePoint? last = _snapshot;
    if (last != null &&
        last.sectionId == sectionId &&
        last.order == order &&
        last.position == seconds &&
        _durationSeconds == total) {
      return;
    }
    _durationSeconds = total;
    _snapshot = ResumePoint(
      sectionId: sectionId,
      order: order,
      position: seconds,
      finished: seconds >= total - kFinishThresholdSeconds,
      updatedAt: _now(),
    );
    _localDirty = true;
    _remoteDirty = true;
    final DateTime now = _now();
    final DateTime? lastLocal = _lastLocalWrite;
    final DateTime? lastRemote = _lastRemoteReport;
    if (lastLocal == null || now.difference(lastLocal) >= localInterval) {
      unawaited(writeLocal());
    }
    if (seconds >= kMinReportSeconds &&
        (lastRemote == null || now.difference(lastRemote) >= remoteInterval)) {
      unawaited(reportRemote());
    }
  }

  /// 立刻落盘并上报。暂停、拖动、切集、退出时调用。
  Future<void> flush() async {
    await writeLocal();
    await reportRemote();
  }

  Future<void> writeLocal() async {
    final ResumePoint? point = _snapshot;
    if (point == null || !_localDirty) {
      return;
    }
    _localDirty = false;
    _lastLocalWrite = _now();
    try {
      await _store.write(videoId, point);
    } catch (_) {
      _localDirty = true;
    }
  }

  Future<void> reportRemote() async {
    final ResumePoint? point = _snapshot;
    if (point == null || point.position < kMinReportSeconds || !_remoteDirty) {
      return;
    }
    _remoteDirty = false;
    _lastRemoteReport = _now();
    final int duration = _durationSeconds;
    // 请求排队串行发出，服务端收到的先后顺序和这里提交的顺序一致。
    await _queue.run(() async {
      try {
        await _report(point, duration);
      } catch (_) {}
    });
  }
}
