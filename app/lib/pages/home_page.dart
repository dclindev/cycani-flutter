import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/cover_provider.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import '../widgets/pressable.dart';
import 'category_page.dart';
import 'detail_page.dart';
import 'history_page.dart';
import 'search_page.dart';

/// 首页 / 推荐：数据来自 /index/recommend，返回若干区块（TV番组、剧场版…）。
/// 顶部焦点位为满宽单卡轮播：标题压在图片底部，页点指示器叠在卡内底部居中。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => HomePageState();
}

class HomePageState extends State<HomePage> with AutomaticKeepAliveClientMixin {
  static const String _cacheKey = 'home.recommend';

  /// 本页每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';

  late Future<List<RecommendBlock>> _future;
  List<RecommendBlock>? _data;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final cached = CatalogCache.instance.peek<List<RecommendBlock>>(_cacheKey);
    if (cached != null) _data = cached;
    _future = _load();
  }

  Future<List<RecommendBlock>> _load() async {
    // 闭包可能被磁盘缓存的「后台刷新」延迟执行，届时页面可能已销毁，
    // 所以先把 api 取出来，闭包里不要再碰 context。
    final api = apiOf(context);
    final blocks = await CatalogCache.instance.remember<List<RecommendBlock>>(
      _cacheKey,
      () => api.recommend(),
      encode: _encodeBlocks,
      decode: _decodeBlocks,
      // 冷启动先拿磁盘里的上次结果，网络回来后再替换一次。
      onUpdate: (List<RecommendBlock> value) {
        if (!mounted) return;
        setState(() {
          _data = value;
          _future = Future<List<RecommendBlock>>.value(value);
        });
      },
    );
    if (mounted) setState(() => _data = blocks);
    return blocks;
  }

  static Object? _encodeBlocks(List<RecommendBlock> blocks) =>
      <Map<String, dynamic>>[for (final RecommendBlock block in blocks) block.toJson()];

  static List<RecommendBlock> _decodeBlocks(Object? json) {
    if (json is! List) throw const FormatException('推荐缓存格式不对');
    return <RecommendBlock>[
      for (final Object? item in json)
        if (item is Map<String, dynamic>) RecommendBlock.fromJson(item),
    ];
  }

  Future<void> _refresh() async {
    CatalogCache.instance.invalidate(_cacheKey);
    final future = _load();
    setState(() => _future = future);
    await future.catchError((Object _) => _data ?? const <RecommendBlock>[]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: <Widget>[
              SliverAppBar(
                pinned: true,
                titleSpacing: 20,
                // 顶栏用不透明底色，否则标题会压在轮播图上（滚动/无图时尤其明显）
                backgroundColor: theme.scaffoldBackgroundColor,
                surfaceTintColor: Colors.transparent,
                scrolledUnderElevation: 0,
                title: Row(
                  children: <Widget>[
                    Text(
                      '次元城',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '动画',
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
                actions: <Widget>[
                  IconButton(
                    tooltip: '观看历史',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const HistoryPage()),
                    ),
                    icon: const Icon(Icons.history_rounded),
                  ),
                  IconButton(
                    tooltip: '搜索',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const SearchPage()),
                    ),
                    icon: const Icon(Icons.search_rounded),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              SliverToBoxAdapter(
                child: FutureBuilder<List<RecommendBlock>>(
                  future: _future,
                  builder: (context, snapshot) {
                    final blocks = snapshot.data ?? _data;
                    final Widget content;
                    if (blocks == null) {
                      if (snapshot.hasError) {
                        content = SizedBox(
                          key: const ValueKey<String>('error'),
                          height: 420,
                          child: ErrorView(
                            message: snapshot.error is ApiException
                                ? (snapshot.error as ApiException).message
                                : '加载失败，请检查网络',
                            onRetry: _refresh,
                          ),
                        );
                      } else {
                        content = const _HomeSkeleton(key: ValueKey<String>('skeleton'));
                      }
                    } else if (blocks.isEmpty) {
                      content = const SizedBox(
                        key: ValueKey<String>('empty'),
                        height: 380,
                        child: EmptyView(message: '暂无推荐内容'),
                      );
                    } else {
                      content = Column(
                        key: const ValueKey<String>('content'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          _HeroCarousel(
                            videos: blocks.first.videos.take(8).toList(),
                            heroPrefix: _heroPrefix,
                          ),
                          for (var i = 0; i < blocks.length; i++)
                            _BlockRow(block: blocks[i], heroPrefix: _heroPrefix, blockIndex: i),
                          const SizedBox(height: 24),
                        ],
                      );
                    }
                    // 骨架屏 / 内容 / 空态之间淡入淡出，避免数据一到就硬闪。
                    return AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: content,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 焦点轮播（参考 Kazumi 首页那版）：
/// 满宽单卡 + 底部居中标题 + 叠在图片内的页点 + 5 秒自动播放，手指拖动时暂停。
class _HeroCarousel extends StatefulWidget {
  final List<AnimeSummary> videos;
  final String heroPrefix;

  const _HeroCarousel({required this.videos, required this.heroPrefix});

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  late final PageController _controller = PageController();
  Timer? _autoPlay;
  int _index = 0;
  bool _userInteracting = false;

  static const Duration _interval = Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant _HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 首页每次 build 都会 take(8).toList() 造一个新列表，不能按引用比较，
    // 否则每次父级重建都会把自动播放的计时器重置掉。
    if (_sameVideos(oldWidget.videos, widget.videos)) return;
    // 数据真的变了：当前下标可能越界，自动播放按新的列表长度重启。
    final int last = widget.videos.length - 1;
    final int next = _index > last ? (last < 0 ? 0 : last) : _index;
    if (next != _index) {
      _index = next;
      // 构建期间不能跳页，放到这一帧结束之后。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        _controller.jumpToPage(next);
      });
    }
    _startAutoPlay();
  }

  static bool _sameVideos(List<AnimeSummary> a, List<AnimeSummary> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _autoPlay?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _startAutoPlay() {
    _autoPlay?.cancel();
    if (widget.videos.length < 2) return;
    _autoPlay = Timer.periodic(_interval, (_) {
      if (!mounted || _userInteracting || !_controller.hasClients) return;
      // 切到别的 tab 后本页还在 IndexedStack 里活着，但 Ticker 已被关掉；
      // 这时别再发起翻页动画，省掉后台的布局/绘制。
      if (!TickerMode.valuesOf(context).enabled) return;
      final next = (_index + 1) % widget.videos.length;
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.videos.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: AspectRatio(
        aspectRatio: 2.05,
        child: Stack(
          children: <Widget>[
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification && notification.dragDetails != null) {
                  _userInteracting = true;
                } else if (notification is ScrollEndNotification) {
                  _userInteracting = false;
                }
                return false;
              },
              child: PageView.builder(
                controller: _controller,
                itemCount: widget.videos.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, index) => _HeroCard(
                  anime: widget.videos[index],
                  heroTag: '${widget.heroPrefix}-banner-$index',
                ),
              ),
            ),
            // 页点叠在图片内部底部居中（不拦截手势）
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: IgnorePointer(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    for (var i = 0; i < widget.videos.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i == _index ? Colors.white : Colors.white.withValues(alpha: 0.45),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  final AnimeSummary anime;
  final String heroTag;

  const _HeroCard({required this.anime, required this.heroTag});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 满幅轮播图按屏宽解码；源图常有 2912×4096，按原尺寸解一张就要 ~47MB。
    final int decodeWidth = coverDecodeWidth(
      MediaQuery.sizeOf(context).width,
      MediaQuery.devicePixelRatioOf(context),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (anime.coverUrl.isEmpty)
            ColoredBox(color: theme.colorScheme.surfaceContainerHigh)
          else
            // 恢复满幅横屏效果；裁切锚点略微上移，尽量保住人物头部而不是从中间裁。
            Hero(
              tag: heroTag,
              child: Image(
                image: CoverImageProvider(anime.coverUrl, cacheWidth: decodeWidth),
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.5),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) =>
                    ColoredBox(color: theme.colorScheme.surfaceContainerHigh),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.12),
                  Colors.black.withValues(alpha: 0.72),
                ],
                stops: const <double>[0.35, 0.68, 1],
              ),
            ),
          ),
          // 标题压在卡片底部居中，页点在其下方
          Positioned(
            left: 20,
            right: 20,
            bottom: 28,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  anime.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    shadows: const <Shadow>[
                      Shadow(blurRadius: 6, color: Colors.black54, offset: Offset(0, 1)),
                    ],
                  ),
                ),
                if (anime.remarks.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    <String>[
                      if (anime.year != null) '${anime.year}',
                      if (anime.area.isNotEmpty) anime.area,
                      '更新至 ${anime.remarks.split('|').first} 话',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(color: Colors.white70),
                  ),
                ],
              ],
            ),
          ),
          PressableCard(
            color: Colors.transparent,
            pressedScale: 0.985,
            borderRadius: BorderRadius.circular(18),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DetailPage(animeId: anime.id, summary: anime, heroTag: heroTag),
              ),
            ),
            child: const SizedBox.expand(),
          ),
        ],
      ),
    );
  }
}

