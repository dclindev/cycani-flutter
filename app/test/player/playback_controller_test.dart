import 'dart:async';

import 'package:cycani/player/playback_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late FakePlaybackEngine engine;
  late PlayerPlaybackController playback;

  setUp(() {
    engine = FakePlaybackEngine();
    playback = PlayerPlaybackController(engine: engine);
  });

  tearDown(() {
    playback.dispose();
    engine.dispose();
  });

  test('open 之后离开 loading，并把上一集的状态清干净', () async {
    expect(playback.loading, isTrue);
    expect(await playback.open('a', httpHeaders: const <String, String>{}), isTrue);
    expect(playback.loading, isFalse);
    expect(playback.failure, isNull);
    expect(playback.currentPosition, Duration.zero);
    expect(playback.completed, isFalse);

    // file-loaded 或时长到达，都算加载成功
    engine.emitDuration(const Duration(minutes: 24));
    expect(playback.started, isTrue);
  });

  test('被新的一次 open 取代后，旧请求完成时不许再发布状态', () async {
    final Completer<void> gateA = Completer<void>();
    final Completer<void> gateB = Completer<void>();
    engine.openGate = gateA;
    final Future<bool> first = playback.open('a', httpHeaders: const <String, String>{});
    engine.openGate = gateB;
    final Future<bool> second = playback.open('b', httpHeaders: const <String, String>{});

    // a 先完成：此时 b 还在加载，loading 必须还是 true
    gateA.complete();
    expect(await first, isFalse);
    expect(playback.loading, isTrue);

    gateB.complete();
    expect(await second, isTrue);
    expect(playback.loading, isFalse);
    expect(engine.opened, <String>['a', 'b']);
  });

  test('还没播起来时内核报打不开，立刻判定失败；播起来之后的错误日志不打断播放', () async {
    await playback.open('a', httpHeaders: const <String, String>{});
    engine.emitError('Failed to open https://a/index.m3u8');
    expect(playback.failure, '连接视频源失败，请重试或切换线路');
    expect(playback.loading, isFalse);

    await playback.open('b', httpHeaders: const <String, String>{});
    engine.loadNormally();
    engine.emitError('tcp: Connection refused');
    expect(playback.failure, isNull);
    expect(playback.started, isTrue);
  });

  testWidgets('迟迟不加载成功时，超时后才判定失败', (WidgetTester tester) async {
    playback.dispose();
    playback = PlayerPlaybackController(engine: engine, loadTimeout: const Duration(seconds: 20));

    await playback.open('a', httpHeaders: const <String, String>{});
    await tester.pump(const Duration(seconds: 19));
    expect(playback.failure, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(playback.failure, contains('加载超时'));

    // 加载成功的会话不会超时
    await playback.open('b', httpHeaders: const <String, String>{});
    engine.emitLoaded();
    await tester.pump(const Duration(seconds: 60));
    expect(playback.failure, isNull);
  });

  testWidgets('超时先判失败，但内核最终加载成功时要解除错误态', (WidgetTester tester) async {
    playback.dispose();
    playback = PlayerPlaybackController(engine: engine, loadTimeout: const Duration(seconds: 20));

    await playback.open('a', httpHeaders: const <String, String>{});
    await tester.pump(const Duration(seconds: 21));
    expect(playback.failure, contains('加载超时'));

    // 网络恢复后内核真的加载成功：错误遮罩必须撤掉，否则进度记录 / 自动连播一直被挡。
    engine.emitLoaded();
    await tester.pump();
    expect(playback.failure, isNull);
    expect(playback.loading, isFalse);
    expect(playback.started, isTrue);
  });

  test('seek 之后界面停在目标位置，直到内核追上来', () async {
    await playback.open('a', httpHeaders: const <String, String>{});

    engine.emitPosition(const Duration(seconds: 10));
    engine.emitPosition(const Duration(seconds: 10, milliseconds: 20));
    engine.emitPosition(const Duration(seconds: 10, milliseconds: 40));
    // 节流：变化不足 50ms 不发布
    expect(playback.currentPosition, const Duration(seconds: 10));
    engine.emitPosition(const Duration(seconds: 10, milliseconds: 70));
    expect(playback.currentPosition, const Duration(seconds: 10, milliseconds: 70));

    playback.holdPositionAt(const Duration(seconds: 120));
    engine.emitPosition(const Duration(seconds: 10, milliseconds: 900));
    expect(playback.currentPosition, const Duration(seconds: 120));
    expect(playback.playerPosition, const Duration(seconds: 10, milliseconds: 900));

    engine.emitPosition(const Duration(seconds: 120, milliseconds: 300));
    engine.emitPosition(const Duration(seconds: 120, milliseconds: 500));
    expect(playback.currentPosition, const Duration(seconds: 120, milliseconds: 500));
  });

  test('画面在不在屏幕上：以内核报的「上屏」为准，渲染表面重建后要重新等', () async {
    await playback.open(
      'a',
      httpHeaders: const <String, String>{},
      start: const Duration(seconds: 300),
    );
    expect(playback.hasOutput, isFalse);

    // 续播时内核在 seek 期间报的位置就是起播点本身，这时画面还没出来，不能算。
    engine.emitLoaded();
    engine.emitPosition(const Duration(seconds: 300));
    expect(playback.hasOutput, isFalse);

    engine.emitPresented();
    expect(playback.hasOutput, isTrue);

    // 内核解出第一帧后重建渲染表面：新表面上还没有画面，封面得接着垫着。
    engine.emitOutputLost();
    expect(playback.hasOutput, isFalse);
    engine.emitPresented();
    expect(playback.hasOutput, isTrue);
  });

  test('内核没报「上屏」时，位置越过起播点才算画面出来了', () async {
    await playback.open(
      'a',
      httpHeaders: const <String, String>{},
      start: const Duration(seconds: 300),
    );
    engine.emitLoaded();
    engine.emitPosition(const Duration(seconds: 300, milliseconds: 200));
    expect(playback.hasOutput, isFalse, reason: 'seek 期间的小抖动不算');

    engine.emitPosition(const Duration(seconds: 301));
    expect(playback.hasOutput, isTrue);
  });

  test('还没加载成功时收到的「上屏」不算；stop 之后清空', () async {
    await playback.open('a', httpHeaders: const <String, String>{});
    engine.emitPresented();
    expect(playback.hasOutput, isFalse, reason: '文件都没加载成功，不可能是真上屏了');

    engine.loadNormally();
    expect(playback.hasOutput, isTrue);
    await playback.stop();
    expect(playback.hasOutput, isFalse);
    expect(playback.openToOutput, isNull);
  });

  test('记下打开到加载、打开到上屏的耗时，firstOutput 在画面出来时完成', () async {
    await playback.open('a', httpHeaders: const <String, String>{});
    var shown = false;
    unawaited(playback.firstOutput.then((void _) => shown = true));
    engine.emitLoaded();
    expect(playback.openToLoaded, isNotNull);
    expect(playback.openToOutput, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(shown, isFalse);

    engine.emitPresented();
    await Future<void>.delayed(Duration.zero);
    expect(shown, isTrue);
    expect(playback.openToOutput, isNotNull);
    expect(playback.openToOutput! >= playback.openToLoaded!, isTrue);

    // 表面重建之后再上屏不改写耗时
    final Duration firstShown = playback.openToOutput!;
    engine.emitOutputLost();
    engine.emitPresented();
    expect(playback.openToOutput, firstShown);
  });

  test('跳转中：发出 seek 后进入跳转态，内核报上屏 / 位置到目标 / 超时才收', () async {
    await playback.open('a', httpHeaders: const <String, String>{});
    engine.loadNormally();
    expect(playback.seeking, isFalse);

    playback.holdPositionAt(const Duration(seconds: 300));
    playback.beginSeeking();
    expect(playback.seeking, isTrue);

    // 位置越过目标 150ms 才收（seeking=false 可能早于新帧上屏）
    engine.emitPosition(const Duration(seconds: 300, milliseconds: 200));
    expect(playback.seeking, isFalse);

    // 再跳一次：内核报「上屏」但播放中不提前收，等位置真的往前走
    playback.holdPositionAt(const Duration(seconds: 600));
    playback.beginSeeking();
    expect(playback.seeking, isTrue);
    engine.emitPresented();
    expect(playback.seeking, isTrue, reason: '上屏上报不能代替新位置出帧');
    engine.emitPosition(const Duration(seconds: 600, milliseconds: 300));
    expect(playback.seeking, isFalse);
  });

  testWidgets('跳转迟迟没有结果时，超时后自己收掉转圈', (WidgetTester tester) async {
    await playback.open('a', httpHeaders: const <String, String>{});
    engine.loadNormally();

    playback.holdPositionAt(const Duration(seconds: 300));
    playback.beginSeeking();
    expect(playback.seeking, isTrue);

    await tester.pump(const Duration(seconds: 10));
    expect(playback.seeking, isTrue, reason: '还没到 12 秒');
    await tester.pump(const Duration(seconds: 3));
    expect(playback.seeking, isFalse);
  });

  test('起播点离结尾很近时，视为上次已经看完', () async {
    await playback.open(
      'a',
      httpHeaders: const <String, String>{},
      start: const Duration(minutes: 23, seconds: 56),
    );
    engine.emitDuration(const Duration(minutes: 24));
    expect(playback.resumedNearEnd, isTrue);
  });

  test('音量的整数部分没变时不重建界面', () {
    var notified = 0;
    playback.addListener(() => notified++);

    playback.volume = 50;
    notified = 0;

    playback.updateVolume(50.4);
    expect(notified, 0);
    expect(playback.preciseVolume, 50.4);
    expect(playback.volume, 50);

    playback.updateVolume(51.2);
    expect(notified, 1);
    expect(playback.volume, 51.2);

    // 外部（音量键）改了音量：清掉手势缓存的精确值
    playback.applyExternalVolume(70);
    expect(playback.volume, 70);
    expect(playback.preciseVolume, -1);
  });
}
