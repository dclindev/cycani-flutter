import 'package:cycani/widgets/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('LoadingIndicator 连续动画不抛异常，且能按尺寸绘制', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(child: LoadingIndicator(size: 64, color: Color(0xFFC9E9EA))),
        ),
      ),
    );

    expect(find.byType(CustomPaint), findsWidgets);

    // 跑满两个变形周期（0.65s × 2），确认弹簧插值/旋转不会越界抛错
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    final size = tester.getSize(find.byType(SizedBox).first);
    expect(size.width, 64);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭动画偏好时停表（不抛异常）', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(body: Center(child: LoadingIndicator())),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}