class _BlockRow extends StatelessWidget {
  final RecommendBlock block;
  final String heroPrefix;
  final int blockIndex;

  const _BlockRow({required this.block, required this.heroPrefix, required this.blockIndex});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SectionHeader(
          title: block.name,
          subtitle: '${block.videos.length} 部',
          onMore: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CategoryPage(initialZoneId: block.zoneId),
            ),
          ),
        ),
        SizedBox(
          height: 214,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: block.videos.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final anime = block.videos[index];
              final String heroTag = '$heroPrefix-block-$blockIndex-$index';
              return AnimeCard(
                anime: anime,
                width: 118,
                heroTag: heroTag,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DetailPage(animeId: anime.id, summary: anime, heroTag: heroTag),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}


/// 首页骨架：一条焦点位 + 两组横向海报，和真实版式一致。
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 0, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: AspectRatio(aspectRatio: 2.05, child: SkeletonBlock(radius: 18)),
            ),
            const SizedBox(height: 20),
            const SkeletonLine(widthFactor: 0.3, height: 18),
            const SizedBox(height: 12),
            SizedBox(height: 200, child: _posterRow()),
            const SizedBox(height: 20),
            const SkeletonLine(widthFactor: 0.26, height: 18),
            const SizedBox(height: 12),
            SizedBox(height: 200, child: _posterRow()),
          ],
        ),
      ),
    );
  }

  Widget _posterRow() {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(right: 16),
      itemCount: 4,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (BuildContext context, int index) => const SizedBox(
        width: 118,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            AspectRatio(aspectRatio: 3 / 4, child: SkeletonBlock(radius: 14)),
            SizedBox(height: 6),
            SkeletonLine(widthFactor: 0.9, height: 10),
            SizedBox(height: 4),
            SkeletonLine(widthFactor: 0.5, height: 8),
          ],
        ),
      ),
    );
  }
}
