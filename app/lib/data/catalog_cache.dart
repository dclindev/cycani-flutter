// 目录数据缓存：内存 + 磁盘两级，避免页面被重建/返回时重复打接口，
// 也避免冷启动时只能盯着骨架等网络。
//
// - 内存命中且未过期：直接返回。
// - 内存没有、但磁盘有：立刻返回上次的数据，同时后台刷新（刷新成功会回调
//   [onUpdate]，并写回内存和磁盘）。
// - 都没有：正常请求。
//
// 只有传了 [encode]/[decode] 的 key 才会落盘 —— 目录/推荐这类公开数据；
// 详情、追番、历史跟账号相关，不写磁盘。
//
// 单飞：同一 key 的并发请求只发一次。
//
// 账号隔离：key 以 `user.`（历史 / 追番）或 `detail.`（详情里带服务端观看进度）开头的，
// 会按当前账号命名空间存，登出 / 换账号时整体失效，且旧账号未完成的请求不会再回填到新账号名下。

import 'dart:async';

import 'account_scope.dart';
import 'catalog_disk_cache.dart';

class CatalogCache {
  CatalogCache._();

  static final CatalogCache instance = CatalogCache._();

  final Map<String, Object?> _data = <String, Object?>{};
  final Map<String, DateTime> _fetchedAt = <String, DateTime>{};
  final Map<String, Future<Object?>> _inflight = <String, Future<Object?>>{};

  /// 每个 key 的写入代次：invalidate(key) 时自增，晚到的旧请求据此丢弃。
  final Map<String, int> _epoch = <String, int>{};

  /// 全局代次：清空全部缓存 / 切换账号时自增，所有在途请求据此丢弃。
  int _generation = 0;

  /// invalidate 之后、磁盘文件删完之前，这个 key 不要从磁盘读（否则会读到旧数据）。
  final Set<String> _skipDisk = <String>{};

  /// 清理全部缓存后的一小段时间内也不读盘，避免和异步删除竞态。
  DateTime? _diskDisabledUntil;

  static const Duration defaultTtl = Duration(minutes: 5);

  bool get _diskDisabled {
    final DateTime? until = _diskDisabledUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// 账号相关的 key 按账号命名空间隔离，其余（目录 / 推荐）全局共享。
  ///
  /// `detail.` 也算：详情响应里带服务端的续播集数和已看秒数，A 登出、B 登录后
  /// 若共用一份缓存，B 会读到 A 的观看进度。
  static bool _isAccountScoped(String key) =>
      key.startsWith('user.') || key.startsWith('detail.');

  static String _physical(String key) =>
      _isAccountScoped(key) ? '$key#${AccountScope.namespace}' : key;

  int _epochOf(String key) => _epoch[key] ?? 0;

  /// 命中且未过期直接返回；否则先试磁盘缓存，最后才发起网络请求。
  ///
  /// [encode]/[decode] 提供时才启用磁盘缓存，两者必须能互相还原。
  /// [onUpdate] 在“磁盘旧数据先返回、后台刷新拿到新数据”时回调，页面用它刷新 UI。
  Future<T> remember<T>(
    String key,
    Future<T> Function() load, {
    Duration ttl = defaultTtl,
    Object? Function(T value)? encode,
    T Function(Object? json)? decode,
    void Function(T value)? onUpdate,
  }) {
    key = _physical(key);
    final cached = _data[key];
    final at = _fetchedAt[key];
    if (cached is T && at != null && DateTime.now().difference(at) < ttl) {
      return Future<T>.value(cached);
    }
    final running = _inflight[key];
    if (running != null) return running.then((value) => value as T);
    if (cached == null && decode != null) {
      return _fromDisk<T>(key, load, encode, decode, onUpdate);
    }
    return _fetch<T>(key, load, encode);
  }

  Future<T> _fromDisk<T>(
    String key,
    Future<T> Function() load,
    Object? Function(T value)? encode,
    T Function(Object? json) decode,
    void Function(T value)? onUpdate,
  ) async {
    // 单个 key 的跳过标记只消费一次；清空全部的窗口期按时间判断。
    final bool skip = _skipDisk.remove(key) || _diskDisabled;
    if (!skip) {
      final ({Object? value, DateTime at})? disk = await CatalogDiskCache.instance.read(key);
      if (disk != null) {
        T? value;
        try {
          value = decode(disk.value);
        } catch (_) {
          value = null;
        }
        if (value != null) {
          _data[key] = value;
          _fetchedAt[key] = disk.at;
          // 后台刷新：不阻塞首屏；失败就继续用缓存。
          unawaited(_refresh<T>(key, load, encode, onUpdate));
          return value;
        }
      }
    }
    return _fetch<T>(key, load, encode);
  }

  Future<T> _fetch<T>(String key, Future<T> Function() load, Object? Function(T value)? encode) {
    final running = _inflight[key];
    if (running != null) return running.then((value) => value as T);
    final int gen = _generation;
    final int epoch = _epochOf(key);
    late final Future<T> future;
    future = load().then<T>((value) {
      // 期间发生过 invalidate / 清空 / 换账号：这是过期结果，不写回缓存。
      if (gen == _generation && epoch == _epochOf(key)) {
        _data[key] = value;
        _fetchedAt[key] = DateTime.now();
        _skipDisk.remove(key);
        if (encode != null) {
          try {
            unawaited(CatalogDiskCache.instance.write(key, encode(value)));
          } catch (_) {
            // 序列化失败就只留内存缓存。
          }
        }
      }
      return value;
    }).whenComplete(() {
      // 只清掉自己这一次的单飞记录，别把期间新发起的请求删掉。
      // 注意用语句块：直接返回 Future 会让 whenComplete 等待它而自等待死锁。
      if (identical(_inflight[key], future)) {
        _inflight.remove(key);
      }
    });
    _inflight[key] = future;
    return future;
  }

  Future<void> _refresh<T>(
    String key,
    Future<T> Function() load,
    Object? Function(T value)? encode,
    void Function(T value)? onUpdate,
  ) async {
    try {
      final T value = await _fetch<T>(key, load, encode);
      onUpdate?.call(value);
    } catch (_) {
      // 离线 / 刷新失败：保留磁盘里的内容。
    }
  }

  T? peek<T>(String key) {
    final value = _data[_physical(key)];
    return value is T ? value : null;
  }

  void invalidate([String? key]) {
    if (key == null) {
      _data.clear();
      _fetchedAt.clear();
      _inflight.clear();
      _epoch.clear();
      _skipDisk.clear();
      _generation++;
      _diskDisabledUntil = DateTime.now().add(const Duration(seconds: 2));
      unawaited(CatalogDiskCache.instance.clear());
    } else {
      final String physical = _physical(key);
      _data.remove(physical);
      _fetchedAt.remove(physical);
      _inflight.remove(physical);
      _epoch[physical] = _epochOf(physical) + 1;
      _skipDisk.add(physical);
      unawaited(CatalogDiskCache.instance.remove(physical));
    }
  }

  /// 切换账号 / 登出时调用：让所有账号相关的缓存整体失效。
  ///
  /// 全局代次自增，保证换账号前发出、换账号后才回来的请求不会写进新账号的缓存。
  void onAccountChanged() {
    _generation++;
    bool scoped(Object? key) => key is String && _isAccountScoped(key);
    _data.removeWhere((String k, Object? _) => scoped(k));
    _fetchedAt.removeWhere((String k, DateTime _) => scoped(k));
    _inflight.removeWhere((String k, Future<Object?> _) => scoped(k));
    _epoch.removeWhere((String k, int _) => scoped(k));
    _skipDisk.removeWhere(scoped);
  }
}
