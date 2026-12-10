import 'package:cycani/player/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('到点触发一次并回到未激活；取消后不再触发', (WidgetTester tester) async {
    DateTime now = DateTime(2026, 12, 6, 22);
    var fired = 0;
    final SleepTimer timer = SleepTimer(onExpired: () => fired++, now: () => now);
    addTearDown(timer.dispose);

    expect(timer.isActive, isFalse);
    expect(timer.label, '定时关闭');

    timer.start(const Duration(minutes: 15));
    expect(timer.isActive, isTrue);
    expect(timer.label, '定时关闭 (15:00)');

    // 时间跟着假时钟走
    for (var tick = 0; tick < 14 * 60 + 58; tick++) {
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(timer.label, '定时关闭 (00:02)');
    expect(fired, 0);

    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(fired, 1);
    expect(timer.isActive, isFalse);
    expect(timer.label, '定时关闭');

    timer.start(const Duration(minutes: 30));
    timer.cancel();
    now = now.add(const Duration(hours: 2));
    await tester.pump(const Duration(hours: 2));
    expect(fired, 1);
    expect(timer.isActive, isFalse);
  });
}
