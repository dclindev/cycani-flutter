// 播放器舞台的交互测试：面板显隐、自动收起、锁定、横滑快进、纵滑调亮度 / 音量。
// 内核用假实现，画面位置放一张示意图。

import 'package:cycani/data/models.dart';
import 'package:cycani/kazumi/player_progress_bar.dart';
import 'package:cycani/pages/player_page.dart';
import 'package:cycani/player/player_controller.dart';
import 'package:cycani/player/player_item.dart';
import 'package:cycani/player/player_item_panel.dart';
import 'package:cycani/player/player_models.dart';
import 'package:cycani/player/sleep_timer.dart';
import 'package:cycani/player/video_page_controller.dart';
import 'package:cycani/theme.dart';
import 'package:cycani/widgets/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// 代替视频画面的示意图：一个带文字的渐变块。
class FakeFrame extends StatelessWidget {
  const FakeFrame({super.key});

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF5B3A6E), Color(0xFF1F2F5E), Color(0xFF3E7C6A)],
        ),
      ),
      child: Center(
        child: Text(
          'VIDEO',
          style: TextStyle(
            color: Colors.white54,
            fontSize: 48,
            fontWeight: FontWeight.w700,
            letterSpacing: 6,
          ),
        ),
      ),
    );
  }
}

class _Harness {
  _Harness(this.player, this.page, this.engine, this.volume, this.brightness, this.sleepTimer);

  final PlayerController player;
  final VideoPageController page;
  final FakePlaybackEngine engine;
  final FakeSystemVolume volume;
  final FakeBrightness brightness;
  final SleepTimer sleepTimer;
  bool _closed = false;

  PlayerPanelActions actions({required bool fullscreen, VoidCallback? onShowEpisodes}) => PlayerPanelActions(
        onBackPressed: () {},
        onToggleFullscreen: () {},
        isFullscreen: fullscreen,
        onShowDanmakuSettings: () {},
        onShowDetails: () {},
        onCopyLink: () {},
        sleepTimer: sleepTimer,
        onShowEpisodes: onShowEpisodes,
      );

  /// [loaded] 为 false 时内核还没报「加载成功、开始播放」，用来测等画面的那段时间。
  static Future<_Harness> create({bool loaded = true}) async {
    final FakePlaybackEngine engine = FakePlaybackEngine();
    final FakeSystemVolume volume = FakeSystemVolume();
    final FakeBrightness brightness = FakeBrightness();
    final AppSettings settings = AppSettings();
    final PlayerController player = PlayerController(
      settings: settings,
      engine: engine,
      systemVolume: volume,
      brightness: brightness,
    );
    final VideoPageController page = VideoPageController(
      detail: testDetail(),
      api: FakeApi()
        ..sections = <AnimeSection>[
          section(101, '第01集', 1),
          section(102, '第02集', 2),
          section(103, '第03集', 3),
        ],
      settings: settings,
      player: player,
      resumeStore: MemoryResumeStore(),
    );
    // 和页面一样：先 init（记下标题、读到系统音量），内核的事件要在控制器订阅之后才发得出去
    await player.init(PlaybackInitParams(
      url: 'https://video.example/101.m3u8',
      sectionId: 101,
      title: '测试番剧',
      episodeTitle: '第01集',
      start: Duration.zero,
      httpHeaders: kVideoHeaders,
    ));
    if (loaded) {
      engine.loadNormally();
    }
    final SleepTimer sleepTimer = SleepTimer();
    final _Harness harness = _Harness(player, page, engine, volume, brightness, sleepTimer);
    // 断言中途失败时的兜底
    addTearDown(harness.dispose);
    return harness;
  }

  /// 播放器有每秒一次的定时器，测试体结束前必须收掉：
  /// 测试框架在 tearDown 之前就检查「还有没有没完成的 Timer」。
  void dispose() {
    if (_closed) {
      return;
    }
    _closed = true;
    page.dispose();
    player.dispose(); // 内核也在这里一并释放
    sleepTimer.dispose();
  }
}

Future<_Harness> _pumpPlayer(
  WidgetTester tester, {
  required Size size,
  bool fillsWindow = false,
  bool withDanmaku = false,
  bool loaded = true,
  Widget? placeholder,
  VoidCallback? onShowEpisodes,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final _Harness harness = await _Harness.create(loaded: loaded);
  if (withDanmaku) {
    harness.player.danmaku.apply(
      <DanmakuItem>[
        const DanmakuItem(content: '测试弹幕', timePoint: 30, mode: 'scroll', color: 0xFFFFFF),
      ],
      enabled: true,
    );
  }

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: PlayerItem(
          playerController: harness.player,
          pageController: harness.page,
          actions: harness.actions(fullscreen: fillsWindow, onShowEpisodes: onShowEpisodes),
          fillsWindow: fillsWindow,
          placeholder: placeholder,
          debugFrame: const FakeFrame(),
        ),
      ),
    ),
  );
  // 等面板滑入的动画放完
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return harness;
}

