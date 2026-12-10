import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import '../widgets/loading_indicator.dart';
import 'detail_page.dart';

/// 搜索：/videos/search?q=&page=&page_size=
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<AnimeSummary> _items = <AnimeSummary>[];

  /// 本页每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';

  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  String _keyword = '';
  int _page = 1;
  bool _hasMore = false;

  /// 请求代次：每发起一次新搜索就自增，晚到的旧结果据此丢弃。
  int _reqSeq = 0;

  static const int _pageSize = 24;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) {
        _loadMore();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _search(String keyword) async {
    final q = keyword.trim();
    if (q.isEmpty) return;
    final int seq = ++_reqSeq;
    setState(() {
      _loading = true;
      _error = null;
      _keyword = q;
      _page = 1;
      _items.clear();
    });
    try {
      final result = await apiOf(context).search(q, page: 1, pageSize: _pageSize);
      // 期间又发起过新搜索：这次结果是旧的，丢弃。
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        _items
          ..clear()
          ..addAll(result.items);
        _hasMore = result.items.length < result.total;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    final int seq = _reqSeq;
    final String keyword = _keyword;
    final int next = _page + 1;
    setState(() => _loadingMore = true);
    try {
      final result = await apiOf(context).search(keyword, page: next, pageSize: _pageSize);
      // 翻页期间换了关键词 / 重新搜索：这一页属于旧查询，丢弃。
      if (!mounted) return;
      if (seq != _reqSeq) {
        setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        _page = next;
        _items.addAll(result.items);
        _hasMore = _items.length < result.total && result.items.isNotEmpty;
        _loadingMore = false;
      });
    } on ApiException {
      if (mounted && seq == _reqSeq) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: _search,
            decoration: InputDecoration(
              hintText: '搜索番剧…',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              isDense: true,
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHigh,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => _search(_controller.text),
            child: const Text('搜索'),
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const CoverGridSkeleton(
        key: ValueKey<String>('skeleton'),
        padding: EdgeInsets.all(16),
      );
    }
    if (_error != null) {
      return ErrorView(
        key: const ValueKey<String>('error'),
        message: _error!,
        onRetry: () => _search(_keyword),
      );
    }
    if (_keyword.isEmpty) {
      return const EmptyView(
        key: ValueKey<String>('prompt'),
        message: '输入关键词开始搜索',
        icon: Icons.search_rounded,
      );
    }
    if (_items.isEmpty) {
      return EmptyView(
        key: ValueKey<String>('empty-$_keyword'),
        message: '没有找到「$_keyword」相关的番剧',
      );
    }
    return FadeOnChange(
      key: const ValueKey<String>('results'),
      trigger: _keyword,
      child: GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 140,
          childAspectRatio: 0.52,
          crossAxisSpacing: 12,
          mainAxisSpacing: 16,
        ),
        itemCount: _items.length + (_loadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _items.length) {
            return const Center(child: Padding(padding: EdgeInsets.all(8), child: LoadingIndicator(size: 20)));
          }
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
      ),
    );
  }
}
