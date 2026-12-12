import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import '../widgets/loading_indicator.dart';
import 'detail_page.dart';

/// 排行榜：站点目前只有周榜，/ranks 给出周榜下的分类（TV番组 / 剧场番组），
/// /ranks/{id}/videos 给出按名次排好的番剧。
class RankingPage extends StatefulWidget {
  const RankingPage({super.key});

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  List<RankInfo> _ranks = const <RankInfo>[];
  int? _rankId;
  List<AnimeSummary> _videos = const <AnimeSummary>[];

  /// 本页每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';

  bool _loadingRanks = true;
  bool _loadingVideos = false;
  String? _error;
  String? _videosError;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    // 闭包可能被磁盘缓存的「后台刷新」延迟执行，届时页面可能已销毁，
    // 所以先把 api 取出来，闭包里不要再碰 context。
    final api = apiOf(context);
    try {
      final ranks = await CatalogCache.instance.remember<List<RankInfo>>(
        'rank.ranks',
        () => api.ranks(),
        encode: (List<RankInfo> value) => <Map<String, dynamic>>[for (final RankInfo r in value) r.toJson()],
        decode: (Object? json) {
          if (json is! List) throw const FormatException('榜单缓存格式不对');
          return <RankInfo>[
            for (final Object? item in json)
              if (item is Map<String, dynamic>) RankInfo.fromJson(item),
          ];
        },
        onUpdate: (List<RankInfo> value) {
          if (mounted) setState(() => _ranks = value);
        },
      );
      if (!mounted) return;
      // 站点只有周榜；万一只返回了别的周期，也直接用第一份榜单兜底。
      final weekly = ranks.where((RankInfo r) => r.period == 'weekly').toList();
      final rank = weekly.isNotEmpty ? weekly.first : ranks.firstOrNull;
      setState(() {
        _ranks = ranks;
        _rankId = rank?.id;
        _loadingRanks = false;
        // 之前失败过、这次刷新成功：必须把错误清掉，否则 build 会一直停在 ErrorView。
        _error = null;
      });
      if (rank != null) await _loadVideos(rank.id);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingRanks = false;
        _error = e.message;
      });
    }
  }

  /// 只展示周榜（站点没有日榜 / 月榜 / 总榜的数据）。
  List<RankInfo> get _weeklyRanks {
    final weekly = _ranks.where((RankInfo r) => r.period == 'weekly').toList();
    return weekly.isEmpty ? _ranks : weekly;
  }

  Future<void> _loadVideos(int rankId) async {
    setState(() {
      _rankId = rankId;
      _videosError = null;
      _loadingVideos = true;
    });
    final api = apiOf(context);
    try {
      final videos = await CatalogCache.instance.remember<List<AnimeSummary>>(
        'rank.$rankId',
        () => api.rankVideos(rankId),
        encode: (List<AnimeSummary> value) =>
            <Map<String, dynamic>>[for (final AnimeSummary v in value) v.toJson()],
        decode: (Object? json) {
          if (json is! List) throw const FormatException('榜单缓存格式不对');
          return <AnimeSummary>[
            for (final Object? item in json)
              if (item is Map<String, dynamic>) AnimeSummary.fromJson(item),
          ];
        },
        onUpdate: (List<AnimeSummary> value) {
          if (!mounted || _rankId != rankId) return;
          setState(() => _videos = value);
        },
      );
      if (!mounted || _rankId != rankId) return;
      setState(() {
        _videos = videos;
        _loadingVideos = false;
      });
    } on ApiException catch (e) {
      if (!mounted || _rankId != rankId) return;
      setState(() {
        _videosError = e.message;
        _loadingVideos = false;
      });
    }
  }

  void _refresh() {
    // 从错误屏点重试时先回到 loading，别一直停在 ErrorView 上等网络；
    // 正常刷新则保留已有内容，只做后台替换。
    if (_error != null) {
      setState(() {
        _error = null;
        _loadingRanks = true;
      });
    }
    CatalogCache.instance.invalidate('rank.ranks');
    final id = _rankId;
    if (id != null) CatalogCache.instance.invalidate('rank.$id');
    _bootstrap();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '排行榜',
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loadingRanks
          ? const Center(child: LoadingIndicator())
          : _error != null
              ? ErrorView(message: _error!, onRetry: _refresh)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.local_fire_department_rounded,
                            size: 15,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '近一周热度排名 · 实时更新',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (_weeklyRanks.length > 1)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: SegmentedSwitch(
                          labels: <String>[for (final RankInfo r in _weeklyRanks) r.name],
                          selectedIndex: () {
                            int index = _weeklyRanks.indexWhere((RankInfo r) => r.id == _rankId);
                            return index < 0 ? 0 : index;
                          }(),
                          onSelected: (int index) {
                            final RankInfo rank = _weeklyRanks[index];
                            if (rank.id != _rankId) _loadVideos(rank.id);
                          },
                        ),
                      ),
                    Expanded(child: _buildVideos(theme)),
                  ],
                ),
    );
  }

  Widget _buildVideos(ThemeData theme) {
    if (_weeklyRanks.isEmpty) {
      return const EmptyView(message: '暂无榜单', icon: Icons.emoji_events_outlined);
    }
    if (_videosError != null && _videos.isEmpty) {
      return ErrorView(message: _videosError!, onRetry: () => _loadVideos(_rankId!));
    }
    if (_loadingVideos && _videos.isEmpty) {
      return const Center(child: LoadingIndicator());
    }
    if (_videos.isEmpty) {
      return const EmptyView(message: '暂无排行内容', icon: Icons.emoji_events_outlined);
    }
    // 刷新统一走右上角按钮，这里不再套 RefreshIndicator，避免同页两个刷新入口。
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _videos.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final AnimeSummary anime = _videos[index];
        final String heroTag = '$_heroPrefix-$index';
        return _RankRow(
          rank: index + 1,
          anime: anime,
          heroTag: heroTag,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DetailPage(animeId: anime.id, summary: anime, heroTag: heroTag),
            ),
          ),
        );
      },
    );
  }
}

