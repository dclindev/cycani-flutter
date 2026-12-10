// 导出番剧目录顶栏的版式预览图（无真机时目测）。
//   flutter test test/category_preview_test.dart
// 输出：_recon/shots/category-preview-top.png

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/data/catalog_cache.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/pages/category_page.dart';
import 'package:cycani/state/session.dart';
import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  const String out = r'C:\Users\RainySpring\Desktop\CYC\_recon\shots';

  testWidgets('导出番剧目录顶栏预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    tester.view.physicalSize = const Size(393, 852) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    const Zone tv = Zone(id: 1, name: 'TV番组', categories: <String>[], years: <String>[]);
    const Zone movie = Zone(id: 2, name: '剧场番组', categories: <String>[], years: <String>[]);
    CatalogCache.instance.invalidate();
    await CatalogCache.instance.remember<List<Zone>>('cat.zones', () async => <Zone>[tv, movie]);

    const List<String> titles = <String>[
      '乱世千金倪亚·利斯顿转生为娇弱千金',
      '你好，我是受心上人所托来做恋爱药的魔女。',
      'FX战士久留美',
      '魔法少女育成计划 restart',
      'PSYREN -决战游戏-',
      '转生哥布林有问题吗？',
    ];
    final List<AnimeSummary> items = <AnimeSummary>[
      for (var i = 0; i < titles.length; i++)
        AnimeSummary(
          id: i + 1,
          zoneId: 1,
          title: titles[i],
          coverUrl: '',
          description: '',
          remarks: '10',
          area: '日本',
          version: 'TV',
          state: '连载中',
          year: 2026,
          weekday: null,
          score: <double>[6.8, 6.7, 6.8, 6.1, 4.9, 4.9][i],
          hits: 33000,
          total: 12,
          completed: false,
          tags: const <String>[],
          categories: const <String>[],
        ),
    ];
    await CatalogCache.instance.remember<Paged<AnimeSummary>>(
      'cat.1.-.-.update_time',
      () async => Paged<AnimeSummary>(items: items, total: items.length, page: 1, pageSize: 24),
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
          home: const CategoryPage(initialZoneId: 1),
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
      File('$out\\category-preview-top.png').writeAsBytesSync(bytes!.buffer.asUint8List());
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
