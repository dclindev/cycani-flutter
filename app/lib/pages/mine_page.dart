import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/pressable.dart';
import 'about_page.dart';
import 'appearance_settings_page.dart';
import 'favorites_page.dart';
import 'history_page.dart';
import 'playback_settings_page.dart';
import 'storage_page.dart';
import 'login_page.dart';
import 'settings_page.dart';

/// 我的：版式对齐 Kazumi —— 大标题 + 右上「设置」胶囊、观看足迹大卡、
/// 历史/追番两快捷卡，下面按「内容与偏好」「数据与应用」分组。
class MinePage extends StatefulWidget {
  const MinePage({super.key});

  @override
  State<MinePage> createState() => _MinePageState();
}

class _MinePageState extends State<MinePage> {
  static const String _historyKey = 'user.histories';
  static const String _favoriteKey = 'user.favorites';

  List<Map<String, dynamic>> _histories = const <Map<String, dynamic>>[];
  int _favoriteCount = 0;
  bool _loading = false;
  bool? _lastLoggedIn;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final loggedIn = watchSession(context).isLoggedIn;
    if (_lastLoggedIn != loggedIn) {
      _lastLoggedIn = loggedIn;
      _load();
    }
  }

  Future<void> _load({bool force = false}) async {
    final session = readSession(context);
    if (!session.isLoggedIn) {
      if (mounted) {
        setState(() {
          _histories = const <Map<String, dynamic>>[];
          _favoriteCount = 0;
        });
      }
      return;
    }
    // 下拉刷新要真的重新请求，别被 1 分钟的缓存挡回来。
    if (force) {
      CatalogCache.instance.invalidate(_historyKey);
      CatalogCache.instance.invalidate(_favoriteKey);
    }
    setState(() => _loading = true);
    try {
      final histories = await CatalogCache.instance.remember<List<Map<String, dynamic>>>(
        _historyKey,
        () => session.api.histories(pageSize: 60),
        ttl: const Duration(minutes: 1),
      );
      final favorites = await CatalogCache.instance.remember<List<AnimeSummary>>(
        _favoriteKey,
        () => session.api.favorites(),
        ttl: const Duration(minutes: 1),
      );
      if (!mounted) return;
      setState(() {
        _histories = histories;
        _favoriteCount = favorites.length;
        _loading = false;
      });
    } on ApiException {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _watchedVideos => _histories.map((e) => e['video_id']).whereType<int>().toSet().length;

  int get _watchedEpisodes => _histories.length;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = watchSession(context);
    final loggedIn = session.isLoggedIn;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _load(force: true),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('我的', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  _SettingsPill(onTap: () => _open(const SettingsPage())),
                ],
              ),
              const SizedBox(height: 16),
              if (loggedIn && session.user != null)
                _AccountRow(user: session.user!, onLogout: () async {
                  await readSession(context).logout();
                  if (mounted) await _load();
                })
              else
                _LoginCard(onLogin: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<bool>(builder: (_) => const LoginPage()),
                  );
                  if (mounted) await _load();
                }),
              const SizedBox(height: 14),
              _FootprintCard(
                videos: _watchedVideos,
                episodes: _watchedEpisodes,
                favorites: _favoriteCount,
                loading: _loading,
                loggedIn: loggedIn,
                onTap: () => _open(const HistoryPage()),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _QuickCard(
                      icon: Icons.history_rounded,
                      title: '历史记录',
                      subtitle: _histories.isEmpty ? '暂无观看记录' : '${_histories.length} 条记录',
                      onTap: () => _open(const HistoryPage()),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _QuickCard(
                      icon: Icons.favorite_rounded,
                      title: '我的追番',
                      subtitle: _favoriteCount == 0 ? '还没有追番' : '$_favoriteCount 部在追',
                      onTap: () => _open(const FavoritesPage()),
                    ),
                  ),
                ],
              ),
              _groupTitle(theme, '内容与偏好'),
              _card(theme, <Widget>[
                _item(
                  theme,
                  icon: Icons.palette_rounded,
                  title: '外观设置',
                  subtitle: '深色模式、配色方案、动态取色',
                  onTap: () => _open(const AppearanceSettingsPage()),
                ),
                _item(
                  theme,
                  icon: Icons.play_circle_fill_rounded,
                  title: '播放设置',
                  subtitle: '默认倍速、自动连播、默认弹幕',
                  onTap: () => _open(const PlaybackSettingsPage()),
                ),
              ]),
              _groupTitle(theme, '数据与应用'),
              _card(theme, <Widget>[
                _item(
                  theme,
                  icon: Icons.storage_rounded,
                  title: '存储与日志',
                  subtitle: '缓存占用与错误日志',
                  onTap: () => _open(const StoragePage()),
                ),
                _item(
                  theme,
                  icon: Icons.info_outline_rounded,
                  title: '关于',
                  subtitle: '版本 $kAppVersionName · 数据来自 cycani.org',
                  onTap: () => _open(const AboutPage()),
                ),
              ]),
              const SizedBox(height: 16),
              Center(
                child: Text(
                  '第三方客户端 · UI 参考 Kazumi',
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }


  Widget _groupTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _card(ThemeData theme, List<Widget> children) {
    // 用 Material 打底，ListTile 的水波纹才能画在卡片表面上（否则被背景盖住）
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _item(
    ThemeData theme, {
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: theme.colorScheme.onSurfaceVariant),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle, style: theme.textTheme.labelSmall),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

class _SettingsPill extends StatelessWidget {
  final VoidCallback onTap;

  const _SettingsPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PressableCard(
      onTap: onTap,
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(999),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.tune_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text('设置', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _LoginCard extends StatelessWidget {
  final Future<void> Function() onLogin;

  const _LoginCard({required this.onLogin});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            kBrandColor.withValues(alpha: 0.22),
            kBrandAccent.withValues(alpha: 0.18),
          ],
        ),
      ),
      child: Row(
        children: <Widget>[
          CircleAvatar(
            radius: 24,
            backgroundColor: theme.colorScheme.surfaceContainerHigh,
            child: const Icon(Icons.person_outline_rounded),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('未登录', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  '登录 cycani.org 账号即可观看与同步',
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          FilledButton(onPressed: onLogin, child: const Text('登录')),
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  final UserInfo user;
  final Future<void> Function() onLogout;

  const _AccountRow({required this.user, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        CircleAvatar(
          radius: 22,
          backgroundColor: theme.colorScheme.surfaceContainerHigh,
          backgroundImage: user.avatarUrl.isEmpty ? null : NetworkImage(user.avatarUrl),
          child: user.avatarUrl.isEmpty ? Text(user.displayName.characters.first) : null,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(user.displayName, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(
                '@${user.username}',
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        TextButton(onPressed: onLogout, child: const Text('退出登录')),
      ],
    );
  }
}

/// 观看足迹：两列统计（看过番剧 / 观看集数），点击进历史。
class _FootprintCard extends StatelessWidget {
  final int videos;
  final int episodes;
  final int favorites;
  final bool loading;
  final bool loggedIn;
  final VoidCallback onTap;

  const _FootprintCard({
    required this.videos,
    required this.episodes,
    required this.favorites,
    required this.loading,
    required this.loggedIn,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PressableCard(
      onTap: onTap,
      color: theme.colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(20),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.workspace_premium_rounded, size: 26, color: theme.colorScheme.onPrimaryContainer),
              const SizedBox(width: 8),
              Text(
                '观看足迹',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              const Spacer(),
              if (loading)
                LoadingIndicator(size: 16, color: theme.colorScheme.onPrimaryContainer),
              if (favorites > 0)
                Text(
                  '追番 $favorites',
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onPrimaryContainer),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _Stat(
                  value: loggedIn ? '$videos' : '0',
                  label: '看过番剧',
                  color: theme.colorScheme.onPrimaryContainer,
                  big: theme.textTheme.displaySmall,
                ),
              ),
              Container(
                width: 1,
                height: 44,
                color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.25),
              ),
              Expanded(
                child: _Stat(
                  value: loggedIn ? '$episodes' : '0',
                  label: '观看集数',
                  color: theme.colorScheme.onPrimaryContainer,
                  big: theme.textTheme.displaySmall,
                ),
              ),
            ],
          ),
          if (!loggedIn)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '登录后开始累计',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.8),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  final TextStyle? big;

  const _Stat({required this.value, required this.label, required this.color, this.big});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Text(value, style: big?.copyWith(color: color, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
      ],
    );
  }
}

class _QuickCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuickCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PressableCard(
      onTap: onTap,
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
              const Spacer(),
              Icon(Icons.arrow_forward_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
          const SizedBox(height: 18),
          Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
