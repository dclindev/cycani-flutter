import 'package:cycani/data/models.dart';
import 'package:cycani/data/resume_store.dart';
import 'package:cycani/player/progress_recorder.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// 把每次写入记下来的续播记录仓库。
class _RecordingStore implements ResumeStore {
  _RecordingStore(this.log);

  final List<ResumePoint> log;

  @override
  Future<ResumePoint?> read(int videoId) async => null;

  @override
  Future<void> write(int videoId, ResumePoint point) async {
    log.add(point);
  }
}

void main() {
  final DateTime t0 = DateTime(2026, 12, 6, 20);

  ResumePoint point(int sectionId, int position, {int order = 1, bool finished = false, DateTime? at}) =>
      ResumePoint(
        sectionId: sectionId,
        order: order,
        position: position,
        finished: finished,
        updatedAt: at ?? t0,
      );

  group('resolveResume：决定从哪一集的哪一秒开始', () {
    final List<AnimeSection> sections = <AnimeSection>[
      section(101, '第01集', 1),
      section(102, '第02集', 2),
      section(103, '第03集', 3),
    ];

    test('什么记录都没有：从第一集开头播', () {
      expect(resolveResume(sections: sections), ResumePlan.fromBeginning);
    });

    test('只有本机记录：按它续播；进度太短就从头播', () {
      final ResumePlan plan = resolveResume(sections: sections, local: point(102, 300, order: 2));
      expect(plan.index, 1);
      expect(plan.start, const Duration(seconds: 300));

      final ResumePlan short = resolveResume(sections: sections, local: point(103, 2, order: 3));
      expect(short.index, 2);
      expect(short.start, Duration.zero);
    });

    test('服务端的记录明显更新：按它续播（在别的设备上接着看）', () {
      final ResumePlan plan = resolveResume(
        sections: sections,
        local: point(102, 90, order: 2, at: t0),
        hintSectionId: 103,
        hintProgressSeconds: 600,
        hintUpdatedAt: t0.add(const Duration(minutes: 12)),
      );
      expect(plan.index, 2);
      expect(plan.start, const Duration(seconds: 600));
    });

    test('差距很小的时候信本机（可能是时钟偏差或上报延迟）', () {
      // 退出去又进来的典型情况：详情页是进播放页之前拿的，带的续播点比本机记录旧一点点。
      final ResumePlan plan = resolveResume(
        sections: sections,
        local: point(102, 300, order: 2, at: t0),
        hintSectionId: 102,
        hintProgressSeconds: 290,
        hintUpdatedAt: t0.add(const Duration(seconds: 40)),
      );
      expect(plan.start, const Duration(seconds: 300));
    });

    test('服务端没给时间：有本机记录就信本机，没有才用它', () {
      final ResumePlan fromLocal = resolveResume(
        sections: sections,
        local: point(102, 300, order: 2, at: t0.subtract(const Duration(hours: 1))),
        hintSectionId: 103,
        hintProgressSeconds: 600,
      );
      expect(fromLocal.index, 1);
      expect(fromLocal.start, const Duration(seconds: 300));

      final ResumePlan fromServer = resolveResume(
        sections: sections,
        hintSectionId: 103,
        hintProgressSeconds: 600,
      );
      expect(fromServer.index, 2);
      expect(fromServer.start, const Duration(seconds: 600));
    });

    test('不看分集列表也能猜出要播哪一集（给提前取播放地址用）', () {
      expect(resumeSectionId(local: point(102, 300, order: 2)), 102);
      expect(resumeSectionId(hintSectionId: 103, hintProgressSeconds: 600), 103);
      expect(resumeSectionId(), isNull);
      // 两边都有：谁新听谁的
      expect(
        resumeSectionId(
          local: point(102, 300, order: 2, at: t0),
          hintSectionId: 103,
          hintUpdatedAt: t0.add(const Duration(hours: 1)),
        ),
        103,
      );
      expect(
        resumeSectionId(
          local: point(102, 300, order: 2, at: t0),
          hintSectionId: 103,
          hintUpdatedAt: t0.add(const Duration(minutes: 1)),
        ),
        102,
      );
      // 看完的那集也报它自己：正好是最后一集的话对（重播），否则分集列表会改到下一集，
      // 那一次提前取的地址就浪费了——这种时候少，不值得为它多写一套逻辑。
      expect(resumeSectionId(local: point(102, 1440, order: 2, finished: true)), 102);
    });

    test('看完的那集不再续播：从下一集开头播；已是最后一集就重播', () {
      final ResumePlan plan =
          resolveResume(sections: sections, local: point(102, 1440, order: 2, finished: true));
      expect(plan.index, 2);
      expect(plan.start, Duration.zero);

      final ResumePlan last =
          resolveResume(sections: sections, local: point(103, 1440, order: 3, finished: true));
      expect(last.index, 2);
      expect(last.start, Duration.zero);
    });

    test('换了线路、分集 id 全变：按序号对位', () {
      final List<AnimeSection> otherLine = <AnimeSection>[
        section(201, '第01集', 1),
        section(202, '第02集', 2),
        section(203, '第03集', 3),
      ];

      final ResumePlan byOrder = resolveResume(sections: otherLine, local: point(102, 300, order: 2));
      expect(byOrder.index, 1);
      expect(byOrder.start, const Duration(seconds: 300));

      // 本机的和服务端的都对不上：谁也定不了，从头播。
      final ResumePlan neither = resolveResume(
        sections: otherLine,
        local: point(999, 300, order: 0),
        hintSectionId: 999,
        hintProgressSeconds: 480,
        hintUpdatedAt: t0.add(const Duration(hours: 1)),
      );
      expect(neither, ResumePlan.fromBeginning);

      expect(resolveResume(sections: otherLine, local: point(999, 300, order: 9)), ResumePlan.fromBeginning);
    });

    test('本机记录的集和详情页给的集不是同一集时，不会拿 A 集的位置去播 B 集', () {
      // 旧实现：集数取详情页的、位置取本机的。现在是整条记录二选一。
      final ResumePlan plan = resolveResume(
        sections: sections,
        local: point(103, 600, order: 3, at: t0),
        hintSectionId: 101,
        hintProgressSeconds: 30,
        hintUpdatedAt: t0.subtract(const Duration(minutes: 5)),
      );
      expect(plan.index, 2);
      expect(plan.start, const Duration(seconds: 600));
    });
  });

  group('ProgressRecorder：落盘与上报', () {
    late DateTime now;
    late List<ResumePoint> written;
    late List<(ResumePoint, int)> reports;
    late ProgressRecorder recorder;

    setUp(() {
      now = t0;
      written = <ResumePoint>[];
      reports = <(ResumePoint, int)>[];
      recorder = ProgressRecorder(
        videoId: 3935,
        store: _RecordingStore(written),
        report: (ResumePoint point, int duration) async => reports.add((point, duration)),
        now: () => now,
      );
    });

    /// 播放推进一秒。
    void tick(int sectionId, int order, int seconds, {int total = 1440}) {
      now = now.add(const Duration(seconds: 1));
      recorder.update(
        sectionId: sectionId,
        order: order,
        position: Duration(seconds: seconds),
        duration: Duration(seconds: total),
      );
    }

    test('每秒更新，落盘 5 秒一次、上报 15 秒一次', () async {
      for (var seconds = 1; seconds <= 31; seconds++) {
        tick(102, 2, seconds);
      }
      await Future<void>.delayed(Duration.zero);

      expect(written.map((ResumePoint p) => p.position).toList(), <int>[1, 6, 11, 16, 21, 26, 31]);
      expect(reports.map(((ResumePoint, int) r) => r.$1.position).toList(), <int>[3, 18]);
      expect(reports.first.$2, 1440);
      expect(recorder.snapshot?.position, 31);
    });

    test('进度不足 3 秒不上报，但本机会记下「在看这一集」', () async {
      tick(103, 3, 2);
      await recorder.flush();
      expect(written.single.sectionId, 103);
      expect(written.single.position, 2);
      expect(reports, isEmpty);
    });

    test('切集时 flush 上报的是切换前那一集的位置', () async {
      tick(101, 1, 100);
      // 用户切到第 2 集：页面先 flush，再开始加载新一集。
      await recorder.flush();
      expect(reports.single.$1.sectionId, 101);
      expect(reports.single.$1.position, 100);

      // 新集还没播起来，不会有任何关于新集的记录。
      expect(written.where((ResumePoint p) => p.sectionId == 102), isEmpty);
    });

    test('看到结尾（离结束不到 5 秒）记成「已看完」', () async {
      tick(101, 1, 1436);
      await recorder.flush();
      expect(written.last.finished, isTrue);

      tick(102, 2, 1400);
      await recorder.flush();
      expect(written.last.finished, isFalse);
    });

    test('时长未知时什么都不记', () {
      recorder.update(sectionId: 101, order: 1, position: const Duration(seconds: 50), duration: Duration.zero);
      expect(recorder.snapshot, isNull);
    });
  });
}
