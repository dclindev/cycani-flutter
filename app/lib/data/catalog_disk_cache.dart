// 列表数据的磁盘缓存：冷启动先拿上次的 JSON 立刻出内容，再后台刷新。
//
// 只存公开的推荐 / 时间表 / 分区 / 榜单这类目录数据；详情、追番、历史这些跟账号
// 相关的不落盘（见 CatalogCache 的调用方是否传 encode/decode）。
//
// 文件很小（首页 40 部番约 70KB），所以只按个数和年龄做上限，不做精细的容量管理。

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class CatalogDiskCache {
  CatalogDiskCache._();

  static final CatalogDiskCache instance = CatalogDiskCache._();

  /// 超过这个年龄的缓存不再使用。
  static const Duration maxAge = Duration(days: 7);

  /// 最多保留多少个条目（不同分区/筛选/榜单各算一个）。
  static const int _maxEntries = 48;

  Directory? _dir;

  /// 拿不到目录（比如 widget test 里没有 path_provider）后不再反复尝试。
  bool _unavailable = false;

  Future<Directory?> _directory() async {
    final Directory? cached = _dir;
    if (cached != null) return cached;
    if (_unavailable) return null;
    try {
      final Directory base = await getApplicationSupportDirectory();
      final Directory dir = Directory('${base.path}${Platform.pathSeparator}catalog-cache');
      if (!await dir.exists()) await dir.create(recursive: true);
      return _dir = dir;
    } catch (_) {
      _unavailable = true;
      return null;
    }
  }

  /// 文件名用 FNV-1a 哈希：key 里可能带中文分区名，不能直接当文件名。
  String _fileName(String key) {
    int hash = 0x811c9dc5;
    for (final int unit in utf8.encode(key)) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}.json';
  }

  Future<({Object? value, DateTime at})?> read(String key) async {
    final Directory? dir = await _directory();
    if (dir == null) return null;
    final File file = File('${dir.path}${Platform.pathSeparator}${_fileName(key)}');
    try {
      if (!await file.exists()) return null;
      final Object? raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return null;
      // 哈希碰撞保护：文件里也存了原始 key。
      if (raw['key'] != key) return null;
      final DateTime at = DateTime.fromMillisecondsSinceEpoch((raw['at'] as num?)?.toInt() ?? 0);
      if (DateTime.now().difference(at) > maxAge) return null;
      return (value: raw['v'], at: at);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, Object? value) async {
    final Directory? dir = await _directory();
    if (dir == null) return;
    try {
      final File file = File('${dir.path}${Platform.pathSeparator}${_fileName(key)}');
      await file.writeAsString(
        jsonEncode(<String, Object?>{
          'key': key,
          'at': DateTime.now().millisecondsSinceEpoch,
          'v': value,
        }),
        flush: true,
      );
      await _prune(dir);
    } catch (_) {
      // 缓存写失败不影响功能，下一次重新取。
    }
  }

  Future<void> remove(String key) async {
    final Directory? dir = await _directory();
    if (dir == null) return;
    try {
      final File file = File('${dir.path}${Platform.pathSeparator}${_fileName(key)}');
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> clear() async {
    final Directory? dir = await _directory();
    if (dir == null) return;
    try {
      await for (final FileSystemEntity entity in dir.list()) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 只留最近 [_maxEntries] 个、且没超过 [maxAge] 的条目。
  Future<void> _prune(Directory dir) async {
    try {
      final DateTime now = DateTime.now();
      final List<({File file, DateTime at})> entries = <({File file, DateTime at})>[];
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          try {
            entries.add((file: entity, at: (await entity.stat()).modified));
          } catch (_) {}
        }
      }
      entries.sort((({File file, DateTime at}) a, ({File file, DateTime at}) b) => b.at.compareTo(a.at));
      for (int i = 0; i < entries.length; i++) {
        final bool tooOld = now.difference(entries[i].at) > maxAge;
        if (tooOld || i >= _maxEntries) {
          try {
            await entries[i].file.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
