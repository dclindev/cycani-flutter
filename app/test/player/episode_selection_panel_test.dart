import 'package:cycani/data/models.dart';
import 'package:cycani/player/episode_selection_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('选集面板有「定位当前集」按钮，点了不报错', (WidgetTester tester) async {
    final List<AnimeSection> sections = <AnimeSection>[
      for (var i = 1; i <= 20; i++) AnimeSection(id: i, title: '第${i.toString().padLeft(2, '0')}集', order: i),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 420,
            child: EpisodeSelectionPanel(
              title: '测试番剧',
              sections: sections,
              sources: const <PlaySource>[],
              sourceCode: null,
              selectedIndex: 15,
              onEpisodeSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('定位当前集'), findsOneWidget);
    await tester.tap(find.byTooltip('定位当前集'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
