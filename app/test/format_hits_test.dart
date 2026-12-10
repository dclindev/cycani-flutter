// 热度数字格式化：一万以上折成「x.x万」，一亿以上折成「x.x亿」。

import 'package:cycani/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('热度折成万 / 亿', () {
    expect(formatHits(0), '0');
    expect(formatHits(9999), '9999');
    expect(formatHits(10000), '1.0万');
    expect(formatHits(2653974), '265.4万');
    expect(formatHits(123456789), '1.2亿');
  });
}