/// 一行排行：名次 + 封面 + 标题 / 年份地区 + 热度 + 标签 + 评分。
class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.rank,
    required this.anime,
    required this.heroTag,
    required this.onTap,
  });

  final int rank;
  final AnimeSummary anime;
  final String heroTag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bool top3 = rank <= 3;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 32,
              child: Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: top3 ? 22 : 15,
                    fontWeight: FontWeight.w800,
                    fontStyle: FontStyle.italic,
                    color: _rankColor(rank, colors.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 60,
              height: 80,
              child: Hero(
                tag: heroTag,
                flightShuttleBuilder: coverHeroShuttle,
                child: CoverImage(
                  url: anime.coverUrl,
                  logicalWidth: 60,
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    anime.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          _subtitle(anime),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.local_fire_department_rounded, size: 14, color: colors.primary),
                      const SizedBox(width: 2),
                      Text(
                        formatHits(anime.hits),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  AnimeTagChips(anime: anime),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: _ScoreBadge(score: anime.score),
            ),
          ],
        ),
      ),
    );
  }

  static String _subtitle(AnimeSummary anime) {
    final parts = <String>[
      if (anime.categories.isNotEmpty) anime.categories.first,
      if (anime.year != null) '${anime.year}年',
      if (anime.area.isNotEmpty) anime.area,
    ];
    return parts.isEmpty ? '番剧' : parts.join(' · ');
  }

  static Color _rankColor(int rank, Color fallback) {
    switch (rank) {
      case 1:
        return const Color(0xFFE0A100);
      case 2:
        return const Color(0xFF9AA3AD);
      case 3:
        return const Color(0xFFB87333);
      default:
        return fallback;
    }
  }
}

/// 评分小胶囊。没有评分时显示「暂无」。
class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});

  final double score;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bool hasScore = score > 0;
    return Container(
      width: 42,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: hasScore
            ? theme.colorScheme.secondaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        hasScore ? score.toStringAsFixed(1) : '暂无',
        textAlign: TextAlign.center,
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: hasScore ? theme.colorScheme.onSecondaryContainer : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
