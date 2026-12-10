import 'dart:async';

import 'package:cycani/data/account_scope.dart';
import 'package:cycani/data/catalog_cache.dart';
import 'package:cycani/data/models.dart';
import 'package:cycani/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CatalogCache', () {
    test('同一 key 只调用一次 loader（并发单飞 + TTL 命中）', () async {
      final cache = CatalogCache.instance;
      cache.invalidate();
      var calls = 0;
      Future<String> load() async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return 'value';
      }

      final results = await Future.wait<String>(<Future<String>>[
        cache.remember<String>('k', load),
        cache.remember<String>('k', load),
        cache.remember<String>('k', load),
      ]);

      expect(results, <String>['value', 'value', 'value']);
      expect(calls, 1, reason: '并发请求应合并为一次');

      await cache.remember<String>('k', load);
      expect(calls, 1, reason: 'TTL 内应直接命中缓存');

      cache.invalidate('k');
      await cache.remember<String>('k', load);
      expect(calls, 2, reason: 'invalidate 后应重新请求');
    });

    test('peek 在未加载时返回 null', () {
      final cache = CatalogCache.instance;
      cache.invalidate();
      expect(cache.peek<String>('missing'), isNull);
    });

    test('账号相关 key 按账号隔离：换账号后看不到上一个人的数据', () async {
      final cache = CatalogCache.instance;
      cache.invalidate();
      AccountScope.set(1);
      cache.onAccountChanged();
      var calls = 0;
      await cache.remember<String>('user.favorites', () async {
        calls++;
        return 'A';
      });
      expect(cache.peek<String>('user.favorites'), 'A');

      AccountScope.set(2);
      cache.onAccountChanged();
      expect(cache.peek<String>('user.favorites'), isNull, reason: 'B 不能读到 A 的缓存');

      final value = await cache.remember<String>('user.favorites', () async {
        calls++;
        return 'B';
      });
      expect(value, 'B');
      expect(calls, 2, reason: '换账号后应重新请求而不是复用 A 的缓存');

      AccountScope.set(null);
      cache.onAccountChanged();
      cache.invalidate();
    });

    test('换账号时，旧账号在途请求回来不写进新账号缓存', () async {
      final cache = CatalogCache.instance;
      cache.invalidate();
      AccountScope.set(1);
      cache.onAccountChanged();
      final gate = Completer<String>();
      final future = cache.remember<String>('user.histories', () => gate.future);

      AccountScope.set(2);
      cache.onAccountChanged();
      gate.complete('A-data');
      await future;

      expect(cache.peek<String>('user.histories'), isNull,
          reason: 'A 的晚到结果不能回填到 B 名下');
      AccountScope.set(null);
      cache.onAccountChanged();
      cache.invalidate();
    });
  });

  group('AnimeSummary 字段映射', () {
    test('把站点原始 JSON 映射成模型（含 remarks 集数解析）', () {
      final anime = AnimeSummary.fromJson(<String, dynamic>{
        'video_id': 3935,
        'zone_id': 1,
        'title': '战车椅子',
        'cover_url': 'https://example.com/c.jpg',
        'remarks': '09|周日22:45后',
        'area': '日本',
        'year': 2026,
        'version': 'TV',
        'score': 5.8,
        'hits': 22932,
        'total': 12,
        'completed': false,
        'tags': <String>['科幻', 'TV', '2026年10月'],
        'categories': <String>['动画', 'TV'],
      });

      expect(anime.id, 3935);
      expect(anime.title, '战车椅子');
      expect(anime.updateEpisode, 9, reason: '应从 remarks 里解析出已更新集数');
      expect(anime.score, 5.8);
      expect(anime.tags, contains('科幻'));
      expect(anime.completed, isFalse);
    });

    test('缺字段时给出安全默认值', () {
      final anime = AnimeSummary.fromJson(<String, dynamic>{'video_id': 1});
      expect(anime.title, '未命名番剧');
      expect(anime.coverUrl, '');
      expect(anime.tags, isEmpty);
      expect(anime.score, 0);
    });
  });

  group('AnimeSection 排序字段', () {
    test('没有 order 时按索引兜底并生成标题', () {
      final section = AnimeSection.fromJson(<String, dynamic>{'id': 52397}, 2);
      expect(section.id, 52397);
      expect(section.order, 3);
      expect(section.title, '第 3 集');
    });
  });

  group('DanmakuItem', () {
    test('解析弹幕时间点与颜色', () {
      final item = DanmakuItem.fromJson(<String, dynamic>{
        'content': '好廉价',
        'time_point': 223.372,
        'mode': 'normal',
        'color': 16777215,
      });
      expect(item.content, '好廉价');
      expect(item.timePoint, closeTo(223.372, 0.001));
      expect(item.color, 0xFFFFFF);
    });
  });

  group('AnimeCard', () {
    testWidgets('网格里 width 为 infinity 时也能正常构建封面', (WidgetTester tester) async {
      // 回归：按 width 算解码尺寸时，double.infinity 取整会抛异常，整个封面变成错误块。
      const AnimeSummary anime = AnimeSummary(
        id: 1,
        zoneId: 1,
        title: '测试番剧',
        coverUrl: 'https://example.com/cover.jpg',
        description: '',
        remarks: '',
        area: '日本',
        version: 'TV',
        state: '连载中',
        year: 2026,
        weekday: 1,
        score: 8,
        hits: 1,
        total: 12,
        completed: false,
        tags: <String>[],
        categories: <String>[],
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 140,
                child: AnimeCard(anime: anime, width: double.infinity, decodeWidth: 140),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('测试番剧'), findsOneWidget);
    });
  });
}
