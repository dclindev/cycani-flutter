// 历史记录的进度显示：时长格式、百分比、总长未知时的降级。

import 'package:flutter_test/flutter_test.dart';

void main() {
  // 和历史页里同一套规则：毫秒进，百分比 / 文本出。
  double? percentOf(int progressMs, int durationMs) {
    if (durationMs <= 0) return null;
    return (progressMs / durationMs * 100).clamp(0, 100).toDouble();
  }

  String clock(int ms) {
    final int total = (ms / 1000).floor();
    final int hours = total ~/ 3600;
    final int minutes = (total % 3600) ~/ 60;
    final int seconds = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
  }

  String label(int progressMs, int durationMs) {
    if (durationMs > 0) {
      if (progressMs >= durationMs * 0.96) return '已看完';
      return '${clock(progressMs)} / ${clock(durationMs)}';
    }
    return progressMs > 0 ? '已看 ${clock(progressMs)}' : '刚开始';
  }

  test('时长格式：分:秒，超过一小时带小时', () {
    expect(clock(0), '00:00');
    expect(clock(75000), '01:15');
    expect(clock(726000), '12:06');
    expect(clock(3600000), '1:00:00');
    expect(clock(3661000), '1:01:01');
  });

  test('百分比按毫秒算，超过 100% 截断', () {
    expect(percentOf(726000, 1452000), closeTo(50, 0.01));
    expect(percentOf(0, 1452000), 0);
    expect(percentOf(2000000, 1452000), 100);
    expect(percentOf(1000, 0), isNull, reason: '总长未知时不画进度条');
  });

  test('文案：已看完 / 已看时长 / 刚开始', () {
    expect(label(726000, 1452000), '12:06 / 24:12');
    expect(label(1400000, 1452000), '已看完');
    expect(label(726000, 0), '已看 12:06');
    expect(label(0, 0), '刚开始');
  });
}
