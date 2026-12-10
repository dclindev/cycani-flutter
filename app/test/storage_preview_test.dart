// 导出存储管理页预览图（无真机时目测）。
//   flutter test test/storage_preview_test.dart
// 输出：_recon/shots/storage-preview.png

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/pages/storage_page.dart';
import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'preview_output.dart';

void main() {
  final String out = previewOutputDir();

  testWidgets('导出存储管理预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    tester.view.physicalSize = const Size(393, 852) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final ThemeData theme = buildCycTheme(Brightness.light, seed: const Color(0xFF4F6BED));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'PreviewCJK')),
        builder: (BuildContext context, Widget? child) => RepaintBoundary(
          key: const ValueKey<String>('shot'),
          child: child,
        ),
        home: const StoragePage(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final RenderRepaintBoundary boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey<String>('shot')));
    await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 2);
      final ByteData? bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out\\storage-preview.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });

  testWidgets('点缓存项先确认，取消不清理', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: StoragePage()));
    await tester.pump();
    await tester.tap(find.text('封面图片缓存'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}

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
