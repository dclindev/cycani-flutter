import 'dart:async';

import 'package:cycani/data/api.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/data/resume_store.dart';
import 'package:cycani/player/player_controller.dart';
import 'package:cycani/player/video_enhance.dart';
import 'package:cycani/player/video_page_controller.dart';
import 'package:cycani/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  late FakePlaybackEngine engine;
  late FakeApi api;
  late AppSettings settings;
  late MemoryResumeStore store;
  late PlayerController player;
  late bool closed;

  setUp(() {
    engine = FakePlaybackEngine();
    api = FakeApi()
      ..sections = <AnimeSection>[
        section(101, '第01集', 1),
        section(102, '第02集', 2),
        section(103, '第03集', 3),
      ];
    settings = AppSettings();
    store = MemoryResumeStore();
    closed = false;
  });

  tearDown(() {
    // 断言中途失败时的兜底
    if (!closed) {
      engine.dispose();
    }
  });

  VideoPageController createPage({
    int? hintSectionId,
    int? hintProgressSeconds,
    DateTime? hintUpdatedAt,
    bool withBackupLine = false,
  }) {
    // 播放器要在测试体里创建：它每秒一次的定时器得归测试框架的假时钟管，
    // setUp 里建出来的是真定时器，pump 推不动它。
    player = PlayerController(
      settings: settings,
      engine: engine,
      systemVolume: FakeSystemVolume(),
      brightness: FakeBrightness(),
    );
    return VideoPageController(
      detail: testDetail(withBackupLine: withBackupLine),
      api: api,
      settings: settings,
      player: player,
      hintSectionId: hintSectionId,
      hintProgressSeconds: hintProgressSeconds,
      hintUpdatedAt: hintUpdatedAt,
      resumeStore: store,
    );
  }

  /// 播放器有每秒一次的定时器，测试体结束前必须收掉：
  /// 测试框架在 tearDown 之前就检查「还有没有没完成的 Timer」。
  void close(VideoPageController page) {
    page.dispose();
    // 内核由 PlayerController 负责释放，这里不单独 engine.dispose()，交给下面的用例去验。
    player.dispose();
    closed = true;
  }

  test('离开播放页时内核跟着释放，不会每进一次页面就漏一个 mpv 实例', () async {
    final VideoPageController page = createPage();
    await page.load();
    expect(engine.disposed, isFalse);
    close(page);
    await Future<void>.delayed(Duration.zero);
    expect(engine.disposed, isTrue);
  });

  testWidgets('进入页面：拉分集，按详情页给的续播点起播', (WidgetTester tester) async {
    final VideoPageController page = createPage(hintSectionId: 102, hintProgressSeconds: 300);

    await page.load();
    await tester.pump();

    expect(page.sections.length, 3);
    expect(page.source?.title, '主线');
    expect(api.playUrlRequests, <int>[102]);
    expect(engine.opened, <String>['https://video.example/102.m3u8']);
    expect(engine.starts, <Duration>[const Duration(seconds: 300)]);
    expect(page.selectedIndex, 1);
    expect(page.playingIndex, 1);
    expect(page.loading, isFalse);
    expect(page.errorMessage, isNull);
    // 续播点用的是详情页带过来的，进页面不再单独拉观看历史
    expect(api.historiesRequests, 0);
    close(page);
  });

  testWidgets('取播放地址和拉分集同时发：不等分集回来就开始取，猜中了只请求一次', (WidgetTester tester) async {
    final Completer<void> gate = Completer<void>();
    api.sectionsGate = gate;
    final VideoPageController page = createPage();

    final Future<void> loading = page.load();
    await tester.pump();
    // 分集还没回来，播放地址已经在取了：没有续播记录，猜的是第一集
    expect(api.playUrlRequests, <int>[101]);
    expect(page.loading, isTrue);

    gate.complete();
    await loading;
    expect(api.playUrlRequests, <int>[101], reason: '猜中了就不该再取一次');
    expect(engine.opened, <String>['https://video.example/101.m3u8']);
    expect(page.playingIndex, 0);
    close(page);
  });

  testWidgets('续播记录对不上分集 id：提前取的地址作废，按分集列表对位后再取', (WidgetTester tester) async {
    // 这条记录是在别的线路上记的，分集 id 不同，只能按序号对到第 2 集
    store.points[3935] = ResumePoint(
      sectionId: 9555,
      order: 2,
      position: 300,
      updatedAt: DateTime(2026, 12, 6, 20),
    );
    final VideoPageController page = createPage();

    await page.load();
    await tester.pump();

    expect(api.playUrlRequests, <int>[9555, 102]);
    expect(engine.opened, <String>['https://video.example/102.m3u8']);
    expect(engine.starts, <Duration>[const Duration(seconds: 300)]);
    expect(page.errorMessage, isNull);
    close(page);
  });

  testWidgets('提前取地址失败：按原流程再取一次，照样能播', (WidgetTester tester) async {
    api.failNextPlayUrl = const ApiException('网络抖动', code: 500, status: 500);
    final VideoPageController page = createPage(hintSectionId: 102, hintProgressSeconds: 300);

    await page.load();
    await tester.pump();

    expect(api.playUrlRequests, <int>[102, 102]);
    expect(page.playingIndex, 1);
    expect(page.errorMessage, isNull);
    close(page);
  });

  testWidgets('连点切集：只有最后点的那集会播，晚到的地址直接作废', (WidgetTester tester) async {
    final VideoPageController page = createPage();
    await page.load();
    await tester.pump();
    engine.loadNormally();

    // 点第 2 集，但取地址很慢
    final Completer<void> gate = Completer<void>();
    api.playUrlGate = gate;
    final Future<void> slow = page.changeEpisode(1);
    expect(page.loading, isTrue);
    expect(page.selectedIndex, 1);

    // 紧接着点第 3 集，马上拿到地址
    await page.changeEpisode(2);
    expect(engine.opened.last, 'https://video.example/103.m3u8');
    expect(page.playingIndex, 2);

    // 第 2 集的地址这时候才回来：不能再把它打开
    gate.complete();
    await slow;
    await tester.pump();
    expect(engine.opened.length, 2);
    expect(page.playingIndex, 2);
    expect(page.selectedIndex, 2);
    close(page);
  });

  testWidgets('换集时上一集立刻停掉，不会一边显示加载一边还在播上一集', (WidgetTester tester) async {
    final VideoPageController page = createPage();
    await page.load();
    engine.loadNormally();
    expect(player.playback.playing, isTrue);

    final Completer<void> gate = Completer<void>();
    api.playUrlGate = gate;
    final Future<void> switching = page.changeEpisode(1);
    await tester.pump();
    expect(player.playback.loading, isTrue);
    expect(player.playback.playing, isFalse);

    gate.complete();
    await switching;
    close(page);
  });

  testWidgets('没登录：提示去登录，登录后重试能播', (WidgetTester tester) async {
    api.failPlayUrl = const ApiException('请先登录后再继续操作。', code: 401, status: 401);
    final VideoPageController page = createPage();

    await page.load();
    await tester.pump();
    expect(page.loading, isFalse);
    expect(page.needLogin, isTrue);
    expect(page.errorMessage, contains('登录'));
    expect(engine.opened, isEmpty);
    api.failPlayUrl = null;

    await page.retry();
    await tester.pump();
    expect(page.errorMessage, isNull);
    expect(page.needLogin, isFalse);
    expect(page.playingIndex, 0);
    close(page);
  });

  testWidgets('播到片尾自动连播下一集', (WidgetTester tester) async {
    final VideoPageController page = createPage();
    await page.load();
    engine.loadNormally();

    engine.emitCompleted(true);
    await tester.pump(const Duration(seconds: 1));

    expect(engine.opened.length, 2);
    expect(engine.opened.last, 'https://video.example/102.m3u8');
    expect(page.selectedIndex, 1);
    close(page);
  });

  testWidgets('从结尾附近续播的那集播完：从头重播，不连播', (WidgetTester tester) async {
    final VideoPageController page = createPage(hintSectionId: 101, hintProgressSeconds: 1438);
    await page.load();
    engine.loadNormally();

    engine.emitCompleted(true);
    await tester.pump(const Duration(seconds: 1));

    expect(engine.opened.length, 1);
    expect(engine.seeks, <Duration>[Duration.zero]);
    expect(engine.playCalls, 1);
    expect(page.selectedIndex, 0);
    close(page);
  });

  testWidgets('最后一集播完就停在片尾', (WidgetTester tester) async {
    final VideoPageController page = createPage(hintSectionId: 103, hintProgressSeconds: 300);
    await page.load();
    engine.loadNormally();

    engine.emitCompleted(true);
    await tester.pump(const Duration(seconds: 1));

    expect(engine.opened.length, 1);
    close(page);
  });

  testWidgets('切集时不会把上一集的位置记到新集头上', (WidgetTester tester) async {
    final VideoPageController page = createPage();
    await page.load();
    engine.loadNormally();
    engine.emitPosition(const Duration(seconds: 100));
    await tester.pump(const Duration(seconds: 1));

    // 切到第 2 集，取地址卡了 20 秒
    final Completer<void> gate = Completer<void>();
    api.playUrlGate = gate;
    final Future<void> switching = page.changeEpisode(1);
    await tester.pump(const Duration(seconds: 20));
    gate.complete();
    await switching;
    await tester.pump(const Duration(seconds: 5));

    expect(api.reports, isNotEmpty);
    for (final (int sectionId, int progress, int duration) in api.reports) {
      expect(sectionId, 101, reason: '这段时间只应该有第 1 集的上报');
      expect(progress, 100);
      expect(duration, 1440);
    }
    expect(store.points[3935]?.sectionId, 101);
    expect(store.points[3935]?.position, 100);
    close(page);
  });

  testWidgets('进入播放页按设置应用超分档位，切换后立刻作用到内核', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final VideoPageController page = createPage();
    await page.load();
    await tester.pump();
    expect(engine.superResolutions.last, SuperResolutionMode.off);

    await player.setSuperResolution(SuperResolutionMode.efficiency);
    expect(engine.superResolutions.last, SuperResolutionMode.efficiency);
    close(page);
  });

  test('同一集正在播或正在加载时，再点它没有反应', () async {
    final VideoPageController page = createPage();
    await page.load();
    await page.changeEpisode(0);
    expect(api.playUrlRequests, <int>[101]);
    close(page);
  });

  testWidgets('换线路：对齐到同一集的同一位置接着播', (WidgetTester tester) async {
    api.sections = <AnimeSection>[section(201, '第01集', 1), section(202, '第02集', 2)];
    final VideoPageController page = createPage(withBackupLine: true);
    await page.load();
    engine.loadNormally();
    engine.emitPosition(const Duration(seconds: 300));
    await tester.pump();

    await page.switchSource('backup');
    await tester.pump();
    expect(engine.opened.last, 'https://video.example/201.m3u8');
    expect(engine.starts.last, const Duration(seconds: 300));
    expect(page.sections.length, 2);
    close(page);
  });
}
