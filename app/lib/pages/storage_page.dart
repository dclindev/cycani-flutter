// 存储管理：展示磁盘上的封面缓存、播放缓存占用，可单独或全部清理。
// 图片内存 / 接口数据缓存不再展示（它们不是真正的存储占用），但「清理全部」时仍会一并清掉。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../data/catalog_cache.dart';
import '../player/media_proxy.dart';
import '../services/error_log.dart';
import 'error_log_page.dart';

class StoragePage extends StatefulWidget {
  const StoragePage({super.key});

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  int _coverBytes = 0;
  int _playbackBytes = 0;
  int _logBytes = 0;
  int _logLines = 0;
  bool _loading = true;

  /// 磁盘缓存的扫描序号：清理后重新扫描时，丢掉更早那次的结果。
  int _scanRevision = 0;

  @override
  void initState() {
    super.initState();
    _refreshSizes();
  }

  Future<void> _refreshSizes() async {
    final int revision = ++_scanRevision;
    setState(() => _loading = true);
    final int coverBytes = await _coverCacheBytes();
    final int playbackBytes = await playbackCacheBytes();
    final ErrorLogStats logStats = await ErrorLog.instance.stats();
    if (!mounted || revision != _scanRevision) return;
    setState(() {
      _coverBytes = coverBytes;
      _playbackBytes = playbackBytes;
      _logBytes = logStats.bytes;
      _logLines = logStats.lines;
      _loading = false;
    });
  }

  Future<int> _coverCacheBytes() async {
    try {
      final Directory base = await getTemporaryDirectory();
      final Directory dir = Directory('${base.path}/libCachedImageData');
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final FileSystemEntity entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) total += await entity.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  String _mb(int bytes) {
    if (bytes <= 0) return '0 MB';
    final double mb = bytes / (1024 * 1024);
    return mb < 0.1 ? '<0.1 MB' : '${mb.toStringAsFixed(1)} MB';
  }

  String _logSize(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _openLogs() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ErrorLogPage()),
    );
    if (mounted) await _refreshSizes();
  }

  Future<void> _clearCovers() async {
    final bool? ok = await _confirm(
      title: '清理封面缓存',
      message: '删除已缓存的番剧封面，下次浏览会重新下载。',
    );
    if (ok != true) return;
    await DefaultCacheManager().emptyCache();
    if (!mounted) return;
    await _refreshSizes();
    if (mounted) _toast('封面缓存已清理');
  }

  Future<void> _clearPlayback() async {
    final bool? ok = await _confirm(
      title: '清理播放缓存',
      message: '删除播放时预取的视频分片。只影响下次播放的起播速度，不影响观看记录。',
    );
    if (ok != true) return;
    await clearPlaybackCache();
    if (!mounted) return;
    await _refreshSizes();
    if (mounted) _toast('播放缓存已清理');
  }

  Future<void> _clearAll() async {
    final bool? ok = await _confirm(
      title: '清理全部缓存',
      message: '封面、播放预取、图片内存和接口数据缓存都会被清理，下次打开页面会重新加载。',
    );
    if (ok != true) return;
    await DefaultCacheManager().emptyCache();
    await clearPlaybackCache();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    CatalogCache.instance.invalidate();
    if (!mounted) return;
    await _refreshSizes();
    if (mounted) _toast('全部缓存已清理');
  }

  Future<bool?> _confirm({required String title, required String message}) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton.tonal(onPressed: () => Navigator.of(context).pop(true), child: const Text('清理')),
        ],
      ),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('存储与日志')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: <Widget>[
          _summary(theme),
          const SizedBox(height: 18),
          _groupTitle(theme, '缓存'),
          _card(theme, <Widget>[
            _cacheTile(
              theme,
              icon: Icons.photo_library_outlined,
              title: '封面图片缓存',
              subtitle: '番剧封面（磁盘）',
              sizeText: _loading ? '—' : _mb(_coverBytes),
              onTap: _clearCovers,
            ),
            _cacheTile(
              theme,
              icon: Icons.movie_filter_outlined,
              title: '播放缓存',
              subtitle: '播放时预取的视频分片（最多 288MB）',
              sizeText: _loading ? '—' : _mb(_playbackBytes),
              onTap: _clearPlayback,
            ),
          ]),
          const SizedBox(height: 18),
          FilledButton.tonalIcon(
            onPressed: _loading ? null : _clearAll,
            icon: const Icon(Icons.delete_sweep_rounded, size: 18),
            label: const Text('清理全部缓存'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: colors.onSecondaryContainer,
              backgroundColor: colors.secondaryContainer,
            ),
          ),
          const SizedBox(height: 18),
          _groupTitle(theme, '诊断'),
          _card(theme, <Widget>[
            _navTile(
              theme,
              icon: Icons.receipt_long_outlined,
              title: '错误日志',
              subtitle: _logLines == 0
                  ? '播放、网络与渲染错误'
                  : '$_logLines 条 · ${_logSize(_logBytes)}',
              onTap: _openLogs,
            ),
          ]),
        ],
      ),
    );
  }

  Widget _summary(ThemeData theme) {
    final ColorScheme colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.storage_rounded, color: colors.onPrimaryContainer),
          ),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('缓存占用', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                _loading ? '统计中…' : '共 ${_mb(_coverBytes + _playbackBytes)}',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _groupTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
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
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _cacheTile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String sizeText,
    required VoidCallback onTap,
  }) {
    final ColorScheme colors = theme.colorScheme;
    return ListTile(
      onTap: onTap,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            sizeText,
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 2),
          Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
        ],
      ),
    );
  }

  Widget _navTile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      onTap: onTap,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Icon(Icons.chevron_right_rounded, color: theme.colorScheme.onSurfaceVariant),
    );
  }
}
