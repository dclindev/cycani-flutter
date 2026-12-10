// 导出排行榜版式预览图（无真机时目测）。
//   flutter test test/ranking_preview_test.dart
// 输出：_recon/shots/ranking-preview-top.png

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/data/catalog_cache.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/pages/ranking_page.dart';
import 'package:cycani/state/session.dart';
import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'preview_output.dart';

void main() {
  final String out = previewOutputDir();

  testWidgets('导出排行榜预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    tester.view.physicalSize = const Size(393, 852) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    CatalogCache.instance.invalidate();
    await CatalogCache.instance.remember<List<RankInfo>>(
      'rank.ranks',
      () async => const <RankInfo>[
        RankInfo(id: 1, name: 'TV番组', type: 'weekly', videoCount: 20),
        RankInfo(id: 2, name: '剧场番组', type: 'weekly', videoCount: 10),
      ],
    );

    const List<(String, double, int, bool, List<String>)> data = <(String, double, int, bool, List<String>)>[
      ('无职转生 第三季 ～到了异世界就拿出真本事～', 8.0, 4241000, true, <String>['奇幻', '冒险']),
      ('尼古喵喵', 7.5, 3609000, true, <String>['喜剧', '漫画改']),
      ('超超超超超喜欢你的100个女朋友 第三季', 7.5, 2910000, false, <String>['后宫', '恋爱', '漫画改']),
      ('药屋少女的呢喃 第三季', 7.3, 2814000, false, <String>['悬疑', '推理']),
      ('恶女不才，请多关照 ～雏宫蝶鼠换身传～', 7.0, 2848000, false, <String>['奇幻', '小说改']),
      ('某暗部的少女共栖', 6.9, 2710000, false, <String>['科幻', '战斗']),
    ];
    final List<AnimeSummary> videos = <AnimeSummary>[
      for (var i = 0; i < data.length; i++)
        AnimeSummary(
          id: i + 1,
          zoneId: 1,
          title: data[i].$1,
          coverUrl: '',
          description: '',
          remarks: '12',
          area: '日本',
          version: 'TV',
          state: data[i].$4 ? '已完结' : '连载中',
          year: 2026,
          weekday: null,
          score: data[i].$2,
          hits: data[i].$3,
          total: 12,
          completed: data[i].$4,
          tags: data[i].$5,
          categories: const <String>['动画'],
        ),
    ];
    await CatalogCache.instance.remember<List<AnimeSummary>>(
      'rank.1',
      () async => videos,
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
          home: const RankingPage(),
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
      File('$out\\ranking-preview-top.png').writeAsBytesSync(bytes!.buffer.asUint8List());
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
