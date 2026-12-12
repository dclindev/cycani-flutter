import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import '../widgets/pressable.dart';
import 'detail_page.dart';

/// 时间表：/index/weekday 一次拉全周，本地按 weekday 分组。
/// 版式对齐 Kazumi 的时间表页：顶部分区/排序两个胶囊 + 横向日期条 + 横排卡片列表。
class TimetablePage extends StatefulWidget {
  const TimetablePage({super.key});

  @override
  State<TimetablePage> createState() => TimetablePageState();
}

enum _SortMode { hits, score, episodes }

class TimetablePageState extends State<TimetablePage>
    with AutomaticKeepAliveClientMixin, SingleTickerProviderStateMixin {
  static const String _cacheKey = 'home.weekday';

  /// 一周七页：同一套 TabController 驱动顶部日期条（弹性指示器）和下面可横滑的日列表。
  late final TabController _tabs;

  /// 本页每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';
  List<WeekdayBlock> _days = const <WeekdayBlock>[];
  _SortMode _sort = _SortMode.hits;
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 7,
      vsync: this,
      initialIndex: DateTime.now().weekday - 1,
    );
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    if (force) CatalogCache.instance.invalidate(_cacheKey);
    setState(() {
      _loading = _days.isEmpty;
      _error = null;
    });
    // 闭包可能被磁盘缓存的「后台刷新」延迟执行，届时页面可能已销毁，
    // 所以先把 api 取出来，闭包里不要再碰 context。
    final api = apiOf(context);
    try {
      final raw = await CatalogCache.instance.remember<List<WeekdayBlock>>(
        _cacheKey,
        () => api.weekday(),
        encode: _encodeDays,
        decode: _decodeDays,
        // 冷启动先显示磁盘里的上次结果，网络回来后再替换。
        onUpdate: (List<WeekdayBlock> value) {
          if (mounted) _apply(value);
        },
      );
      if (!mounted) return;
      _apply(raw);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _apply(List<WeekdayBlock> raw) {
    final map = <int, WeekdayBlock>{for (final b in raw) b.weekday: b};
    setState(() {
      _days = List<WeekdayBlock>.generate(
        7,
        (i) => map[i + 1] ?? WeekdayBlock(weekday: i + 1, videos: const <AnimeSummary>[]),
      );
      _loading = false;
    });
  }

  static Object? _encodeDays(List<WeekdayBlock> days) =>
      <Map<String, dynamic>>[for (final WeekdayBlock day in days) day.toJson()];

  static List<WeekdayBlock> _decodeDays(Object? json) {
    if (json is! List) throw const FormatException('时间表缓存格式不对');
    return <WeekdayBlock>[
      for (final Object? item in json)
        if (item is Map<String, dynamic>) WeekdayBlock.fromJson(item),
    ];
  }

  /// 当季标签：1-3 冬 / 4-6 春 / 7-9 夏 / 10-12 秋
  String get _seasonLabel {
    final now = DateTime.now();
    final season = switch (now.month) {
      >= 1 && <= 3 => '冬季',
      >= 4 && <= 6 => '春季',
      >= 7 && <= 9 => '夏季',
      _ => '秋季',
    };
    return '${now.year}年$season';
  }

  List<AnimeSummary> _videosOf(int weekday) {
    final block = _days.isEmpty ? null : _days[weekday - 1];
    final sorted = List<AnimeSummary>.of(block?.videos ?? const <AnimeSummary>[]);
    switch (_sort) {
      case _SortMode.hits:
        sorted.sort((a, b) => b.hits.compareTo(a.hits));
      case _SortMode.score:
        sorted.sort((a, b) => b.score.compareTo(a.score));
      case _SortMode.episodes:
        sorted.sort((a, b) => b.total.compareTo(a.total));
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Scaffold(
      // 顶端对照 Kazumi 的时间表：左边当季标题，右边排序，不放刷新按钮（下拉刷新仍在）。
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 2),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _seasonLabel,
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  _pill(
                    theme,
                    icon: Icons.swap_vert_rounded,
                    label: switch (_sort) {
                      _SortMode.hits => '热度优先',
                      _SortMode.score => '评分优先',
                      _SortMode.episodes => '集数优先',
                    },
                    filled: true,
                    onTap: () => _pickSort(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: _weekSelector(theme),
            ),
            const SizedBox(height: 4),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _pill(
    ThemeData theme, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    return PressableCard(
      onTap: onTap,
      pressedScale: 0.96,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: filled ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(label, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(width: 2),
            Icon(Icons.expand_more_rounded, size: 16, color: theme.colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  /// 一周日期条：胶囊底 + 会弹性滑动的选中块（对照 Kazumi 的时间表 TabBar）。
  /// 字号特别大、七格放不下时改成可横向滚动，避免文字挤在一起。
  Widget _weekSelector(ThemeData theme) {
    final today = DateTime.now();
    final colors = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final minTabWidth = (scaler.scale(14) * 2 + 16).clamp(48.0, 112.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scrollable = constraints.maxWidth - 8 < minTabWidth * 7;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: TabBar(
              controller: _tabs,
              isScrollable: scrollable,
              tabAlignment: scrollable ? TabAlignment.start : TabAlignment.fill,
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(24),
              ),
              indicatorAnimation: TabIndicatorAnimation.elastic,
              labelColor: colors.onPrimary,
              unselectedLabelColor: colors.onSurfaceVariant,
              labelPadding: const EdgeInsets.symmetric(horizontal: 4),
              labelStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
              unselectedLabelStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.hovered) || states.contains(WidgetState.focused)
                    ? colors.primary.withValues(alpha: .08)
                    : null,
              ),
              splashBorderRadius: BorderRadius.circular(24),
              tabs: <Widget>[
                for (var index = 0; index < 7; index++)
                  Tab(
                    height: 56,
                    child: SizedBox(
                      width: scrollable ? minTabWidth : null,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            index + 1 == today.weekday ? '今天' : WeekdayBlock.labels[index],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${today.add(Duration(days: index + 1 - today.weekday)).day}',
                            // 颜色交给 TabBar 的 labelColor / unselectedLabelColor。
                            style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _body() {
    final Widget child;
    if (_loading) {
      child = const _TimetableSkeleton(key: ValueKey<String>('skeleton'));
    } else if (_error != null && _days.isEmpty) {
      child = ErrorView(
        key: const ValueKey<String>('error'),
        message: _error!,
        onRetry: () => _load(force: true),
      );
    } else {
      // 每页一个日列表，左右拖动和点日期都能切；PageStorageKey 记住各自的滚动位置。
      child = TabBarView(
        key: const ValueKey<String>('content'),
        controller: _tabs,
        children: <Widget>[
          for (var index = 0; index < 7; index++) _dayPage(index + 1),
        ],
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: child,
    );
  }

  Widget _dayPage(int weekday) {
    final videos = _videosOf(weekday);
    final PageStorageKey<String> storageKey = PageStorageKey<String>('timetable-day-$weekday');
    final Widget list;
    if (videos.isEmpty) {
      list = ListView(
        key: storageKey,
        physics: const AlwaysScrollableScrollPhysics(),
        children: const <Widget>[
          SizedBox(
            height: 280,
            child: EmptyView(message: '这一天没有排片', icon: Icons.event_busy_rounded),
          ),
        ],
      );
    } else {
      list = ListView.separated(
        key: storageKey,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemCount: videos.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) => _ScheduleCard(
          anime: videos[index],
          heroTag: '$_heroPrefix-$weekday-$index',
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(force: true),
      // 换排序时列表整体重排，做一次淡入；子树不复制，滚动控制器只有一个。
      child: FadeOnChange(
        trigger: _sort,
        child: list,
      ),
    );
  }

  Future<void> _pickSort() async {
    final picked = await showModalBottomSheet<_SortMode>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: <Widget>[
          for (final option in _SortMode.values)
            ListTile(
              title: Text(switch (option) {
                _SortMode.hits => '热度优先',
                _SortMode.score => '评分优先',
                _SortMode.episodes => '集数优先',
              }),
              trailing: option == _sort ? const Icon(Icons.check_rounded) : null,
              selected: option == _sort,
              onTap: () => Navigator.of(context).pop(option),
            ),
        ],
      ),
    );
    if (picked != null && mounted) setState(() => _sort = picked);
  }
}

/// 横排卡片：左封面、右信息（标题 / 集数 / 状态与题材标签 / 评分胶囊），对齐 Kazumi 时间表列表。
class _ScheduleCard extends StatelessWidget {
  final AnimeSummary anime;
  final String heroTag;

  const _ScheduleCard({required this.anime, required this.heroTag});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final String meta = anime.total > 0 ? '${anime.total} 话' : '';

    return PressableCard(
      borderRadius: BorderRadius.circular(18),
      color: theme.colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.all(10),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DetailPage(animeId: anime.id, summary: anime, heroTag: heroTag),
        ),
      ),
      child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 84,
              height: 112,
              child: Hero(
                tag: heroTag,
                flightShuttleBuilder: coverHeroShuttle,
                child: CoverImage(
                  url: anime.coverUrl,
                  logicalWidth: 84,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 112,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      anime.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
                    ),
                    const SizedBox(height: 6),
                    if (meta.isNotEmpty) ...<Widget>[
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 5),
                    ],
                    // 补上原来空着的中间区域：连载状态 / TV / 地区 / 题材；横向可滑，避免换行撑高卡片。
                    SizedBox(
                      height: 20,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const ClampingScrollPhysics(),
                        child: AnimeTagChips(
                          anime: anime,
                          includeArea: true,
                          background: theme.colorScheme.surfaceContainerHigh,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Row(
                      children: <Widget>[
                        if (anime.score > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.star_rounded, size: 13, color: theme.colorScheme.onPrimaryContainer),
                                const SizedBox(width: 3),
                                Text(
                                  anime.score.toStringAsFixed(1),
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
    );
  }
}


/// 时间表骨架：和真实卡片同尺寸（84x112 封面 + 标题/集数/标签/评分）。
class _TimetableSkeleton extends StatelessWidget {
  const _TimetableSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (BuildContext context, int index) => Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: <Widget>[
              const SkeletonBlock(width: 84, height: 112, radius: 12),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 112,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const <Widget>[
                      SkeletonLine(widthFactor: 0.85, height: 16),
                      SizedBox(height: 8),
                      SkeletonLine(widthFactor: 0.3, height: 10),
                      SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          SkeletonBlock(width: 44, height: 18, radius: 6),
                          SizedBox(width: 6),
                          SkeletonBlock(width: 30, height: 18, radius: 6),
                          SizedBox(width: 6),
                          SkeletonBlock(width: 36, height: 18, radius: 6),
                        ],
                      ),
                      Spacer(),
                      SkeletonBlock(width: 62, height: 22, radius: 999),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
