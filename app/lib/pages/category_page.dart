import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import '../widgets/loading_indicator.dart';
import 'detail_page.dart';
import 'ranking_page.dart';

/// 番剧目录：/video-zones 取分区与筛选项，/videos 按 zone_id + categories + year + sort 翻页。
class CategoryPage extends StatefulWidget {
  final int? initialZoneId;

  const CategoryPage({super.key, this.initialZoneId});

  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage> {
  final ScrollController _scroll = ScrollController();
  final List<AnimeSummary> _items = <AnimeSummary>[];

  /// 本页每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';

  List<Zone> _zones = const <Zone>[];
  Zone? _zone;
  String? _category;
  String? _year;
  String _orderBy = 'update_time';

  bool _loadingZones = true;
  bool _loading = false;
  bool _switching = false;
  bool _loadingMore = false;
  String? _error;
  int _page = 1;
  int _total = 0;

  /// 列表每被整页替换一次就加一，用来让 AnimatedSwitcher 知道该淡换了。
  int _generation = 0;

  /// 请求代次：每次发起 _load 自增，晚到的旧分区/旧筛选结果据此丢弃。
  int _reqSeq = 0;

  static const int _pageSize = 24;

  /// 换分区/筛选时不清空列表：命中缓存直接替换，未命中保留旧内容＋顶部细进度条，
  /// 只有首次进入（列表为空）才展示整页骨架。
  String get _cacheKey => 'cat.${_zone?.id}.${_category ?? '-'}.${_year ?? '-'}.$_orderBy';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) _loadMore();
    });
    _bootstrap();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 错误屏上的「重试」：先切回骨架再重新拉分区，避免请求期间一直停在错误页。
  void _retry() {
    setState(() {
      _error = null;
      _loading = _items.isEmpty;
    });
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    // 闭包可能被磁盘缓存的「后台刷新」延迟执行，届时页面可能已销毁，
    // 所以先把 api 取出来，闭包里不要再碰 context。
    final api = apiOf(context);
    // 重试时先把错误屏收掉，回到骨架；否则请求成功前一直停在 ErrorView。
    _error = null;
    _loading = _items.isEmpty;
    try {
      final zones = await CatalogCache.instance.remember<List<Zone>>(
        'cat.zones',
        () => api.zones(),
        encode: (List<Zone> value) => <Map<String, dynamic>>[for (final Zone z in value) z.toJson()],
        decode: (Object? json) {
          if (json is! List) throw const FormatException('分区缓存格式不对');
          return <Zone>[
            for (final Object? item in json)
              if (item is Map<String, dynamic>) Zone.fromJson(item),
          ];
        },
        onUpdate: (List<Zone> value) {
          if (mounted) setState(() => _zones = value);
        },
      );
      if (!mounted) return;
      final initial = zones.where((z) => z.id == widget.initialZoneId).firstOrNull ?? zones.firstOrNull;
      setState(() {
        _zones = zones;
        _zone = initial;
        _loadingZones = false;
      });
      if (initial != null) await _load(reset: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingZones = false;
        _error = e.message;
      });
    }
  }

  Future<void> _load({required bool reset, bool force = false}) async {
    final zone = _zone;
    if (zone == null) return;

    // 把这次请求对应的分区 / 筛选 / 缓存 key 固定下来：await 期间用户可能已经切走。
    final int seq = ++_reqSeq;
    final String cacheKey = _cacheKey;
    final String? category = _category;
    final String? year = _year;
    final String orderBy = _orderBy;

    // 下拉刷新要真的走网络；换分区 / 筛选仍然优先用缓存。
    if (force) CatalogCache.instance.invalidate(cacheKey);

    if (reset) {
      final cached = CatalogCache.instance.peek<Paged<AnimeSummary>>(cacheKey);
      setState(() {
        _error = null;
        _page = 1;
        if (cached != null) {
          _items
            ..clear()
            ..addAll(cached.items);
          _total = cached.total;
          _switching = false;
          _loading = false;
          _generation++;
        } else {
          _switching = _items.isNotEmpty;
          _loading = _items.isEmpty;
        }
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
      if (cached != null) return;
    }

    try {
      final page = reset ? 1 : _page + 1;
      final api = apiOf(context);
      final result = await CatalogCache.instance.remember<Paged<AnimeSummary>>(
        reset ? cacheKey : '$cacheKey#p$page',
        () => api.videos(
          zoneId: zone.id,
          page: page,
          pageSize: _pageSize,
          category: category,
          year: year,
          orderBy: orderBy,
        ),
      );
      if (!mounted) return;
      // 期间换了分区 / 筛选 / 又刷新了：这次结果过期，丢弃。
      if (seq != _reqSeq) {
        if (!reset) setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        if (reset) {
          _items
            ..clear()
            ..addAll(result.items);
          _generation++;
        } else {
          _page = page;
          _items.addAll(result.items);
        }
        _total = result.total;
        _loading = false;
        _switching = false;
        _loadingMore = false;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        _error = e.message;
        _loading = false;
        _switching = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _switching || _loadingMore || _items.length >= _total) return;
    setState(() => _loadingMore = true);
    await _load(reset: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loadingZones) {
      return const Scaffold(body: Center(child: LoadingIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('番剧目录'),
        actions: <Widget>[
          // 排行榜是跳转不是筛选，放右上角，不跟分区挤在一起。
          IconButton(
            tooltip: '排行榜',
            onPressed: _openRanking,
            icon: const Icon(Icons.emoji_events_outlined),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(96),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: Column(
              children: <Widget>[
                _zoneSelector(theme),
                const SizedBox(height: 10),
                _filterRow(theme),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: <Widget>[
          _buildBody(theme),
          if (_switching)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }

  /// 分区选择：胶囊分段控件，和详情页 / 时间表的胶囊导航同一套语言。
  Widget _zoneSelector(ThemeData theme) {
    if (_zones.isEmpty) return const SizedBox.shrink();
    int selectedIndex = _zones.indexWhere((Zone zone) => zone.id == _zone?.id);
    if (selectedIndex < 0) selectedIndex = 0;
    return SegmentedSwitch(
      labels: <String>[for (final Zone zone in _zones) zone.name],
      selectedIndex: selectedIndex,
      onSelected: (int index) {
        final Zone zone = _zones[index];
        if (zone.id == _zone?.id) return;
        setState(() {
          _zone = zone;
          _category = null;
          _year = null;
        });
        _load(reset: true);
      },
    );
  }

  /// 筛选条：无描边的轻量按钮，选中才用 primaryContainer 着色。
  Widget _filterRow(ThemeData theme) {
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: <Widget>[
          _filterButton(
            theme,
            icon: Icons.category_outlined,
            label: _category ?? '分类',
            active: _category != null,
            onTap: _pickCategory,
          ),
          const SizedBox(width: 8),
          _filterButton(
            theme,
            icon: Icons.calendar_today_outlined,
            label: _year ?? '年份',
            active: _year != null,
            onTap: _pickYear,
          ),
          const SizedBox(width: 8),
          _filterButton(
            theme,
            icon: Icons.tune_rounded,
            label: Zone.sortLabels[_orderBy] ?? _orderBy,
            active: false,
            onTap: _pickSort,
          ),
        ],
      ),
    );
  }

  Widget _filterButton(
    ThemeData theme, {
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final colors = theme.colorScheme;
    final Color foreground = active ? colors.onPrimaryContainer : colors.onSurfaceVariant;
    return Material(
      color: active ? colors.primaryContainer : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 15, color: foreground),
              const SizedBox(width: 6),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 16, color: foreground),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    final Widget child;
    if (_loading) {
      child = const CoverGridSkeleton(key: ValueKey<String>('skeleton'));
    } else if (_error != null && _items.isEmpty) {
      child = ErrorView(
        key: const ValueKey<String>('error'),
        message: _error!,
        // 分区列表都没取到（_zone 为 null）时，重试必须从 _bootstrap 重新来，
        // 否则 _load 会在 zone == null 处直接返回，永远停在错误屏。
        onRetry: () => _zone == null ? _retry() : _load(reset: true),
      );
    } else if (_items.isEmpty) {
      child = const EmptyView(
        key: ValueKey<String>('empty'),
        message: '该筛选条件下没有番剧',
      );
    } else {
      // 换分区 / 筛选 / 排序后整页换列表：只让当前列表淡入，避免两个 Scrollable 并存。
      child = FadeOnChange(
        trigger: _generation,
        child: RefreshIndicator(
          onRefresh: () => _load(reset: true, force: true),
          child: CustomScrollView(
            controller: _scroll,
            slivers: <Widget>[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 140,
                    childAspectRatio: 0.52,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 16,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final anime = _items[index];
                      final String heroTag = '$_heroPrefix-$index';
                      return AnimeCard(
                        anime: anime,
                        width: double.infinity,
                        // 网格单元最大 140 宽，用它算封面解码尺寸（width 是 infinity）。
                        decodeWidth: 140,
                        heroTag: heroTag,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DetailPage(animeId: anime.id, summary: anime, heroTag: heroTag),
                          ),
                        ),
                      );
                    },
                    childCount: _items.length,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                    child: _loadingMore
                        ? const LoadingIndicator(size: 22)
                        : Text(
                            _items.length >= _total ? '共 $_total 部，已到底' : '上拉加载更多',
                            style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: child,
    );
  }

  Future<void> _pickCategory() async {
    final zone = _zone;
    if (zone == null) return;
    final options = <String?>[null, ...zone.categories];
    final picked = await showModalBottomSheet<String?>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: <Widget>[
          for (final option in options)
            ListTile(
              title: Text(option ?? '全部分类'),
              trailing: option == _category ? const Icon(Icons.check_rounded) : null,
              selected: option == _category,
              onTap: () => Navigator.of(context).pop(option),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (picked == _category) return;
    setState(() => _category = picked);
    await _load(reset: true);
  }

  void _openRanking() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const RankingPage()),
    );
  }

  Future<void> _pickSort() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: <Widget>[
          for (final key in Zone.sorts)
            ListTile(
              title: Text(Zone.sortLabels[key] ?? key),
              trailing: key == _orderBy ? const Icon(Icons.check_rounded) : null,
              selected: key == _orderBy,
              onTap: () => Navigator.of(context).pop(key),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (picked == null || picked == _orderBy) return;
    setState(() => _orderBy = picked);
    await _load(reset: true);
  }

  Future<void> _pickYear() async {
    final zone = _zone;
    if (zone == null) return;
    final options = <String?>[null, ...zone.years.take(30)];
    final picked = await showModalBottomSheet<String?>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: <Widget>[
          for (final option in options)
            ListTile(
              title: Text(option ?? '全部年份'),
              trailing: option == _year ? const Icon(Icons.check_rounded) : null,
              selected: option == _year,
              onTap: () => Navigator.of(context).pop(option),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (picked == _year) return;
    setState(() => _year = picked);
    await _load(reset: true);
  }
}
