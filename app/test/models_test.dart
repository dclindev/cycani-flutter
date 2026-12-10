// 站点字段的单位换算。这里踩过一次：watch_progress.progress 是毫秒，我们当秒用过。

import 'dart:convert';

import 'package:cycani/data/cover_provider.dart';
import 'package:cycani/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AnimeDetail：续播点', () {
    AnimeDetail detail(Map<String, dynamic> progress) => AnimeDetail.fromJson(<String, dynamic>{
          'video_id': 3935,
          'title': '测试番剧',
          'watch_progress': progress,
        });

    test('站点给的 progress 是毫秒，解析成秒', () {
      final AnimeDetail d = detail(<String, dynamic>{
        'section_id': 102,
        'progress': 726000, // 12:06
        'update_time': '2026-12-06 21:00:00',
      });
      expect(d.watchSectionId, 102);
      expect(d.watchProgress, 726);
      expect(d.watchUpdatedAt, DateTime(2026, 12, 6, 21));
    });

    test('没有续播记录时是 0', () {
      final AnimeDetail d = detail(const <String, dynamic>{});
      expect(d.watchSectionId, 0);
      expect(d.watchProgress, 0);
      expect(d.watchUpdatedAt, isNull);
    });
  });

  group('磁盘缓存的序列化往返', () {
    final AnimeSummary anime = AnimeSummary(
      id: 7,
      zoneId: 2,
      title: '测试番剧',
      coverUrl: 'https://example.com/c.jpg',
      description: '简介',
      remarks: '12',
      area: '日本',
      version: 'TV',
      state: '连载中',
      year: 2026,
      weekday: 3,
      score: 8.6,
      hits: 123456,
      total: 12,
      completed: false,
      tags: const <String>['奇幻', '战斗'],
      categories: const <String>['TV番组'],
    );

    /// 走一遍真实的落盘路径：jsonEncode → jsonDecode → fromJson。
    Map<String, dynamic> roundTrip(Map<String, dynamic> json) =>
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

    test('AnimeSummary 字段不丢', () {
      final AnimeSummary back = AnimeSummary.fromJson(roundTrip(anime.toJson()));
      expect(back.id, anime.id);
      expect(back.zoneId, anime.zoneId);
      expect(back.title, anime.title);
      expect(back.coverUrl, anime.coverUrl);
      expect(back.remarks, anime.remarks);
      expect(back.weekday, anime.weekday);
      expect(back.score, anime.score);
      expect(back.hits, anime.hits);
      expect(back.tags, anime.tags);
      expect(back.categories, anime.categories);
    });

    test('区块 / 分区 / 榜单字段不丢', () {
      final RecommendBlock block = RecommendBlock.fromJson(
        roundTrip(RecommendBlock(name: 'TV番组', zoneId: 1, videos: <AnimeSummary>[anime]).toJson()),
      );
      expect(block.name, 'TV番组');
      expect(block.videos.single.title, anime.title);

      final WeekdayBlock day = WeekdayBlock.fromJson(
        roundTrip(WeekdayBlock(weekday: 3, videos: <AnimeSummary>[anime]).toJson()),
      );
      expect(day.weekday, 3);
      expect(day.videos.single.id, anime.id);

      final Zone zone = Zone.fromJson(roundTrip(
        const Zone(id: 1, name: 'TV番组', categories: <String>['奇幻'], years: <String>['2026']).toJson(),
      ));
      expect(zone.categories, <String>['奇幻']);
      expect(zone.years, <String>['2026']);

      final RankInfo rank = RankInfo.fromJson(
        roundTrip(const RankInfo(id: 9, name: '周榜', type: 'week', videoCount: 30).toJson()),
      );
      expect(rank.name, '周榜');
      expect(rank.period, 'weekly');
      expect(rank.videoCount, 30);
    });
  });

  group('封面解码宽度', () {
    test('按显示宽度换算、64px 分桶，并限制上下限', () {
      // 列表卡片 116 逻辑像素 × dpr 3 = 348 → 384
      expect(coverDecodeWidth(116, 3), 384);
      // 满屏 393 × 2.75 = 1080.75 → 1088
      expect(coverDecodeWidth(393, 2.75), 1088);
      // 下限 64、上限 1440
      expect(coverDecodeWidth(10, 1), 64);
      expect(coverDecodeWidth(2000, 3), 1440);
      // 网格里会传 double.infinity，不能取整抛异常
      expect(coverDecodeWidth(double.infinity, 3), 1440);
      expect(coverDecodeWidth(0, 3), 1440);
    });
  });
}