void main() {
  const Size portrait = Size(412, 232);
  const Size landscape = Size(915, 412);

  testWidgets('竖屏：极简面板，底栏是 播放 / 进度条 / 时间 / 全屏', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: portrait);

    expect(find.byIcon(Icons.more_vert), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);
    expect(find.textContaining('/ 24:00'), findsOneWidget);
    // 窄屏不放这些东西
    expect(find.byIcon(Icons.skip_next_rounded), findsNothing);
    expect(find.byIcon(Icons.lock_open_rounded), findsNothing);
    expect(find.byIcon(Icons.aspect_ratio_rounded), findsNothing);
    expect(find.byType(TextField), findsNothing);
    harness.dispose();
  });

  testWidgets('横屏：标题、下一集、弹幕输入框、倍速 / 画面比例按钮、锁定键都在', (WidgetTester tester) async {
    final _Harness harness =
        await _pumpPlayer(tester, size: landscape, fillsWindow: true, withDanmaku: true);

    expect(find.text(' 测试番剧 · 第01集'), findsOneWidget);
    expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);
    expect(find.byIcon(Icons.lock_open_rounded), findsOneWidget);
    expect(find.byIcon(Icons.aspect_ratio_rounded), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_exit_rounded), findsOneWidget);
    expect(harness.player.danmaku.danmakuOn, isTrue);
    harness.dispose();
  });

  testWidgets('选集面板弹出后 3 秒，播放器控件自动收起', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: landscape, fillsWindow: true);
    expect(harness.player.panel.showVideoController, isTrue);

    harness.player.panel.requestHideControls();
    await tester.pump(const Duration(seconds: 2));
    expect(harness.player.panel.showVideoController, isTrue, reason: '还没到 3 秒');

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.player.panel.showVideoController, isFalse);
    harness.dispose();
  });

  testWidgets('全屏底栏有选集按钮，位于退出全屏左侧', (WidgetTester tester) async {
    var taps = 0;
    final _Harness harness = await _pumpPlayer(
      tester,
      size: landscape,
      fillsWindow: true,
      onShowEpisodes: () => taps++,
    );

    final Finder episodes = find.byIcon(Icons.menu_open_rounded);
    expect(episodes, findsOneWidget);
    final Rect episodesRect = tester.getRect(episodes);
    final Rect exitRect = tester.getRect(find.byIcon(Icons.fullscreen_exit_rounded));
    expect(episodesRect.right, lessThanOrEqualTo(exitRect.left));

    await tester.tap(episodes);
    expect(taps, 1);
    harness.dispose();
  });

  testWidgets('单击收起 / 唤出面板；播放中 4 秒自动收起，暂停时不收', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: portrait);
    expect(harness.player.panel.showVideoController, isTrue);

    await tester.pump(const Duration(seconds: 4));
    expect(harness.player.panel.showVideoController, isFalse);

    await tester.tapAt(const Offset(206, 116));
    // 单击要等双击的判定时间过去才生效
    await tester.pump(const Duration(milliseconds: 350));
    expect(harness.player.panel.showVideoController, isTrue);

    harness.engine.emitPlaying(false);
    await tester.pump(const Duration(seconds: 10));
    expect(harness.player.panel.showVideoController, isTrue);
    harness.dispose();
  });

  testWidgets('画面出来之前垫着封面：内核报上屏后淡出，转圈也跟着收', (WidgetTester tester) async {
    const Key coverKey = ValueKey<String>('cover');
    final _Harness harness = await _pumpPlayer(
      tester,
      size: portrait,
      loaded: false,
      placeholder: const ColoredBox(key: coverKey, color: Colors.red),
    );
    expect(find.byKey(coverKey), findsOneWidget);
    expect(find.byType(LoadingIndicator), findsOneWidget, reason: '等画面时立刻显示 M3E 加载动画');

    // 封面不挡点击：这时候照样能收起面板
    await tester.tapAt(const Offset(206, 116));
    await tester.pump(const Duration(milliseconds: 350));
    expect(harness.player.panel.showVideoController, isFalse);

    harness.engine.loadNormally();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(coverKey), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    harness.dispose();
  });

  testWidgets('内核重建渲染表面时封面再挡一会儿；换集时封面重新垫上', (WidgetTester tester) async {
    const Key coverKey = ValueKey<String>('cover');
    final _Harness harness = await _pumpPlayer(
      tester,
      size: portrait,
      placeholder: const ColoredBox(key: coverKey, color: Colors.red),
    );
    expect(find.byKey(coverKey), findsNothing);

    harness.engine.emitOutputLost();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(coverKey), findsOneWidget);
    harness.engine.emitPresented();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(coverKey), findsNothing);

    await harness.page.load();
    final Future<void> switching = harness.page.changeEpisode(1);
    await tester.pump();
    await switching;
    // 地址取到了、视频也打开了，但内核还没报「画面出来」，封面得继续垫着。
    expect(harness.player.playback.hasOutput, isFalse);
    expect(find.byKey(coverKey), findsOneWidget);

    harness.engine.loadNormally();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(coverKey), findsNothing);
    expect(harness.page.playingIndex, 1);
    harness.dispose();
  });

  testWidgets('拖完进度条松手：跳转中显示转圈，画面跟上后收掉', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: portrait);
    expect(find.byType(LoadingIndicator), findsNothing);

    await harness.player.seek(const Duration(minutes: 5));
    await tester.pump();
    expect(find.byType(LoadingIndicator), findsOneWidget, reason: '跳转中要给反馈');

    // 内核位置越过目标（新帧真的开始走了）→ 转圈收掉（至少有最小显示时长）
    harness.engine.emitPosition(const Duration(minutes: 5, milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LoadingIndicator), findsNothing);
    harness.dispose();
  });

  testWidgets('双击切换播放 / 暂停', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: portrait);

    await tester.tapAt(const Offset(206, 116));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(const Offset(206, 116));
    await tester.pump(const Duration(milliseconds: 350));

    expect(harness.engine.pauseCalls, 1);
    expect(harness.player.panel.showVideoController, isTrue, reason: '双击不应该顺带收起面板');
    harness.dispose();
  });

  testWidgets('锁定：顶栏底栏都收起、手势失效，屏幕上只剩解锁键；解锁后面板回来', (WidgetTester tester) async {
    final _Harness harness =
        await _pumpPlayer(tester, size: landscape, fillsWindow: true, withDanmaku: true);
    // 锁定前先确认底栏在
    expect(find.byType(PlayerProgressBar), findsOneWidget);

    await tester.tap(find.byIcon(Icons.lock_open_rounded));
    await tester.pumpAndSettle();
    expect(harness.player.panel.lockPanel, isTrue);
    expect(find.byIcon(Icons.more_vert), findsNothing, reason: '顶栏收起');
    expect(find.byType(PlayerProgressBar), findsNothing, reason: '底栏也要收起');
    expect(find.byType(TextField), findsNothing);
    expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

    // 横滑不再触发快进
    await tester.dragFrom(const Offset(400, 200), const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(harness.engine.pauseCalls, 0);
    expect(harness.engine.seeks, isEmpty);

    // 播放中，解锁键 4 秒后也淡出；点一下屏幕只把它叫回来，不会解锁
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.player.panel.showVideoController, isFalse, reason: '解锁键跟着面板一起淡出');
    await tester.tapAt(const Offset(400, 200));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.player.panel.lockPanel, isTrue, reason: '点一下只是把解锁键叫回来');
    expect(harness.player.panel.showVideoController, isTrue);
    expect(find.byType(PlayerProgressBar), findsNothing);

    // 解锁：面板直接回来
    await tester.tap(find.byIcon(Icons.lock_outline_rounded));
    await tester.pumpAndSettle();
    expect(harness.player.panel.lockPanel, isFalse);
    expect(find.byIcon(Icons.more_vert), findsOneWidget);
    expect(find.byType(PlayerProgressBar), findsOneWidget);
    harness.dispose();
  });

  testWidgets('横滑快进：拖动时暂停并显示预览，松手 seek 后恢复播放', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: landscape, fillsWindow: true);
    harness.engine.emitPosition(const Duration(seconds: 60));

    final TestGesture gesture = await tester.startGesture(const Offset(400, 200));
    // 先移动一小段越过触摸阈值（这一段的位移会被系统扣掉一部分），再按精确位移断言
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(harness.player.panel.showSeekTime, isTrue);
    expect(harness.engine.pauseCalls, 1);
    final Duration before = harness.player.playback.currentPosition;

    // 横屏宽度 915：整屏对应 180 秒，60 像素约 11.8 秒
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    final Duration delta = harness.player.playback.currentPosition - before;
    expect(delta.inMilliseconds / 1000, closeTo(60 * 180 / 915, 0.05));
    final Duration target = harness.player.playback.currentPosition;

    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.player.panel.showSeekTime, isFalse);
    expect(harness.engine.seeks.single, target);
    expect(harness.engine.playCalls, 1);
    harness.dispose();
  });

  testWidgets('左半屏上下滑调亮度，右半屏调音量；手指划过中线也不会换', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: landscape, fillsWindow: true);

    // 从左半屏起手（x < 458），向右上滑过中线：仍然是在调亮度
    final TestGesture left = await tester.startGesture(const Offset(430, 180));
    await left.moveBy(const Offset(8, -60));
    await tester.pump();
    await left.moveBy(const Offset(60, -100));
    await tester.pump();
    await left.up();
    await tester.pumpAndSettle();
    expect(harness.brightness.sets, isNotEmpty);
    expect(harness.volume.sets, isEmpty);

    // 右半屏。越过阈值的那一段位移会被系统吃掉，所以要分两次移动
    final TestGesture right = await tester.startGesture(const Offset(700, 180));
    await right.moveBy(const Offset(0, -30));
    await tester.pump();
    await right.moveBy(const Offset(0, -50));
    await tester.pump();
    await right.up();
    await tester.pumpAndSettle();
    expect(harness.volume.sets, isNotEmpty);
    expect(harness.player.playback.volume, greaterThan(40));
    harness.dispose();
  });

  testWidgets('按音量键：面板里的音量跟着变', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: portrait);
    harness.volume.nudge(75);
    expect(harness.player.playback.volume, 75);
    harness.dispose();
  });

  testWidgets('暂停时面板留在屏幕上，继续播放后重新计时收起', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayer(tester, size: landscape, fillsWindow: true);
    harness.engine.emitPlaying(false);
    await tester.pump(const Duration(seconds: 10));
    expect(harness.player.panel.showVideoController, isTrue);

    harness.engine.emitPlaying(true);
    await tester.pump(const Duration(seconds: 3));
    expect(harness.player.panel.showVideoController, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(harness.player.panel.showVideoController, isFalse);
    harness.dispose();
  });

  testWidgets('内核不停上报缓冲进度，不会打断面板的自动收起', (WidgetTester tester) async {
    final _Harness harness =
        await _pumpPlayer(tester, size: landscape, fillsWindow: true, withDanmaku: true);

    // mpv 播放时会持续报缓冲进度，尤其是拖过进度重新缓冲之后，隔一秒来一次
    for (var second = 1; second <= 10; second++) {
      harness.engine.emitBuffer(Duration(seconds: 60 + second * 3));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(harness.player.panel.showVideoController, isFalse,
        reason: '只有「暂停 → 播放」才该重新计时，普通的状态刷新不行');
    harness.dispose();
  });

  testWidgets('拖完进度条松手，凭证归还，面板 4 秒后照常收起', (WidgetTester tester) async {
    final _Harness harness =
        await _pumpPlayer(tester, size: landscape, fillsWindow: true, withDanmaku: true);

    final Rect bar = tester.getRect(find.byType(PlayerProgressBar));
    await tester.dragFrom(
      Offset(bar.left + bar.width * 0.2, bar.center.dy),
      Offset(bar.width * 0.4, 0),
    );
    await tester.pump();
    expect(harness.player.panel.canHidePlayerPanel, isTrue);
    // 松手在 60% 处：24 分钟的六成
    expect(harness.engine.seeks.single.inSeconds, 864);

    for (var second = 1; second <= 5; second++) {
      harness.engine.emitBuffer(Duration(seconds: 900 + second * 3));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(harness.player.panel.showVideoController, isFalse);
    harness.dispose();
  });

  testWidgets('竖屏 ↔ 横屏切换：舞台不卸载，面板照样会自动收起', (WidgetTester tester) async {
    final _Harness harness = await _Harness.create();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    State<PlayerItem> stage() => tester.state(find.byType(PlayerItem));

    Widget build(bool fills, Size size) {
      tester.view.physicalSize = size;
      return MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: PlayerPageBody(
            fillsWindow: fills,
            stage: PlayerItem(
              playerController: harness.player,
              pageController: harness.page,
              actions: harness.actions(fullscreen: fills),
              fillsWindow: fills,
              debugFrame: const FakeFrame(),
            ),
            sidePanel: const ColoredBox(color: Colors.grey, child: SizedBox.expand()),
          ),
        ),
      );
    }

    // 竖屏：舞台 16:9（412 × 231.75），下面是选集
    await tester.pumpWidget(build(false, const Size(412, 915)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final State<PlayerItem> portraitStage = stage();
    expect(tester.getSize(find.byType(PlayerItem)), const Size(412, 231.75));

    // 切到横屏全屏：还是同一个舞台，占满窗口
    await tester.pumpWidget(build(true, const Size(915, 412)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(identical(stage(), portraitStage), isTrue, reason: '转屏不该把播放器舞台卸载重建');
    expect(tester.getSize(find.byType(PlayerItem)), const Size(915, 412));
    expect(harness.player.panel.showVideoController, isTrue);

    await tester.pump(const Duration(seconds: 5));
    expect(harness.player.panel.showVideoController, isFalse);

    // 切回竖屏
    await tester.pumpWidget(build(false, const Size(412, 915)));
    await tester.pump();
    expect(identical(stage(), portraitStage), isTrue);
    expect(tester.getSize(find.byType(PlayerItem)), const Size(412, 231.75));
    harness.dispose();
  });
}
