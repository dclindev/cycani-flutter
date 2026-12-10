import 'package:cycani/player/danmaku_controller.dart';
import 'package:cycani/player/playback_controller.dart';
import 'package:cycani/player/seek_controller.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart' as canvas;
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late FakePlaybackEngine engine;
  late PlayerPlaybackController playback;
  late PlayerSeekController seeking;
  var completed = 0;

  setUp(() {
    engine = FakePlaybackEngine();
    playback = PlayerPlaybackController(engine: engine);
    completed = 0;
    seeking = PlayerSeekController(
      playback: playback,
      danmaku: PlayerDanmakuController(option: const canvas.DanmakuOption()),
      pause: engine.pause,
      play: engine.play,
      onSeekCompleted: () async => completed++,
    );
  });

  tearDown(() {
    playback.dispose();
    engine.dispose();
  });

  Future<void> openPlaying() async {
    await playback.open('a', httpHeaders: const <String, String>{});
    engine.loadNormally();
    engine.emitPosition(const Duration(seconds: 30));
  }

  test('拖动：先暂停，松手后 seek 到目标位置并恢复播放', () async {
    await openPlaying();
    expect(playback.playing, isTrue);

    seeking.beginInteractiveSeek();
    await Future<void>.delayed(Duration.zero);
    expect(engine.pauseCalls, 1);

    seeking.updateInteractiveSeek(const Duration(seconds: 95));
    expect(playback.currentPosition, const Duration(seconds: 95));
    // 拖动期间内核的位置事件不改界面
    engine.emitPosition(const Duration(seconds: 30, milliseconds: 100));
    expect(playback.currentPosition, const Duration(seconds: 95));

    expect(await seeking.finishInteractiveSeek(), isTrue);
    expect(engine.seeks, <Duration>[const Duration(seconds: 95)]);
    expect(engine.playCalls, 1);
    expect(seeking.hasActiveInteractiveSeek, isFalse);
    expect(completed, 1);
  });

  test('取消拖动：不 seek，界面回到原位，原来在播就继续播', () async {
    await openPlaying();

    seeking.beginInteractiveSeek();
    seeking.updateInteractiveSeek(const Duration(seconds: 200));
    expect(await seeking.finishInteractiveSeek(cancelled: true), isTrue);

    expect(engine.seeks, isEmpty);
    expect(playback.currentPosition, const Duration(seconds: 30));
    expect(engine.playCalls, 1);
    expect(completed, 0);
  });

  test('原来就是暂停的，取消拖动后不会自己播起来', () async {
    await openPlaying();
    engine.emitPlaying(false);

    seeking.beginInteractiveSeek();
    seeking.updateInteractiveSeek(const Duration(seconds: 45));
    await seeking.finishInteractiveSeek(cancelled: true);

    expect(engine.playCalls, 0);
  });

  test('目标位置被限制在 0 和时长之间', () async {
    await openPlaying();

    seeking.beginInteractiveSeek();
    seeking.updateInteractiveSeek(const Duration(hours: 2));
    await seeking.finishInteractiveSeek();
    expect(engine.seeks, <Duration>[const Duration(minutes: 24)]);

    seeking.beginInteractiveSeek();
    seeking.updateInteractiveSeek(const Duration(seconds: -50));
    await seeking.finishInteractiveSeek();
    expect(engine.seeks.last, Duration.zero);
  });

  test('拖到一半切了集：这次拖动作废，不 seek', () async {
    await openPlaying();

    seeking.beginInteractiveSeek();
    seeking.updateInteractiveSeek(const Duration(seconds: 100));
    seeking.invalidateInteractiveSeek();

    expect(await seeking.finishInteractiveSeek(), isFalse);
    expect(engine.seeks, isEmpty);
  });
}
