// 导出时间表版式预览图（无真机时目测）。
//   flutter test test/timetable_preview_test.dart
// 输出：_recon/shots/timetable-preview-top.png

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/data/catalog_cache.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/pages/timetable_page.dart';
import 'package:cycani/state/session.dart';
import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  const String out = r'C:\Users\RainySpring\Desktop\CYC\_recon\shots';

  testWidgets('导出时间表预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    tester.view.physicalSize = const Size(393, 852) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    const List<(String, double, int, List<String>)> data = <(String, double, int, List<String>)>[
      ('学生会也有洞！', 7.8, 12, <String>['喜剧', '校园']),
      ('死神 千年血战篇-祸进谭-', 6.9, 10, <String>['漫画改']),
      ('入间同学入魔了 第四季', 6.6, 24, <String>['校园', '奇幻']),
      ('黄泉使者', 6.9, 24, <String>['奇幻', '战斗']),
    ];
    final List<AnimeSummary> videos = <AnimeSummary>[
      for (var i = 0; i < data.length; i++)
        AnimeSummary(
          id: i + 1,
          zoneId: 1,
          title: data[i].$1,
          coverUrl: '',
          description: '',
          remarks: '10',
          area: '日本',
          version: 'TV',
          state: '连载中',
          year: 2026,
          weekday: 1,
          score: data[i].$2,
          hits: 33000,
          total: data[i].$3,
          completed: false,
          tags: data[i].$4,
          categories: const <String>[],
        ),
    ];
    CatalogCache.instance.invalidate();
    await CatalogCache.instance.remember<List<WeekdayBlock>>(
      'home.weekday',
      () async => <WeekdayBlock>[
        for (var day = 1; day <= 7; day++) WeekdayBlock(weekday: day, videos: videos),
      ],
    );

    final ThemeData theme = buildCycTheme(Brightness.light, seed: const Color(0xFF4F6BED));
    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: Session(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'PreviewCJK')),
          builder: (BuildContext context, Widget? child) => RepaintBoundary(
            key: const ValueKey<String>('shot'),
            child: child,
          ),
          home: const TimetablePage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    final RenderRepaintBoundary boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey<String>('shot')));
    await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 2);
      final ByteData? bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out\\timetable-preview-top.png').writeAsBytesSync(bytes!.buffer.asUint8List());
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
