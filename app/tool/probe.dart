// 接口联调脚本：用 App 的真实数据层跑一遍 cycani.org 公开接口，
// 验证信封解析、字段映射与鉴权行为。运行：dart run tool/probe.dart
// ignore_for_file: avoid_print
import 'package:cycani/data/api.dart';

Future<void> main() async {
  final api = CycApi();

  Future<void> check(String name, Future<void> Function() fn) async {
    try {
      await fn();
    } on ApiException catch (e) {
      print('  ! $name 抛错: ${e.message} (code=${e.code}, status=${e.status})');
    } catch (e) {
      print('  ! $name 异常: $e');
    }
  }

  await check('recommend', () async {
    final blocks = await api.recommend();
    print('推荐区块 ${blocks.length} 个: ${blocks.map((b) => '${b.name}(${b.videos.length})').join(', ')}');
    if (blocks.isNotEmpty) {
      final a = blocks.first.videos.first;
      print('  首部: ${a.title} / ${a.year} / 评分 ${a.score} / 更新 ${a.updateEpisode} / 封面 ${a.coverUrl.split('/').last}');
    }
  });

  await check('weekday', () async {
    final days = await api.weekday();
    print('时间表 ${days.length} 天, 周一 ${days.firstWhere((d) => d.weekday == 1).videos.length} 部');
  });

  await check('zones', () async {
    final zones = await api.zones();
    for (final z in zones) {
      print('分区 ${z.id} ${z.name}: 分类 ${z.categories.length} 个, 年份 ${z.years.length} 个');
    }
  });

  await check('videos', () async {
    final page = await api.videos(zoneId: 1, pageSize: 6, category: '热血', year: '2025');
    print('筛选结果 total=${page.total} 返回=${page.items.length} 首部=${page.items.first.title}');
    final page2 = await api.videos(zoneId: 2, pageSize: 3);
    print('剧场番组 total=${page2.total} 首部=${page2.items.first.title}');
  });

  await check('search', () async {
    final result = await api.search('进击的巨人', pageSize: 5);
    print('搜索 total=${result.total}: ${result.items.map((e) => e.title).take(3).join(' | ')}');
  });

  await check('detail', () async {
    final detail = await api.detail(3935);
    print('详情 ${detail.base.title}: 线路 ${detail.sources.map((s) => '${s.title}(${s.count})').join(', ')}');
    print('  内嵌分集 ${detail.sections.length} 集, 导演 ${detail.director}');
    final sections = await api.allSections(3935, detail.sources.first.code);
    print('  全量分集 ${sections.length} 集: ${sections.map((s) => s.title).join(' ')}');
    final danmaku = await api.danmaku(sections.first.id);
    print('  弹幕 ${danmaku.length} 条, 首条 "${danmaku.first.content}" @${danmaku.first.timePoint}s');
    final related = await api.recommendations(3935, limit: 4);
    print('  相关推荐 ${related.length}: ${related.map((e) => e.title).take(2).join(' | ')}');
    try {
      final play = await api.playUrl(sections.first.id);
      print('  播放地址: ${play.name} ${play.url}');
    } on ApiException catch (e) {
      print('  播放地址未登录 -> ${e.message} (status=${e.status})  ← 预期行为');
    }
  });

  await check('profile', () async {
    try {
      await api.me();
    } on ApiException catch (e) {
      print('未登录 /user/me -> ${e.message} (status=${e.status})  ← 预期行为');
    }
  });

  print('探测完成');
}
