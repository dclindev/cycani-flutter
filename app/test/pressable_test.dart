import 'package:cycani/widgets/pressable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PressableCard 按下：缩放 < 1、高亮、抬起后回调一次并复原', (WidgetTester tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressableCard(
              color: const Color(0xFFEEEEEE),
              padding: const EdgeInsets.all(16),
              onTap: () => taps++,
              child: const Text('历史记录'),
            ),
          ),
        ),
      ),
    );

    double currentScale() {
      final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale).first);
      return scale.scale;
    }

    expect(currentScale(), 1.0);
    expect(find.byType(InkWell), findsWidgets, reason: '必须用 InkWell 才有涟漪');
    expect(find.byType(Material), findsWidgets, reason: '必须有 Material 承载涟漪，否则会被背景色盖住');

    // 按下并保持：应进入缩放态
    final gesture = await tester.startGesture(tester.getCenter(find.byType(PressableCard)));
    await tester.pump(const Duration(milliseconds: 60));
    expect(currentScale(), lessThan(1.0), reason: '按下时应缩小，形成按压感');

    // 抬手：回调触发、缩放复原
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(currentScale(), 1.0);
  });

  testWidgets('PressableCard 支持长按', (WidgetTester tester) async {
    var longPressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressableCard(
              onTap: () {},
              onLongPress: () => longPressed++,
              child: const Text('我的追番'),
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(PressableCard));
    await tester.pumpAndSettle();
    expect(longPressed, 1);
  });
}
