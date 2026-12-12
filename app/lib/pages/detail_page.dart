import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/cover_provider.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import 'player_page.dart';

/// 番剧详情：/videos/{id}。
/// 这里只负责「看什么、追不追」；选集与线路切换在播放页里做。
class DetailPage extends StatefulWidget {
  final int animeId;
  final AnimeSummary? summary;

  /// 从列表卡片点进来时用的 Hero tag；为空就不做封面飞入。
  final String? heroTag;

  const DetailPage({super.key, required this.animeId, this.summary, this.heroTag});

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this)..addListener(_onTabChanged);

  /// 本页「相关推荐」每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';

  AnimeDetail? _detail;
  List<AnimeSummary> _related = const <AnimeSummary>[];
  String? _error;
  bool _loading = true;
  bool _subscribed = false;
  bool _synopsisExpanded = false;
  int _tabIndex = 0;

  /// 追番状态的请求序号：用户手动点过之后，更早发出的查询结果直接丢掉。
  int _favoriteRevision = 0;

  final ScrollController _scroll = ScrollController();

  /// 头图是否已经收起：收起后顶栏淡入番剧名，图标从白色切回主题色。
  final ValueNotifier<bool> _collapsed = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncCollapsed);
    _load();
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncCollapsed);
    _scroll.dispose();
    _collapsed.dispose();
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  void _syncCollapsed() {
    if (!_scroll.hasClients) return;
    final double top = MediaQuery.paddingOf(context).top;
    // 头图 260 收缩到工具栏高度时就算收起。
    final bool collapsed = _scroll.offset > _kCoverHeight - kToolbarHeight - top - 16;
    if (_collapsed.value != collapsed) _collapsed.value = collapsed;
  }

  void _onTabChanged() {
    if (_tabs.index != _tabIndex) setState(() => _tabIndex = _tabs.index);
  }

  Future<void> _load() async {
    // 从降级页点重试时给出反馈：清掉旧错误，没拿到详情就重新显示骨架。
    if (mounted) {
      setState(() {
        _error = null;
        if (_detail == null) _loading = true;
      });
    }
    try {
      final api = apiOf(context);
      final detail = await CatalogCache.instance
          .remember<AnimeDetail>('detail.${widget.animeId}', () => api.detail(widget.animeId));
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
      // 详情接口不带追番状态，单独查一次；重新进详情时也能显示正确状态。
      unawaited(_refreshFavorite());
      api.recommendations(widget.animeId).then((list) {
        if (mounted) setState(() => _related = list);
      }).catchError((_) {});
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// 拉一次服务端的追番状态。播放器里也能追番 / 取消追番，回详情页要同步。
  Future<void> _refreshFavorite() async {
    final int revision = ++_favoriteRevision;
    try {
      final bool favorited = await apiOf(context).isFavorite(widget.animeId);
      if (!mounted || revision != _favoriteRevision) return;
      setState(() => _subscribed = favorited);
    } on ApiException {
      // 没登录 / 网络失败：保持当前显示，不影响其它内容。
    }
  }

  Future<void> _toggleSubscribe() async {
    final session = readSession(context);
    if (!session.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先在「我的」里登录')));
      return;
    }
    // 用户已经手动操作，作废还在路上的状态查询，避免被旧结果盖掉。
    _favoriteRevision++;
    try {
      if (_subscribed) {
        await session.api.removeFavorite(widget.animeId);
      } else {
        await session.api.setFavorite(widget.animeId);
      }
      if (!mounted) return;
      setState(() => _subscribed = !_subscribed);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_subscribed ? '已加入追番' : '已取消追番')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _play() async {
    final detail = _detail;
    if (detail == null) return;
    // 在这里先把 libmpv 加载好，别等播放页 initState 再同步加载（会卡住转场第一帧）。
    // 冷启动时 main() 不再加载它，省掉 22.8MB .so 的启动开销。
    MediaKit.ensureInitialized();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerPage(
          detail: detail,
          source: detail.sources.firstOrNull,
          startSectionId: detail.watchSectionId > 0 ? detail.watchSectionId : null,
          initialPosition: detail.watchSectionId > 0 && detail.watchProgress > 5
              ? Duration(seconds: detail.watchProgress.round())
              : null,
          resumeUpdatedAt: detail.watchUpdatedAt,
        ),
      ),
    );
    if (!mounted) return;
    // 播放器里可能追番 / 取消追番了，回来把按钮状态同步成服务端的样子。
    unawaited(_refreshFavorite());
    // 播放后服务端的续播集数和已看秒数变了：丢掉详情缓存（它按账号隔离），
    // 下次进详情 / 下拉刷新重新取，避免"继续观看"一直停在旧集数。
    // 服务端进度上报是异步的，这里不立刻重拉，免得抢在旧数据前面。
    CatalogCache.instance.invalidate('detail.${widget.animeId}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Scaffold(body: _DetailSkeleton());
    }
    final detail = _detail;
    if (detail == null) {
      // 断网 / 请求失败时，列表页已经把标题、封面这些摘要带过来了，先降级显示，
      // 不要用整屏错误把用户已有的信息也盖掉。
      final summary = widget.summary;
      if (summary != null) {
        return Scaffold(
          body: _OfflineDetail(
            summary: summary,
            message: _error ?? '详情加载失败',
            onRetry: _load,
            heroTag: widget.heroTag,
          ),
        );
      }
      return Scaffold(
        appBar: AppBar(),
        body: ErrorView(message: _error ?? '番剧不存在', onRetry: _load),
      );
    }
    final anime = detail.base;
    final cover = widget.summary?.coverUrl ?? anime.coverUrl;

    return Scaffold(
      body: CustomScrollView(
        controller: _scroll,
        slivers: <Widget>[
          _coverSliver(
            context,
            cover,
            heroTag: widget.heroTag,
            collapsed: _collapsed,
            title: anime.title,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    anime.title,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.2),
                  ),
                  if (detail.subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        detail.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                  _MetaLine(items: <_Meta>[
                    if (anime.score > 0)
                      _Meta(icon: Icons.star_rounded, text: anime.score.toStringAsFixed(1), highlight: true),
                    if (anime.year != null) _Meta(icon: Icons.event_outlined, text: '${anime.year}'),
                    if (anime.area.isNotEmpty) _Meta(icon: Icons.public_rounded, text: anime.area),
                    if (anime.version.isNotEmpty) _Meta(icon: Icons.movie_outlined, text: anime.version),
                  ]),
                  const SizedBox(height: 12),
                  // 连载状态 / 更新进度 / 热度收进一块浅色底，和上一行分开，降低拥挤感。
                  _MetaLine(
                    boxed: true,
                    items: <_Meta>[
                      _Meta(
                        icon: anime.completed ? Icons.check_circle_outline : Icons.play_circle_outline,
                        text: anime.completed ? '已完结' : '连载中',
                      ),
                      if (anime.remarks.isNotEmpty)
                        _Meta(icon: Icons.update_rounded, text: '更新至${anime.remarks.split('|').first}话'),
                      if (anime.total > 0) _Meta(icon: Icons.list_alt_rounded, text: '全${anime.total}话'),
                      if (anime.hits > 0)
                        _Meta(
                          icon: Icons.local_fire_department_outlined,
                          text: '${formatHits(anime.hits)}热度',
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: <Widget>[
                      Expanded(
                        flex: 4,
                        child: FilledButton.icon(
                          onPressed: _play,
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(
                            detail.watchSectionId > 0 ? '继续观看' : '开始观看',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: FilledButton.tonalIcon(
                          onPressed: _toggleSubscribe,
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          icon: Icon(_subscribed ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 18),
                          label: Text(
                            _subscribed ? '已追番' : '追番',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // 悬浮分段 tab：滚到下面时钉在顶部，切换简介 / 标签 / 制作人员不必再滚回去。
          SliverPersistentHeader(
            pinned: true,
            delegate: _FloatingTabHeader(theme: theme, controller: _tabs),
          ),
          SliverToBoxAdapter(child: _animatedTabBody(theme, detail)),
          if (_related.isNotEmpty) ...<Widget>[
            const SliverToBoxAdapter(child: SectionHeader(title: '相关推荐')),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 214,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _related.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final anime = _related[index];
                    final String heroTag = '$_heroPrefix-related-$index';
                    return AnimeCard(
                      anime: anime,
                      width: 112,
                      showMeta: true,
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
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ),
    );
  }

  /// 简介 / 标签 / 制作人员切换：内容淡入并轻微上移，高度变化交给 [AnimatedSize]，
  /// 避免整段信息区突然跳一下。
  Widget _animatedTabBody(ThemeData theme, AnimeDetail detail) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (Widget child, Animation<double> animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.015),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey<int>(_tabIndex),
          child: _buildTabBody(theme, detail),
        ),
      ),
    );
  }

  Widget _buildTabBody(ThemeData theme, AnimeDetail detail) {
    final anime = detail.base;
    switch (_tabIndex) {
      case 1:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: anime.tags.isEmpty
              ? Text('暂无标签', style: theme.textTheme.bodySmall)
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final tag in anime.tags)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(tag, style: theme.textTheme.labelMedium),
                      ),
                  ],
                ),
        );
      case 2:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            children: <Widget>[
              _CreditRow(label: '导演', value: detail.director),
              _CreditRow(label: '编剧', value: detail.writer),
              _CreditRow(label: '声优', value: detail.actors.join('、')),
              _CreditRow(label: '语言', value: detail.language),
              _CreditRow(label: '首播', value: detail.publishDate),
              _CreditRow(label: '原名', value: detail.subtitle),
            ],
          ),
        );
      default:
        final canToggle = anime.description.length > 90;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              GestureDetector(
                onTap: canToggle ? () => setState(() => _synopsisExpanded = !_synopsisExpanded) : null,
                behavior: HitTestBehavior.opaque,
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: canToggle && !_synopsisExpanded
                      ? Stack(
                          children: <Widget>[
                            Text(
                              anime.description.isEmpty ? '暂无简介' : anime.description,
                              maxLines: 5,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(height: 1.85, color: theme.colorScheme.onSurfaceVariant),
                            ),
                            // 收起时最后一行渐隐到页面底色，比直接省略号更明确「还有内容」。
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                child: Container(
                                  height: 36,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: <Color>[
                                        theme.scaffoldBackgroundColor.withValues(alpha: 0),
                                        theme.scaffoldBackgroundColor,
                                      ],
                                      stops: const <double>[0.08, 1],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      : Text(
                          anime.description.isEmpty ? '暂无简介' : anime.description,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(height: 1.85, color: theme.colorScheme.onSurfaceVariant),
                        ),
                ),
              ),
              // 展开/收起提示：文字 + 箭头，点整行都能切换
              if (canToggle)
                Center(
                  child: GestureDetector(
                    onTap: () => setState(() => _synopsisExpanded = !_synopsisExpanded),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 8, 28, 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            _synopsisExpanded ? '收起' : '展开',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          AnimatedRotation(
                            turns: _synopsisExpanded ? 0.5 : 0,
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOut,
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
    }
  }
}

class _Meta {
  final IconData icon;
  final String text;
  final bool highlight;

  const _Meta({required this.icon, required this.text, this.highlight = false});
}

/// 一排元信息：用细分隔线隔开，比纯间距更清爽。
/// [boxed] 为真时套一层浅色圆角底（连载状态 / 更新进度 / 热度那一行）。
class _MetaLine extends StatelessWidget {
  final List<_Meta> items;
  final bool boxed;

  const _MetaLine({required this.items, this.boxed = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    if (items.isEmpty) return const SizedBox.shrink();

    // 包装箱行（连载状态那一行）信息多、字号收紧一点，保证一行放得下。
    final double iconSize = boxed ? 14 : 15;
    final double iconGap = boxed ? 3 : 4;
    final double dividerGap = boxed ? 6 : 8;
    final TextStyle? textStyle = boxed ? theme.textTheme.labelSmall : theme.textTheme.labelMedium;

    final List<Widget> children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) {
        children.add(Container(
          width: 1,
          height: 12,
          margin: EdgeInsets.symmetric(horizontal: dividerGap),
          color: colors.outlineVariant.withValues(alpha: 0.5),
        ));
      }
      final _Meta item = items[i];
      final Color itemColor = item.highlight ? const Color(0xFFFFC857) : colors.onSurfaceVariant;
      children.add(Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(item.icon, size: iconSize, color: itemColor),
          SizedBox(width: iconGap),
          Text(
            item.text,
            style: textStyle?.copyWith(
              color: itemColor,
              fontWeight: item.highlight ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ));
    }

    final Widget row = Wrap(
      spacing: 0,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
    if (!boxed) return row;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      // 窄屏 / 大字号时宁可整体轻微缩小，也不让它折成两行。
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: row,
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  final String label;
  final String value;

  const _CreditRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 62,
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// 详情页的悬浮分段 tab：整条胶囊跟着滚动钉在顶部，内容从它下面穿过去。
class _FloatingTabHeader extends SliverPersistentHeaderDelegate {
  _FloatingTabHeader({required this.theme, required this.controller});

  final ThemeData theme;
  final TabController controller;

  static const double _height = 54;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final colors = theme.colorScheme;
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: TabBar(
              controller: controller,
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(999),
              ),
              indicatorAnimation: TabIndicatorAnimation.elastic,
              labelColor: colors.onPrimary,
              unselectedLabelColor: colors.onSurfaceVariant,
              labelStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
              unselectedLabelStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w500),
              splashBorderRadius: BorderRadius.circular(999),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.hovered) || states.contains(WidgetState.focused)
                    ? colors.primary.withValues(alpha: .08)
                    : null,
              ),
              tabs: const <Widget>[
                Tab(height: 40, text: '简介'),
                Tab(height: 40, text: '标签'),
                Tab(height: 40, text: '制作人员'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _FloatingTabHeader oldDelegate) =>
      oldDelegate.theme != theme || oldDelegate.controller != controller;
}

/// 详情页加载骨架：按真实版式铺头图、标题、meta、按钮、悬浮 tab 和正文占位，
/// 进页不再先闪一整屏空白。
class _DetailSkeleton extends StatefulWidget {
  const _DetailSkeleton();

  @override
  State<_DetailSkeleton> createState() => _DetailSkeletonState();
}

class _DetailSkeletonState extends State<_DetailSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color base = Theme.of(context).colorScheme.surfaceContainerHigh;

    Widget block({required double height, double? width, double radius = 8}) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(radius)),
      );
    }

    Widget line(double widthFactor) {
      return FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: widthFactor,
        child: block(height: 10, radius: 6),
      );
    }

    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(_c),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: <Widget>[
          block(height: _kCoverHeight, radius: 0),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                line(0.72),
                const SizedBox(height: 10),
                line(0.9),
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    block(height: 14, width: 56, radius: 999),
                    const SizedBox(width: 10),
                    block(height: 14, width: 44, radius: 999),
                    const SizedBox(width: 10),
                    block(height: 14, width: 64, radius: 999),
                  ],
                ),
                const SizedBox(height: 12),
                // 对应连载状态 / 更新进度那一整条浅色信息条
                Container(
                  width: double.infinity,
                  height: 34,
                  decoration: BoxDecoration(
                    color: base.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    Expanded(flex: 4, child: block(height: 48, radius: 999)),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: block(height: 48, radius: 999)),
                  ],
                ),
                const SizedBox(height: 18),
                block(height: 50, radius: 999),
                const SizedBox(height: 20),
                line(1),
                const SizedBox(height: 8),
                line(1),
                const SizedBox(height: 8),
                line(0.82),
                const SizedBox(height: 8),
                line(0.94),
                const SizedBox(height: 8),
                line(0.6),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const List<Shadow> _kIconShadows = <Shadow>[
  Shadow(color: Colors.black54, blurRadius: 6),
];

/// 详情页头图高度：比之前矮一些，让标题和内容更早进入视线。
const double _kCoverHeight = 220;

/// 详情页头图（正常页和降级页共用）：封面走磁盘缓存，底部渐隐到页面底色。
/// [collapsed] 非空时，顶栏的标题和图标颜色跟着头图收起状态切换。
Widget _coverSliver(
  BuildContext context,
  String cover, {
  String? heroTag,
  String? title,
  ValueListenable<bool>? collapsed,
}) {
  final ThemeData theme = Theme.of(context);
  // 头图是满幅的，按屏宽解码；列表卡片那张是另一种尺寸，
  // Hero 飞行用起点那张（见 coverHeroShuttle），落地后再换成这张高清图。
  final int decodeWidth = coverDecodeWidth(
    MediaQuery.sizeOf(context).width,
    MediaQuery.devicePixelRatioOf(context),
  );
  final Widget image = Image(
    image: CoverImageProvider(cover, cacheWidth: decodeWidth),
    fit: BoxFit.cover,
    gaplessPlayback: true,
    frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
      if (wasSynchronouslyLoaded || frame != null) return child;
      return ColoredBox(color: theme.colorScheme.surfaceContainerHigh);
    },
    errorBuilder: (_, _, _) => ColoredBox(color: theme.colorScheme.surfaceContainerHigh),
  );

  Widget buildAppBar(bool isCollapsed) {
    final Color iconColor = isCollapsed ? theme.colorScheme.onSurface : Colors.white;
    final List<Shadow>? iconShadows = isCollapsed ? null : _kIconShadows;
    return SliverAppBar(
      pinned: true,
      expandedHeight: _kCoverHeight,
      backgroundColor: theme.scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      leading: IconButton(
        tooltip: '返回',
        onPressed: () => Navigator.of(context).maybePop(),
        icon: Icon(Icons.arrow_back, color: iconColor, shadows: iconShadows),
      ),
      title: title == null
          ? null
          : AnimatedOpacity(
              opacity: isCollapsed ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
      flexibleSpace: FlexibleSpaceBar(
        background: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            cover.isEmpty
                ? ColoredBox(color: theme.colorScheme.surfaceContainerHigh)
                // 和列表卡片共用磁盘缓存 + 站点 Referer/UA，从列表进来时直接命中。
                : heroTag == null
                    ? image
                    : Hero(tag: heroTag, child: image),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.black.withValues(alpha: 0.28),
                    Colors.transparent,
                    theme.scaffoldBackgroundColor,
                  ],
                  stops: const <double>[0, 0.55, 1],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  final ValueListenable<bool>? listenable = collapsed;
  if (listenable == null) return buildAppBar(false);
  return ValueListenableBuilder<bool>(
    valueListenable: listenable,
    builder: (context, isCollapsed, _) => buildAppBar(isCollapsed),
  );
}

/// 详情接口失败时的降级页：标题 / 封面 / meta 用列表带过来的摘要先显示，
/// 正文区给一条错误提示和重试按钮，不再整屏空白。
class _OfflineDetail extends StatefulWidget {
  const _OfflineDetail({
    required this.summary,
    required this.message,
    required this.onRetry,
    this.heroTag,
  });

  final AnimeSummary summary;
  final String message;
  final VoidCallback onRetry;
  final String? heroTag;

  @override
  State<_OfflineDetail> createState() => _OfflineDetailState();
}

class _OfflineDetailState extends State<_OfflineDetail> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _collapsed = ValueNotifier<bool>(false);

  AnimeSummary get summary => widget.summary;
  String get message => widget.message;
  VoidCallback get onRetry => widget.onRetry;
  String? get heroTag => widget.heroTag;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncCollapsed);
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncCollapsed);
    _scroll.dispose();
    _collapsed.dispose();
    super.dispose();
  }

  void _syncCollapsed() {
    if (!_scroll.hasClients) return;
    final double top = MediaQuery.paddingOf(context).top;
    final bool collapsed = _scroll.offset > _kCoverHeight - kToolbarHeight - top - 16;
    if (_collapsed.value != collapsed) _collapsed.value = collapsed;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: CustomScrollView(
        controller: _scroll,
        slivers: <Widget>[
          _coverSliver(context, summary.coverUrl, heroTag: heroTag, collapsed: _collapsed),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    summary.title,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.2),
                  ),
                  const SizedBox(height: 14),
                  _MetaLine(items: <_Meta>[
                    if (summary.score > 0)
                      _Meta(icon: Icons.star_rounded, text: summary.score.toStringAsFixed(1), highlight: true),
                    if (summary.year != null) _Meta(icon: Icons.event_outlined, text: '${summary.year}'),
                    if (summary.area.isNotEmpty) _Meta(icon: Icons.public_rounded, text: summary.area),
                    if (summary.version.isNotEmpty) _Meta(icon: Icons.movie_outlined, text: summary.version),
                  ]),
                  const SizedBox(height: 12),
                  _MetaLine(
                    boxed: true,
                    items: <_Meta>[
                      _Meta(
                        icon: summary.completed ? Icons.check_circle_outline : Icons.play_circle_outline,
                        text: summary.completed ? '已完结' : '连载中',
                      ),
                      if (summary.remarks.isNotEmpty)
                        _Meta(icon: Icons.update_rounded, text: '更新至${summary.remarks.split('|').first}话'),
                      if (summary.total > 0) _Meta(icon: Icons.list_alt_rounded, text: '全${summary.total}话'),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(Icons.cloud_off_rounded, color: colors.onSurfaceVariant),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '详情没加载出来，先显示列表里的信息',
                                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                message,
                                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(onPressed: onRetry, child: const Text('重试')),
                      ],
                    ),
                  ),
                  if (summary.description.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 20),
                    Text(
                      summary.description,
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.7, color: colors.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: 28),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
