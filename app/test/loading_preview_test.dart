// 把 LoadingIndicator 的三个时刻渲染成 PNG，便于肉眼确认形状变形是否正常。
// 只在本地跑：flutter test test/loading_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/widgets/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'preview_output.dart';

void main() {
  testWidgets('导出 LoadingIndicator 关键帧', (WidgetTester tester) async {
    const key = ValueKey('shot');
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 200,
              height: 200,
              child: Center(child: LoadingIndicator(size: 120, color: Color(0xFFC9E9EA))),
            ),
          ),
        ),
      ),
    );

    final String outDir = previewOutputDir();
    Directory(outDir).createSync(recursive: true);

    final stops = <int>[80, 520, 900, 1400];
    var elapsed = 0;
    for (final stop in stops) {
      await tester.pump(Duration(milliseconds: stop - elapsed));
      elapsed = stop;
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$outDir\\loading-$stop.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
  });
}
