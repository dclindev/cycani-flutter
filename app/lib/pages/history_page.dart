// 观看历史：仿 Kazumi 的版式 —— 标题 + 编辑（铅笔）、搜索框、筛选胶囊、
// 「共 N 条记录」、按日期分组、横排卡片（封面 / 标题 / 集数 / 在线·来源·时间 / 播放圆钮）。
// 删除：左滑删除、编辑模式多选删除；都调 /user/histories/batch-delete。

import 'package:flutter/material.dart';

import '../app_route_observer.dart';
import '../app_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../widgets/common.dart';
import '../widgets/loading_indicator.dart';
import 'detail_page.dart';
import 'login_page.dart';

enum _Filter { all, online }

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  static const String _cacheKey = 'user.histories';
  static const bool _debugProgress = bool.fromEnvironment('RESUME_HUD');

  List<Map<String, dynamic>>? _items;
  final Set<int> _selected = <int>{};
  bool _loading = true;
  bool _editing = false;
  String? _error;
  String _query = '';
  _Filter _filter = _Filter.all;
  final TextEditingController _searchCtrl = TextEditingController();

  /// 是否被别的整页路由（比如从历史点进播放页）盖住过，用于回到本页时刷新。
  bool _wasCovered = false;

  @override
  void initState() {
    super.initState();
    AppRouteObserver.instance.topRoute.addListener(_onTopRouteChanged);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _wasCovered = _coveredByOtherPage();
  }

  /// 从播放页等子页面返回时，进度/排序可能已经变了，重新拉一次。
  void _onTopRouteChanged() {
    if (!mounted) return;
    final bool covered = _coveredByOtherPage();
    if (_wasCovered && !covered) {
      _load(force: true);
    }
    _wasCovered = covered;
  }

  bool _coveredByOtherPage() {
    final Route<dynamic>? route = ModalRoute.of(context);
    final Route<dynamic>? top = AppRouteObserver.instance.topRoute.value;
    return top != null && !identical(top, route);
  }

  @override
  void dispose() {
    AppRouteObserver.instance.topRoute.removeListener(_onTopRouteChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    final session = readSession(context);
    if (!session.isLoggedIn) {
      setState(() {
        _loading = false;
        _items = const <Map<String, dynamic>>[];
      });
      return;
    }
    if (force) CatalogCache.instance.invalidate(_cacheKey);
    final cached = CatalogCache.instance.peek<List<Map<String, dynamic>>>(_cacheKey);
    if (cached != null) {
      setState(() {
        _items = cached;
        _loading = false;
      });
    } else {
      setState(() => _loading = _items == null);
    }
    try {
      final list = await CatalogCache.instance.remember<List<Map<String, dynamic>>>(
        _cacheKey,
        () => session.api.histories(pageSize: 60),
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

  // ---------------------------------------------------------------- 数据整形

  int? _videoIdOf(Map<String, dynamic> item) {
    final video = item['video'];
    final id = item['video_id'] ?? (video is Map ? video['id'] : null);
    return id is int ? id : null;
  }

  String _titleOf(Map<String, dynamic> item) {
    final video = item['video'];
    return video is Map ? (video['title']?.toString() ?? '未知番剧') : '未知番剧';
  }

  String _coverOf(Map<String, dynamic> item) {
    final video = item['video'];
    return video is Map ? (video['cover_url']?.toString() ?? '') : '';
  }

  /// 已看毫秒数。站点这个字段是毫秒（Web 端上报 currentTime * 1000）。
  int _progressMsOf(Map<String, dynamic> item) {
    final dynamic raw = item['progress'];
    return raw is num ? raw.round() : 0;
  }

  /// 这一集总毫秒数。站点没给（0）时不知道总长，进度条就画不出来。
  int _durationMsOf(Map<String, dynamic> item) {
    final dynamic raw = item['duration'];
    return raw is num ? raw.round() : 0;
  }

  /// 已看百分比 0–100；总长未知时为 null。
  double? _percentOf(Map<String, dynamic> item) {
    final int duration = _durationMsOf(item);
    if (duration <= 0) return null;
    return (_progressMsOf(item) / duration * 100).clamp(0, 100).toDouble();
  }

  /// 「12:06 / 24:00」；总长未知时只显示已看时长，没看过则显示「刚开始」。
  String _progressLabel(Map<String, dynamic> item) {
    final int progress = _progressMsOf(item);
    final int duration = _durationMsOf(item);
    if (duration > 0) {
      if (progress >= duration * 0.96) return '已看完';
      return '${_clock(progress)} / ${_clock(duration)}';
    }
    return progress > 0 ? '已看 ${_clock(progress)}' : '刚开始';
  }

  static String _clock(int ms) {
    final int total = (ms / 1000).floor();
    final int hours = total ~/ 3600;
    final int minutes = (total % 3600) ~/ 60;
    final int seconds = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
  }

  DateTime? _timeOf(Map<String, dynamic> item) {
    final raw = item['update_time'];
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString())?.toLocal();
  }

  List<Map<String, dynamic>> get _filtered {
    final all = _items ?? const <Map<String, dynamic>>[];
    final q = _query.trim();
    return all.where((item) {
      if (_filter == _Filter.online && _videoIdOf(item) == null) return false;
      if (q.isEmpty) return true;
      return _titleOf(item).toLowerCase().contains(q.toLowerCase());
    }).toList();
  }

  /// 今天 / 昨天 / 本周 / 更早
  String _groupOf(DateTime? time) {
    if (time == null) return '更早';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return '今天';
    if (diff == 1) return '昨天';
    if (diff < 7) return '本周';
    return '更早';
  }

  List<({String label, List<Map<String, dynamic>> items})> get _grouped {
    const order = <String>['今天', '昨天', '本周', '更早'];
    final bucket = <String, List<Map<String, dynamic>>>{};
    for (final item in _filtered) {
      bucket.putIfAbsent(_groupOf(_timeOf(item)), () => <Map<String, dynamic>>[]).add(item);
    }
    return <({String label, List<Map<String, dynamic>> items})>[
      for (final label in order)
        if ((bucket[label] ?? const <Map<String, dynamic>>[]).isNotEmpty)
          (label: label, items: bucket[label]!),
    ];
  }

  // ---------------------------------------------------------------- 删除

  Future<void> _deleteOne(Map<String, dynamic> item) async {
    final videoId = _videoIdOf(item);
    if (videoId == null) return;
    final previous = List<Map<String, dynamic>>.of(_items ?? const <Map<String, dynamic>>[]);
    setState(() => _items = previous.where((e) => _videoIdOf(e) != videoId).toList());
    try {
      await readSession(context).api.deleteHistories(<int>[videoId]);
      CatalogCache.instance.invalidate(_cacheKey);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _items = previous);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败：${e.message}')));
    }
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final previous = List<Map<String, dynamic>>.of(_items ?? const <Map<String, dynamic>>[]);
    final ids = Set<int>.of(_selected);
    setState(() {
      _items = previous.where((e) => !ids.contains(_videoIdOf(e))).toList();
      _selected.clear();
      _editing = false;
    });
    try {
      await readSession(context).api.deleteHistories(ids.toList());
      CatalogCache.instance.invalidate(_cacheKey);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _items = previous);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败：${e.message}')));
    }
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = watchSession(context);
    final items = _filtered;
    return Scaffold(
      appBar: AppBar(
        title: Text(_selected.isEmpty ? '历史记录' : '已选 ${_selected.length} 条'),
        actions: <Widget>[
          if (_selected.isNotEmpty)
            TextButton(
              onPressed: _deleteSelected,
              child: const Text('删除'),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(
                tooltip: _editing ? '完成' : '编辑',
                onPressed: () => setState(() {
                  _editing = !_editing;
                  if (!_editing) _selected.clear();
                }),
                icon: Icon(_editing ? Icons.done_rounded : Icons.edit_outlined),
              ),
            ),
        ],
      ),
      body: !session.isLoggedIn
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                const EmptyView(message: '登录后可查看观看历史', icon: Icons.history_rounded),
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
          : Column(
              children: <Widget>[
                _searchField(theme),
                _filterRow(theme, items.length),
                Expanded(child: _body(theme, items)),
              ],
            ),
    );
  }

  Widget _searchField(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (v) => setState(() => _query = v),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索番剧、别名或来源',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _query = '');
                  },
                ),
          filled: true,
          fillColor: theme.colorScheme.surfaceContainerHigh,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.6),
          ),
        ),
      ),
    );
  }

  Widget _filterRow(ThemeData theme, int count) {
    Widget chip(String label, _Filter value) {
      final selected = _filter == value;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilterChip(
          selected: selected,
          showCheckmark: selected,
          label: Text(label),
          onSelected: (_) => setState(() => _filter = value),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(children: <Widget>[chip('全部', _Filter.all), chip('在线', _Filter.online)]),
          const SizedBox(height: 6),
          Text(
            '共 $count 条记录',
            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// 观看进度：细条 + 右侧「已看 / 总长」。总长未知（站点没给 duration）时只显示文字。
  Widget _progressBar(ThemeData theme, Map<String, dynamic> item) {
    final double? percent = _percentOf(item);
    final String label = _progressLabel(item);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (percent != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: percent / 100,
                minHeight: 3,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
          const SizedBox(height: 3),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ),
              if (percent != null)
                Text(
                  '${percent.round()}%',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme, List<Map<String, dynamic>> items) {
    if (_loading) return const Center(child: LoadingIndicator());
    // 已经有缓存内容时不要用错误屏盖掉它：后台刷新失败就继续显示手里的列表。
    if (_error != null && items.isEmpty) {
      return ErrorView(message: _error!, onRetry: () => _load(force: true));
    }
    if (items.isEmpty) {
      return const EmptyView(message: '还没有观看记录', icon: Icons.history_rounded);
    }
    final groups = _grouped;
    return RefreshIndicator(
      onRefresh: () => _load(force: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (final group in groups) ...<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
              child: Row(
                children: <Widget>[
                  Text(group.label, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text(
                    '${group.items.length} 条',
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            for (final item in group.items) _card(theme, item),
          ],
        ],
      ),
    );
  }

  Widget _card(ThemeData theme, Map<String, dynamic> item) {
    final videoId = _videoIdOf(item);
    final selected = videoId != null && _selected.contains(videoId);
    final time = _timeOf(item);
    final timeText = time == null
        ? ''
        : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    final sectionTitle = item['section_title']?.toString() ?? '';

    final card = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: selected ? Border.all(color: theme.colorScheme.primary, width: 1.6) : null,
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 88,
            height: 88,
            child: CoverImage(
              url: _coverOf(item),
              logicalWidth: 88,
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _titleOf(item),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  sectionTitle.isEmpty ? '继续观看' : sectionTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                Text(
                  <String>[
                    '在线',
                    '次元城',
                    if (timeText.isNotEmpty) timeText,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                _progressBar(theme, item),
                if (_debugProgress)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'p=${item['progress']} d=${item['duration']} sid=${item['section_id']}',
                      maxLines: 1,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 10),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (_editing)
            Icon(
              selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              color: selected ? theme.colorScheme.primary : theme.colorScheme.outline,
            )
          else
            IconButton.filledTonal(
              tooltip: '继续观看',
              onPressed: videoId == null
                  ? null
                  : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => DetailPage(animeId: videoId)),
                      ),
              icon: const Icon(Icons.play_arrow_rounded),
              style: IconButton.styleFrom(
                backgroundColor: theme.colorScheme.primaryContainer,
                foregroundColor: theme.colorScheme.onPrimaryContainer,
              ),
            ),
        ],
      ),
    );

    if (_editing) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: videoId == null
              ? null
              : () => setState(() {
                    if (selected) {
                      _selected.remove(videoId);
                    } else {
                      _selected.add(videoId);
                    }
                  }),
          child: card,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Dismissible(
        key: ValueKey('history-${videoId ?? item.hashCode}-${item['section_id'] ?? 0}'),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 22),
          decoration: BoxDecoration(
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Icon(Icons.delete_outline_rounded, color: theme.colorScheme.onErrorContainer),
        ),
        onDismissed: (_) => _deleteOne(item),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: videoId == null
              ? null
              : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => DetailPage(animeId: videoId)),
                  ),
          onLongPress: () => setState(() {
            _editing = true;
            if (videoId != null) _selected.add(videoId);
          }),
          child: card,
        ),
      ),
    );
  }
}
