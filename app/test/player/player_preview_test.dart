// 导出播放器界面的预览图，用来在没有真机时目测版式（和 loading/glow 预览测试同一个做法）。
//   flutter test test/player/player_preview_test.dart
// 输出：_recon/shots/player-preview-*.png

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:canvas_danmaku/canvas_danmaku.dart' hide DanmakuItem;
import 'package:cycani/data/models.dart';
import 'package:cycani/player/player_controller.dart';
import 'package:cycani/player/player_item.dart';
import 'package:cycani/player/player_item_panel.dart';
import 'package:cycani/player/player_models.dart';
import 'package:cycani/player/sleep_timer.dart';
import 'package:cycani/player/startup_cover.dart';
import 'package:cycani/player/video_page_controller.dart';
import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_item_test.dart' show FakeFrame;
import 'support.dart';
import '../preview_output.dart';

void main() {
  final String out = previewOutputDir();

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Size logicalSize, {
    required bool fillsWindow,
    bool withDanmaku = false,
    bool loaded = true,
    Widget? placeholder,
    void Function(_Rig rig)? arrange,
  }) async {
    tester.view.physicalSize = logicalSize * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final _Rig rig = await _Rig.create(loaded: loaded);
    if (withDanmaku) {
      // 几条不同类型的弹幕，都落在当前这一两秒里，等画面建好再投出去。
      rig.player.danmaku.apply(
        <DanmakuItem>[
          const DanmakuItem(content: '这条弹幕是用来占位、看它和控制栏会不会打架的', timePoint: 1094.2, mode: 'scroll', color: 0xFFFFFF),
          const DanmakuItem(content: '前排围观', timePoint: 1094.6, mode: 'scroll', color: 0x66CCFF),
          const DanmakuItem(content: '顶部的弹幕', timePoint: 1095, mode: 'top', color: 0xFFAA00),
          const DanmakuItem(content: '底部的弹幕', timePoint: 1095, mode: 'bottom', color: 0xFFFFFF),
          const DanmakuItem(content: '短弹幕', timePoint: 1095, mode: 'scroll', color: 0xAAFFAA),
        ],
        enabled: true,
      );
      // 飞得快一点，截图时正好走到画面中间；字体用预览字体，不然是方块。
      rig.player.danmaku.updateOption(
        const DanmakuOption(duration: 4, fontFamily: 'PreviewCJK'),
      );
    }
    final PlayerPanelActions actions = PlayerPanelActions(
      onBackPressed: () {},
      onToggleFullscreen: () {},
      isFullscreen: fillsWindow,
      onShowDanmakuSettings: () {},
      onShowDetails: () {},
      onCopyLink: () {},
      sleepTimer: rig.sleepTimer,
      onShowEpisodes: () {},
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: _previewTheme(),
        home: Scaffold(
          backgroundColor: Colors.black,
          body: RepaintBoundary(
            key: const ValueKey<String>('shot'),
            child: PlayerItem(
              // 每张图用一个新 key：不然 Flutter 会复用上一张图的 State（面板显隐、
              // 弹幕画布都还在上一张的状态里），截出来的图和当前场景不符。
              key: ValueKey<String>(name),
              playerController: rig.player,
              pageController: rig.page,
              actions: actions,
              fillsWindow: fillsWindow,
              placeholder: placeholder,
              debugFrame: const FakeFrame(),
            ),
          ),
        ),
      ),
    );
    if (placeholder is StartupCover) {
      // 图片解码是真的异步，得离开假时钟等它，不然截出来没有图。
      await tester.runAsync(() async {
        await precacheImage(placeholder.cover, tester.element(find.byType(PlayerItem)));
      });
    }
    // 等面板滑入的动画走完
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    if (loaded) {
      rig.engine.emitPosition(const Duration(minutes: 18, seconds: 15));
      rig.engine.emitBuffer(const Duration(minutes: 22));
    }
    if (withDanmaku) {
      rig.player.danmaku.emitUpTo(const Duration(minutes: 18, seconds: 13));
      rig.player.danmaku.emitUpTo(const Duration(minutes: 18, seconds: 15));
    }
    arrange?.call(rig);
    // 先走一帧让 HUD 开始淡入、弹幕开始移动
    await tester.pump();
    if (withDanmaku) {
      // 分几帧走，滚动弹幕才来得及从右边飞进来
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 900));
    } else {
      await tester.pump(const Duration(milliseconds: 500));
    }

    final RenderRepaintBoundary boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey<String>('shot')));
    await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 2);
      final ByteData? bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out\\player-preview-$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    rig.dispose();
  }

  testWidgets('导出播放器预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    // 竖屏：视频区 16:9（412 宽）
    await shoot(tester, 'portrait', const Size(412, 232), fillsWindow: false, withDanmaku: true);

    // 横屏全屏：面板可见
    await shoot(tester, 'landscape', const Size(915, 412), fillsWindow: true, withDanmaku: true);

    // 横屏：快进 HUD + 贴边取消提示
    await shoot(tester, 'landscape-seek', const Size(915, 412), fillsWindow: true, arrange: (_Rig rig) {
      rig.player.panel.showSeekTime = true;
      rig.player.panel.seekDirection = 1;
      rig.player.playback.setPreviewPosition(const Duration(minutes: 20, seconds: 30));
    });

    // 横屏：音量 HUD
    await shoot(tester, 'landscape-volume', const Size(915, 412), fillsWindow: true, arrange: (_Rig rig) {
      rig.player.playback.volume = 62;
      rig.player.panel.showVolume = true;
    });

    // 横屏：锁定后
    await shoot(tester, 'landscape-locked', const Size(915, 412), fillsWindow: true, arrange: (_Rig rig) {
      rig.player.panel.lockPanel = true;
    });

    // 进页面后画面还没出来：视频区垫封面（用一张现画的假海报代替）
    final Uint8List posterBytes = (await tester.runAsync(_fakePosterPng)) ?? Uint8List(0);
    final MemoryImage poster = MemoryImage(posterBytes);
    await shoot(
      tester,
      'portrait-startup',
      const Size(412, 232),
      fillsWindow: false,
      loaded: false,
      placeholder: StartupCover(cover: poster),
    );
    await shoot(
      tester,
      'landscape-startup',
      const Size(915, 412),
      fillsWindow: true,
      loaded: false,
      placeholder: StartupCover(cover: poster),
    );
  });
}

