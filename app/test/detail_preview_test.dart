// 导出详情页的版式预览图，用来在没有真机时目测布局。
//   flutter test test/detail_preview_test.dart
// 输出：_recon/shots/detail-preview-*.png

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cycani/data/catalog_cache.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/pages/detail_page.dart';
import 'package:cycani/state/session.dart';
import 'package:cycani/theme.dart';
import 'package:cycani/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'preview_output.dart';

void main() {
  final String out = previewOutputDir();

  testWidgets('导出详情页预览图', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);

    tester.view.physicalSize = const Size(393, 852) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final AnimeDetail detail = _fakeDetail();
    CatalogCache.instance.invalidate();
    await CatalogCache.instance.remember<AnimeDetail>('detail.1', () async => detail);

    final ThemeData theme = buildCycTheme(Brightness.light, seed: const Color(0xFF4F6BED)).copyWith(
      textTheme: buildCycTheme(Brightness.light, seed: const Color(0xFF4F6BED)).textTheme.apply(fontFamily: 'PreviewCJK'),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: Session(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          builder: (BuildContext context, Widget? child) => RepaintBoundary(
            key: const ValueKey<String>('shot'),
            child: child,
          ),
          home: DetailPage(animeId: 1, summary: detail.base),
        ),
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
      File('$out\\detail-preview-top.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });

  testWidgets('相关推荐卡片能放进 214 高的横向列表', (WidgetTester tester) async {
    await _loadPreviewFonts(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 214,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: <Widget>[
                SizedBox(width: 112, child: AnimeCard(anime: _fakeDetail().base, showMeta: true)),
              ],
            ),
          ),
        ),
      ),
    );
    // 卡片内容超出会抛 RenderFlex overflow。
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(AnimeCard)).height, 214);
  });
}

AnimeDetail _fakeDetail() {
  const AnimeSummary base = AnimeSummary(
    id: 1,
    zoneId: 0,
    title: '魔法少女育成计划 restart',
    coverUrl: '',
    description: '在这个世界上存在着一个不为人知的「魔法之国」，以及被选上并授予固有之力的魔法少女们。'
        '会使用「让料理变得美味」魔法的蓓带卡和各具特色的 16 位陌生魔法少女们，一起被迫参加神秘的虚拟游戏。'
        '那游戏本来是为了增强魔法少女的能力，且理应是安全的训练。然而那简直可以说是禁忌的考验，是……',
    remarks: '10',
    area: '日本',
    version: 'TV',
    state: '连载中',
    year: 2026,
    weekday: 1,
    score: 6.1,
    hits: 33000,
    total: 14,
    completed: false,
    tags: <String>['魔法少女', '奇幻', '校园'],
    categories: <String>[],
  );
  return const AnimeDetail(
    base: base,
    subtitle: '魔法少女育成計畫 restart、Magical Girl Raising Project Restart',
    englishTitle: 'Magical Girl Raising Project Restart',
    publishDate: '2026-10-01',
    director: '桥本裕之',
    writer: '吉冈孝夫',
    language: '日语',
    actors: <String>['井上穗乃花', '小仓唯'],
    sources: <PlaySource>[],
    sections: <AnimeSection>[],
    watchSectionId: 0,
    watchProgress: 0,
  );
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
