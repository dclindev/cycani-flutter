import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';
import '../widgets/common.dart';
import '../widgets/loading_indicator.dart';
import 'detail_page.dart';
import 'login_page.dart';

/// 我的追番：/user/favorites（需登录）。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  static const String _cacheKey = 'user.favorites';

  /// 本页每张封面一个 Hero tag，带页面前缀，避免跨页重复匹配。
  late final String _heroPrefix = 'hero-${identityHashCode(this)}';

  List<AnimeSummary>? _items;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    final session = readSession(context);
    if (!session.isLoggedIn) {
      if (mounted) {
        setState(() {
          _items = const <AnimeSummary>[];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    if (force) CatalogCache.instance.invalidate(_cacheKey);
    final cached = CatalogCache.instance.peek<List<AnimeSummary>>(_cacheKey);
    if (cached != null) {
      setState(() {
        _items = cached;
        _loading = false;
      });
    } else {
      setState(() => _loading = _items == null);
    }
    try {
      final list = await CatalogCache.instance.remember<List<AnimeSummary>>(
        _cacheKey,
        () => apiOf(context).favorites(),
        ttl: const Duration(minutes: 1),
      );
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool loggedIn = watchSession(context).isLoggedIn;
    return Scaffold(
      appBar: AppBar(title: const Text('我的追番')),
      body: !loggedIn
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                const EmptyView(message: '登录后可查看我的追番', icon: Icons.favorite_border_rounded),
                FilledButton(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<bool>(builder: (_) => const LoginPage()),
                    );
                    if (!mounted) return;
                    _load(force: true);
                  },
                  child: const Text('去登录'),
                ),
              ],
            )
          : _loading
          ? const Center(child: LoadingIndicator())
          : _error != null
              ? ErrorView(message: _error!, onRetry: () => _load(force: true))
              : (_items == null || _items!.isEmpty)
                  ? const EmptyView(message: '还没有追番，去详情页点个心吧', icon: Icons.favorite_border_rounded)
                  : RefreshIndicator(
                      onRefresh: () => _load(force: true),
                      child: GridView.builder(
                        padding: const EdgeInsets.all(16),
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 140,
                          childAspectRatio: 0.52,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 16,
                        ),
                        itemCount: _items!.length,
                        itemBuilder: (context, index) {
                          final anime = _items![index];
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
                    ),
    );
  }
}
