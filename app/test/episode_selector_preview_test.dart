// 导出全屏选集面板的预览图（无真机时目测）。
//   flutter test test/episode_selector_preview_test.dart
// 输出：_recon/shots/episode-selector-preview.png

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/data/models.dart';
import 'package:cycani/player/episode_selector_panel.dart';
import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'preview_output.dart';

void main() {
  final String out = previewOutputDir();

  testWidgets('导出选集面板预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    tester.view.physicalSize = const Size(880, 412) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final ThemeData theme = buildCycTheme(Brightness.light, seed: const Color(0xFF4F6BED));
    final List<AnimeSection> sections = <AnimeSection>[
      for (var i = 1; i <= 8; i++) AnimeSection(id: 100 + i, title: '第${i.toString().padLeft(2, '0')}集', order: i),
    ];
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'PreviewCJK')),
        builder: (BuildContext context, Widget? child) => RepaintBoundary(
          key: const ValueKey<String>('shot'),
          child: child,
        ),
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Row(
            children: <Widget>[
              const Expanded(child: Center(child: Text('VIDEO', style: TextStyle(color: Colors.white54, fontSize: 40)))),
              SizedBox(
                width: 370,
                height: 412,
                child: ClipRRect(
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
                  child: EpisodeSelectorPanel(
                    sections: sections,
                    selectedIndex: 0,
                    sourceTitle: '花子-D线',
                    sourceCount: 4,
                    onEpisodeSelected: (_) {},
                    onSourceSelected: () {},
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final RenderRepaintBoundary boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey<String>('shot')));
    await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 2);
      final ByteData? bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out/episode-selector-preview.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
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
