import 'package:cycani/data/models.dart';
import 'package:cycani/player/danmaku_controller.dart';
import 'package:canvas_danmaku/danmaku_controller.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart' as canvas;
import 'package:canvas_danmaku/models/danmaku_option.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<DanmakuContentItem<dynamic>> added;
  late DanmakuOption option;
  late PlayerDanmakuController danmaku;

  setUp(() {
    added = <DanmakuContentItem<dynamic>>[];
    option = const DanmakuOption();
    danmaku = PlayerDanmakuController(option: option);
    danmaku.attachCanvas(DanmakuController<dynamic>(
      addDanmaku: added.add,
      updateOption: (DanmakuOption next) => option = next,
      pause: () {},
      resume: () {},
      clear: () {},
      getOption: () => option,
      isRunning: () => true,
      findDanmaku: (Offset _) => const <canvas.DanmakuItem<dynamic>>[],
      findSingleDanmaku: (Offset _) => null,
      getViewWidth: () => 400,
      getViewHeight: () => 225,
      scrollDanmaku: <canvas.DanmakuItem<dynamic>>[],
      staticDanmaku: <canvas.DanmakuItem<dynamic>>[],
      specialDanmaku: <canvas.DanmakuItem<dynamic>>[],
    ));
  });

  tearDown(() => danmaku.dispose());

  DanmakuItem item(String content, double second, {String mode = 'normal'}) =>
      DanmakuItem(content: content, timePoint: second, mode: mode, color: 0xFFFFFF);

  List<String> texts() => added.map((DanmakuContentItem<dynamic> e) => e.text).toList();

  test('按秒分桶；没有弹幕时即使设置是开也保持关闭', () {
    danmaku.apply(<DanmakuItem>[item('a', 10.2), item('b', 10.9), item('c', 12)], enabled: true);
    expect(danmaku.count, 3);
    expect(danmaku.hasDanmaku, isTrue);
    expect(danmaku.danmakuOn, isTrue);

    danmaku.apply(const <DanmakuItem>[], enabled: true);
    expect(danmaku.danmakuOn, isFalse);
  });

  testWidgets('每一秒的弹幕只投一次；倍速跳过中间的秒也不漏', (WidgetTester tester) async {
    danmaku.apply(<DanmakuItem>[item('a', 10.2), item('b', 10.9), item('c', 11), item('d', 12)], enabled: true);

    danmaku.emitUpTo(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'b']);

    // 同一秒内重复调用不重复投
    danmaku.emitUpTo(const Duration(seconds: 10, milliseconds: 900));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'b']);

    // 2 倍速：一次 tick 跨过 11 和 12 两秒
    danmaku.emitUpTo(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'b', 'c', 'd']);
  });

  testWidgets('回拖之后从新位置重新投；关闭期间的秒不算「投过」', (WidgetTester tester) async {
    danmaku.apply(<DanmakuItem>[item('a', 10), item('c', 11), item('d', 12)], enabled: true);

    // 顺序播放经过 10 ~ 12 秒
    danmaku.emitUpTo(const Duration(seconds: 10));
    danmaku.emitUpTo(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'c', 'd']);

    // 回拖到 5 秒：清屏之后，10 秒的弹幕会再出来一次
    danmaku.clear();
    danmaku.emitUpTo(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'c', 'd']);
    danmaku.emitUpTo(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'c', 'd', 'a']);

    // 关闭弹幕期间继续往前播，重新打开后不会把中间欠下的一次性补出来
    danmaku.danmakuOn = false;
    danmaku.emitUpTo(const Duration(seconds: 15));
    danmaku.danmakuOn = true;
    danmaku.emitUpTo(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), <String>['a', 'c', 'd', 'a']);
  });

  testWidgets('seek 之后，排队还没投出来的弹幕作废', (WidgetTester tester) async {
    danmaku.apply(<DanmakuItem>[item('a', 10.2), item('b', 10.5), item('c', 10.9)], enabled: true);

    danmaku.emitUpTo(const Duration(seconds: 10));
    // 同一秒内三条错开投放；还没到点就 seek 走了
    danmaku.clear();
    await tester.pump(const Duration(seconds: 1));
    expect(texts(), isEmpty);
  });

  testWidgets('顶部 / 底部弹幕按类型投放，颜色照搬站点', (WidgetTester tester) async {
    danmaku.apply(<DanmakuItem>[
      item('top', 3, mode: 'top'),
      DanmakuItem(content: 'red', timePoint: 3, mode: 'scroll', color: 0xFF0000),
      item('bottom', 3, mode: 'bottom'),
    ], enabled: true);
    danmaku.emitUpTo(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));

    expect(added.map((DanmakuContentItem<dynamic> e) => e.type).toList(),
        <DanmakuItemType>[DanmakuItemType.top, DanmakuItemType.scroll, DanmakuItemType.bottom]);
    expect(added[1].color, const Color(0xFFFF0000));
  });

  test('开关弹幕', () {
    expect(danmaku.danmakuOn, isFalse);
    danmaku.setDanmakuEnabled(true);
    expect(danmaku.danmakuOn, isTrue);
  });
}