/// 一张竖版假海报（300×400）：渐变底、一个像人物的剪影、一条标题带。
Future<Uint8List> _fakePosterPng() async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 300, 400),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(300, 400),
        const <Color>[Color(0xFF2B5876), Color(0xFF4E4376)],
      ),
  );
  // 脸
  canvas.drawCircle(const Offset(150, 150), 52, Paint()..color = const Color(0xFFF4E3C1));
  // 头发
  canvas.drawArc(const Rect.fromLTWH(92, 92, 116, 116), 3.14, 3.14, true, Paint()..color = const Color(0xFF22314A));
  // 肩膀
  canvas.drawPath(
    Path()
      ..moveTo(40, 400)
      ..quadraticBezierTo(50, 236, 150, 226)
      ..quadraticBezierTo(250, 236, 260, 400)
      ..close(),
    Paint()..color = const Color(0xFFE8556D),
  );
  // 标题带
  canvas.drawRect(const Rect.fromLTWH(24, 322, 190, 40), Paint()..color = const Color(0xCC111111));
  canvas.drawRect(const Rect.fromLTWH(24, 322, 62, 40), Paint()..color = const Color(0xFFFFC53D));
  final ui.Image image = await recorder.endRecording().toImage(300, 400);
  final ByteData? bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// 测试渲染器里没有中文字体也没有图标字体，不装的话截图里全是方块。只给预览用。
Future<void> _loadPreviewFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    Future<void> load(String family, String path) async {
      final File file = File(path);
      if (!file.existsSync()) {
        return;
      }
      final FontLoader loader = FontLoader(family)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(await file.readAsBytes())));
      await loader.load();
    }

    await load('PreviewCJK', r'C:\Windows\Fonts\msyh.ttc');
    await load('PreviewCJK', r'C:\Windows\Fonts\msyhbd.ttc');
    await load(
      'MaterialIcons',
      r'C:\src\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
    );
  });
}

ThemeData _previewTheme() {
  final ThemeData theme = buildCycTheme(Brightness.dark);
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'PreviewCJK'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'PreviewCJK'),
  );
}

class _Rig {
  _Rig(this.player, this.page, this.engine, this.sleepTimer);

  final PlayerController player;
  final VideoPageController page;
  final FakePlaybackEngine engine;
  final SleepTimer sleepTimer;

  static Future<_Rig> create({bool loaded = true}) async {
    final FakePlaybackEngine engine = FakePlaybackEngine();
    final AppSettings settings = AppSettings();
    final PlayerController player = PlayerController(
      settings: settings,
      engine: engine,
      systemVolume: FakeSystemVolume(),
      brightness: FakeBrightness(),
    );
    final VideoPageController page = VideoPageController(
      detail: testDetail(),
      api: FakeApi(),
      settings: settings,
      player: player,
      resumeStore: MemoryResumeStore(),
    );
    // 和页面一样：先 init（顶栏才有标题、音量才是真实值），再让内核报「加载成功、开始播放」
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
    return _Rig(player, page, engine, SleepTimer());
  }

  void dispose() {
    page.dispose();
    player.dispose(); // 内核也在这里一并释放
    sleepTimer.dispose();
  }
}
