// 播放地址的本机分段代理。
//
// 站点给的是渐进式 MP4（HEVC，单集接近 600MB），文件头 moov 有 1.3MB 左右，
// 而 CDN 的 RTT 约 300ms、单条 TCP 连接只有 250–300KB/s。mpv/libcurl 是单连接顺序读，
// 光把 moov 读完就要 4–5 秒，再加 TLS 和首字节，起播 7 秒起步；拖进度条还要重新等一次。
//
// 这里在 127.0.0.1 上起一个只读的 HTTP 代理，替 mpv 去下载：
//   - 用多条并发 Range 请求预取文件头和当前播放窗口，把单连接带宽叠起来；
//   - mpv 从本机读，不再自己走公网 TLS；
//   - 拖动进度条时提前预取目标附近的数据；
//   - 文件头（前若干 MB）按「路径」持久缓存，同一集第二次打开几乎秒开。
//
// 只处理 GET/HEAD + Range；远端不支持 Range 时返回 null，调用方退回直连。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 单个分片大小。256KB 既能保证 seek 粒度，又方便 8 条连接并行。
const int _kChunkSize = 256 * 1024;

/// 同时在飞的远端请求数。
const int _kMaxInFlight = 8;

/// 一次预取的头部分片数（12MB），也是持久缓存的大小上限。
const int _kPrefixChunks = 48;

/// 客户端读到哪里，就预取到后面多少（16MB）。
const int _kReadaheadChunks = 64;

/// 内存里最多保留多少分片（32MB），超出后丢掉游标后面的旧分片。
const int _kMaxDataChunks = 128;

/// 游标后面还保留多少分片（4MB），方便小幅回拖。
const int _kBackChunks = 16;

/// 持久缓存多久后失效。
const Duration _kCacheTtl = Duration(hours: 4);

/// 远端请求超时。
const Duration _kRemoteTimeout = Duration(seconds: 30);

/// 503（远端失败）时让 mpv 自己重试。
class MediaProxyException implements Exception {
  MediaProxyException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 播放缓存目录（每个视频头部若干分片，最多 24 个文件）。
///
/// 代理内部和「存储与日志」都用这一套路径，避免两边算出来的位置不一致。
Future<Directory?> playbackCacheDirectory() async {
  try {
    final Directory base = await getApplicationCacheDirectory();
    final Directory dir = Directory('${base.path}/media-prefix');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  } catch (_) {
    try {
      final Directory base = await getTemporaryDirectory();
      final Directory dir = Directory('${base.path}/media-prefix');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }
}

/// 播放缓存当前占用的磁盘字节数。
Future<int> playbackCacheBytes() async {
  final Directory? dir = await playbackCacheDirectory();
  if (dir == null) return 0;
  var total = 0;
  try {
    await for (final FileSystemEntity entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) total += await entity.length();
    }
  } catch (_) {}
  return total;
}

/// 清掉播放缓存。只删磁盘上的预取分片，不影响正在播的内存数据。
Future<void> clearPlaybackCache() async {
  final Directory? dir = await playbackCacheDirectory();
  if (dir == null) return;
  try {
    await for (final FileSystemEntity entity in dir.list()) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  } catch (_) {}
}

class MediaProxy {
  MediaProxy({
    HttpClient? client,
    Future<Directory?> Function()? cacheDirectory,
    bool? enabled,
  })  : _client = client ?? (HttpClient()..autoUncompress = false),
        _cacheDirectory = cacheDirectory,
        _enabled = enabled ?? (!kIsWeb && Platform.isAndroid);

  /// 全 App 共用一个实例（一个端口、一份连接池）。
  static final MediaProxy instance = MediaProxy();

  final HttpClient _client;
  final Future<Directory?> Function()? _cacheDirectory;
  final bool _enabled;

  HttpServer? _server;
  Future<HttpServer>? _starting;
  final Map<String, _ProxySession> _sessions = <String, _ProxySession>{};
  final Random _random = Random.secure();

  bool get enabled => _enabled;

  /// 把远端地址注册成一条本机代理会话，返回 mpv 应该打开的本地地址。
  /// 注册失败或平台不支持时返回 null（调用方直连远端）。
  Future<Uri?> register({
    required Uri remote,
    required Map<String, String> headers,
  }) async {
    if (!_enabled) {
      return null;
    }
    try {
      final HttpServer server = await _ensureServer();
      final String token = List<int>.generate(16, (_) => _random.nextInt(256))
          .map((int byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      final _ProxySession session = _ProxySession(
        token: token,
        remote: remote,
        headers: headers,
        client: _client,
        cacheDirectory: _cacheDirectory,
      );
      _sessions[token] = session;
      // 先把持久缓存里的文件头装进内存，再开始下载。读 12MB 在闪存上只要几十毫秒。
      await session.prepare();
      if (session.fatal) {
        _sessions.remove(token);
        unawaited(session.close());
        return null;
      }
      unawaited(session.start());
      return Uri.parse('http://127.0.0.1:${server.port}/m/$token.mp4');
    } catch (e) {
      debugPrint('[proxy] 注册失败，直连远端：$e');
      return null;
    }
  }

  /// 播放器准备跳转时调用：按「时长比例」估算目标字节位置，提前预取它附近的数据。
  void hintSeek(Uri? local, Duration position, Duration duration) {
    if (local == null || position < Duration.zero || duration <= Duration.zero) {
      return;
    }
    _sessions[_tokenOf(local)]?.hint(position, duration);
  }

  /// 停止一集时调用：丢掉会话，挂起的请求一起中止。
  void release(Uri? local) {
    if (local == null) {
      return;
    }
    final _ProxySession? session = _sessions.remove(_tokenOf(local));
    if (session != null) {
      unawaited(session.close());
    }
  }

  String? _tokenOf(Uri local) {
    final List<String> segments = local.pathSegments;
    if (segments.length < 2 || segments.first != 'm') {
      return null;
    }
    final String name = segments[1];
    final int dot = name.lastIndexOf('.');
    return dot < 0 ? name : name.substring(0, dot);
  }

  Future<HttpServer> _ensureServer() {
    final HttpServer? server = _server;
    if (server != null) {
      return Future<HttpServer>.value(server);
    }
    return _starting ??= () async {
      final HttpServer bound = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
      bound.autoCompress = false;
      _server = bound;
      bound.listen((HttpRequest request) {
        unawaited(_handle(request));
      });
      debugPrint('[proxy] 本机代理已启动：127.0.0.1:${bound.port}');
      return bound;
    }();
  }

  Future<void> _handle(HttpRequest request) async {
    final String? token = _tokenOf(Uri.parse(request.uri.path));
    final _ProxySession? session = token == null ? null : _sessions[token];
    if (session == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    await session.handle(request);
  }
}

/// 一条播放会话：负责和远端打交道，并把字节流给 mpv。
class _ProxySession {
  _ProxySession({
    required this.token,
    required this.remote,
    required this.headers,
    required this.client,
    required Future<Directory?> Function()? cacheDirectory,
  }) : _cacheDirectory = cacheDirectory;

  final String token;
  final Uri remote;
  final Map<String, String> headers;
  final HttpClient client;
  final Future<Directory?> Function()? _cacheDirectory;

  /// 远端总长度；第一次收到 206 的 Content-Range 后才知道，持久缓存里也有。
  int? total;
  String contentType = 'video/mp4';

  /// 已拿到的分片。
  final Map<int, Uint8List> _data = <int, Uint8List>{};

  /// 正在等数据的分片（客户端或预取）。
  final Map<int, Completer<Uint8List>> _pending = <int, Completer<Uint8List>>{};

  /// 正在下载的分片。
  final Set<int> _inflight = <int>{};

  /// 正在下载的分片 → 请求句柄（关会话时 abort）。
  final Map<int, HttpClientRequest> _requests = <int, HttpClientRequest>{};

  /// 客户端连接 → 正在读的分片。mpv 可能同时开着两条连接，取最靠前的那条当游标。
  final Map<int, int> _readers = <int, int>{};

  /// 已经失败过的分片，预取时跳过；客户端真要读它时再给一次机会。
  final Set<int> _failed = <int>{};

  /// 客户端明确在等的分片。
  final Set<int> _requested = <int>{};

  /// 拖动进度条的目标分片。
  int? _hintChunk;
  DateTime? _hintAt;
  Duration? _pendingHintPosition;
  Duration? _pendingHintDuration;

  final Completer<void> _totalKnown = Completer<void>();
  final Stopwatch _clock = Stopwatch()..start();
  bool _closed = false;
  bool _fatal = false;
  bool _prefixPersisted = false;
  bool _prepared = false;

  bool get fatal => _fatal;

  /// 所有客户端连接里最靠前的读位置。
  int get _cursor => _readers.isEmpty ? 0 : _readers.values.reduce(min);

  int? get _chunkCount => total == null ? null : (total! + _kChunkSize - 1) ~/ _kChunkSize;

  Future<void> prepare() async {
    if (_prepared) {
      return;
    }
    _prepared = true;
    await _loadPrefixCache();
    if (total != null && !_totalKnown.isCompleted) {
      _totalKnown.complete();
    }
  }

  /// 开始预取文件头。mpv 可能还没发请求，先自己动起来。
  Future<void> start() async {
    _pump();
  }

  void hint(Duration position, Duration duration) {
    final int? length = total;
    if (length == null || length <= 0 || duration.inMilliseconds <= 0) {
      // 第一次打开时总长度可能还没拿到，先记下来，等 Content-Range 回来再算。
      if (duration > Duration.zero) {
        _pendingHintPosition = position;
        _pendingHintDuration = duration;
      }
      return;
    }
    final int byte = (length * position.inMilliseconds / duration.inMilliseconds).round().clamp(0, length - 1);
    final int chunk = byte ~/ _kChunkSize;
    final DateTime now = DateTime.now();
    // 拖动时每帧都可能调一次，位置没明显变化就不重复预取。
    if (_hintChunk != null &&
        (chunk - _hintChunk!).abs() < 4 &&
        _hintAt != null &&
        now.difference(_hintAt!) < const Duration(seconds: 1)) {
      return;
    }
    _hintChunk = chunk;
    _hintAt = now;
    _pump();
  }

  Future<void> handle(HttpRequest request) async {
    final String method = request.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return;
    }
    try {
      if (method == 'HEAD') {
        await _handleHead(request.response);
      } else {
        await _handleGet(request);
      }
    } catch (e) {
      // 客户端提前断开、seek 时重连都会走到这里，不是错误。
      debugPrint('[proxy] 会话中断：$e');
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handleHead(HttpResponse response) async {
    final int? length = await _waitTotal();
    if (length == null) {
      response.statusCode = HttpStatus.badGateway;
      await response.close();
      return;
    }
    response.statusCode = HttpStatus.ok;
    _commonHeaders(response);
    response.headers.contentLength = length;
    await response.close();
  }

  Future<void> _handleGet(HttpRequest request) async {
    final HttpResponse response = request.response;
    final int? length = await _waitTotal();
    if (length == null) {
      // 远端第一条请求就失败：让 mpv 直接去连远端，别把播放卡死在本机代理上。
      if (_fatal) {
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, remote.toString());
      } else {
        response.statusCode = HttpStatus.badGateway;
      }
      await response.close();
      return;
    }

    final _ByteRange range = _parseRange(request.headers.value(HttpHeaders.rangeHeader), length);
    if (range.start >= length) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
      await response.close();
      return;
    }

    response.statusCode = range.partial ? HttpStatus.partialContent : HttpStatus.ok;
    _commonHeaders(response);
    if (range.partial) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes ${range.start}-${range.end}/$length',
      );
    }
    response.headers.contentLength = range.end - range.start + 1;

    final int firstChunk = range.start ~/ _kChunkSize;
    final int lastChunk = range.end ~/ _kChunkSize;
    final int readerId = identityHashCode(request);
    _readers[readerId] = firstChunk;
    debugPrint('[proxy] 开始下发 ${range.end - range.start + 1} 字节 '
        '@${_clock.elapsedMilliseconds}ms');
    _pump();

    try {
      for (int index = firstChunk; index <= lastChunk && !_closed; index++) {
        _readers[readerId] = index;
        final Uint8List bytes = await _awaitChunk(index);
        final int from = index == firstChunk ? range.start % _kChunkSize : 0;
        final int to = index == lastChunk
            ? min((range.end % _kChunkSize) + 1, bytes.length)
            : bytes.length;
        if (to > from) {
          response.add(Uint8List.sublistView(bytes, from, to));
        }
        // 让出控制权，顺便形成背压：mpv 消费得快，就继续给它下一个分片。
        await response.flush();
      }
      await response.close();
    } catch (e) {
      // 写失败说明 mpv 已经断开（通常是 seek），保留会话等它的新请求。
      try {
        await response.close();
      } catch (_) {}
      debugPrint('[proxy] 下发中断 @$readerId：$e');
    } finally {
      _readers.remove(readerId);
    }
  }

  void _commonHeaders(HttpResponse response) {
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  }

  Future<int?> _waitTotal() async {
    if (total != null) {
      return total;
    }
    try {
      await _totalKnown.future.timeout(const Duration(seconds: 40));
    } catch (_) {}
    return total;
  }

  _ByteRange _parseRange(String? header, int length) {
    if (header == null || !header.startsWith('bytes=')) {
      return _ByteRange(0, length - 1, false);
    }
    final String value = header.substring('bytes='.length);
    final List<String> parts = value.split('-');
    if (parts.length != 2) {
      return _ByteRange(0, length - 1, false);
    }
    final String rawStart = parts[0].trim();
    final String rawEnd = parts[1].trim();
    int start;
    int end;
    if (rawStart.isEmpty) {
      // bytes=-N：最后 N 字节。
      final int suffix = int.tryParse(rawEnd) ?? 0;
      start = max(0, length - suffix);
      end = length - 1;
    } else {
      start = int.tryParse(rawStart) ?? 0;
      end = rawEnd.isEmpty ? length - 1 : (int.tryParse(rawEnd) ?? length - 1);
    }
    if (start < 0) {
      start = 0;
    }
    if (end >= length) {
      end = length - 1;
    }
    if (end < start) {
      end = start;
    }
    return _ByteRange(start, end, true);
  }

  Future<Uint8List> _awaitChunk(int index) {
    final Uint8List? ready = _data[index];
    if (ready != null) {
      return Future<Uint8List>.value(ready);
    }
    _requested.add(index);
    // 之前预取失败过没关系，客户端真要这一片就再试一次。
    _failed.remove(index);
    final Completer<Uint8List> completer = _pending.putIfAbsent(index, Completer<Uint8List>.new);
    _pump();
    return completer.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () => throw MediaProxyException('等待分片 $index 超时'),
    );
  }

  void _pump() {
    if (_closed || _fatal) {
      return;
    }
    while (_inflight.length < _kMaxInFlight) {
      final int? next = _nextWanted();
      if (next == null) {
        break;
      }
      _inflight.add(next);
      _pending.putIfAbsent(next, Completer<Uint8List>.new);
      unawaited(_fetch(next));
    }
  }

  int? _nextWanted() {
    final int? count = _chunkCount;
    bool missing(int index) =>
        !_data.containsKey(index) &&
        !_inflight.contains(index) &&
        !_failed.contains(index) &&
        (count == null || index < count);

    // 1. 客户端正在等的分片优先。
    if (_requested.isNotEmpty) {
      final List<int> sorted = _requested.toList()..sort();
      for (final int index in sorted) {
        if (missing(index)) {
          return index;
        }
      }
    }

    // 2. 当前游标往后读的窗口（没有游标时从 0 开始）。
    final int cursor = _cursor;
    final int window = cursor == 0 ? _kPrefixChunks : _kReadaheadChunks;
    final int end = count == null ? cursor + min(window, 8) : min(count, cursor + window);
    for (int index = cursor; index < end; index++) {
      if (missing(index)) {
        return index;
      }
    }

    // 3. 拖动进度的目标窗口（只在一段时间内优先，过后让位给真正的播放位置）。
    final DateTime? hintedAt = _hintAt;
    final int? hint = hintedAt != null && DateTime.now().difference(hintedAt) < const Duration(seconds: 15)
        ? _hintChunk
        : null;
    if (hint != null) {
      final int hintEnd = count == null ? hint + 8 : min(count, hint + _kReadaheadChunks);
      for (int index = hint; index < hintEnd; index++) {
        if (missing(index)) {
          return index;
        }
      }
    }

    // 4. 文件头（持久缓存、moov 都在这里）。
    final int prefixEnd = count == null ? _kPrefixChunks : min(count, _kPrefixChunks);
    for (int index = 0; index < prefixEnd; index++) {
      if (missing(index)) {
        return index;
      }
    }
    return null;
  }

  Future<void> _fetch(int index) async {
    final int start = index * _kChunkSize;
    int end = start + _kChunkSize - 1;
    final int? known = total;
    if (known != null && end >= known) {
      end = known - 1;
    }
    if (known != null && start >= known) {
      _finishError(index, MediaProxyException('分片 $index 超出文件长度'));
      return;
    }

    Object? lastError;
    for (int attempt = 0; attempt < 3 && !_closed; attempt++) {
      try {
        final HttpClientRequest request = await client.getUrl(remote).timeout(const Duration(seconds: 15));
        headers.forEach((String key, String value) {
          if (key.toLowerCase() != HttpHeaders.rangeHeader) {
            request.headers.set(key, value);
          }
        });
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        request.followRedirects = true;
        _requests[index] = request;
        final HttpClientResponse response = await request.close().timeout(_kRemoteTimeout);
        final int status = response.statusCode;
        final ContentType? type = response.headers.contentType;
        if (type != null && type.mimeType.isNotEmpty) {
          contentType = type.mimeType;
        }
        final String? contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
        if (contentRange != null) {
          _parseTotal(contentRange);
        }
        if (status == HttpStatus.requestedRangeNotSatisfiable) {
          // 416 一般是请求越过了文件末尾；Content-Range 里带总长度，拿到就停。
          await response.drain<void>();
          lastError = MediaProxyException('分片 $index 超出文件长度');
          break;
        }
        if (status == HttpStatus.partialContent || (status == HttpStatus.ok && start == 0)) {
          final Uint8List bytes = await _readBody(
            response,
            start,
            end - start + 1,
            // 206 的 body 正好是这段范围，读完让连接回到池子里复用；
            // 200 说明远端不支持 Range，只能读一段就断开，避免把整个文件拖下来。
            drain: status == HttpStatus.partialContent,
          );
          if (bytes.isNotEmpty) {
            _finish(index, bytes);
            return;
          }
          lastError = MediaProxyException('分片 $index 为空');
        } else {
          lastError = MediaProxyException('远端返回 HTTP $status（分片 $index）');
          // 403 之类的重试也没意义。
          if (status == HttpStatus.forbidden || status == HttpStatus.notFound) {
            break;
          }
        }
      } catch (e) {
        lastError = e;
      } finally {
        _requests.remove(index);
      }
      await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
      if (_closed) {
        return;
      }
    }
    _finishError(index, lastError ?? MediaProxyException('分片 $index 下载失败'));
  }

  Future<Uint8List> _readBody(
    HttpClientResponse response,
    int start,
    int expected, {
    required bool drain,
  }) async {
    final BytesBuilder builder = BytesBuilder(copy: false);
    await for (final List<int> chunk in response.timeout(_kRemoteTimeout)) {
      if (_closed) {
        break;
      }
      builder.add(chunk);
      if (!drain && builder.length >= expected) {
        break;
      }
    }
    final Uint8List bytes = builder.takeBytes();
    if (bytes.length > expected) {
      return Uint8List.sublistView(bytes, 0, expected);
    }
    if (bytes.length < expected && (total == null || start + bytes.length < total!)) {
      throw MediaProxyException('分片只收到 ${bytes.length}/$expected 字节');
    }
    return bytes;
  }

  void _parseTotal(String contentRange) {
    final RegExpMatch? match =
        RegExp(r'bytes\s+(?:\d+-\d+|\*)/(\d+|\*)').firstMatch(contentRange);
    if (match == null) {
      return;
    }
    final String raw = match.group(1)!;
    if (raw == '*') {
      return;
    }
    final int? length = int.tryParse(raw);
    if (length == null || length <= 0) {
      return;
    }
    if (total == null) {
      total = length;
      if (!_totalKnown.isCompleted) {
        _totalKnown.complete();
      }
      debugPrint('[proxy] 拿到文件长度 ${(length / 1048576).toStringAsFixed(0)}MB '
          '@${_clock.elapsedMilliseconds}ms');
      // 总长出来之后，请求里原先多要的尾巴要截掉，交给下一轮分片处理。
      _pump();
      final Duration? position = _pendingHintPosition;
      final Duration? duration = _pendingHintDuration;
      if (position != null && duration != null) {
        _pendingHintPosition = null;
        _pendingHintDuration = null;
        hint(position, duration);
      }
    }
  }

  void _finish(int index, Uint8List bytes) {
    _inflight.remove(index);
    _requests.remove(index);
    if (_closed) {
      return;
    }
    _data[index] = bytes;
    _failed.remove(index);
    _requested.remove(index);
    final Completer<Uint8List>? waiter = _pending.remove(index);
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(bytes);
    }
    unawaited(_maybePersistPrefix());
    _prune();
    _pump();
  }

  void _finishError(int index, Object error) {
    _inflight.remove(index);
    _requests.remove(index);
    final bool waited = _requested.remove(index);
    final Completer<Uint8List>? waiter = _pending.remove(index);
    // 预取失败没人等，直接把错误吞掉；有客户端在等才报出去。
    if (waited && waiter != null && !waiter.isCompleted) {
      waiter.completeError(error);
    }
    if (index == 0 && total == null) {
      // 连文件头都拿不到，这条会话没救了，让调用方退回直连。
      _fatal = true;
      if (!_totalKnown.isCompleted) {
        _totalKnown.complete();
      }
    } else {
      _failed.add(index);
    }
    _pump();
  }

  void _prune() {
    if (_data.length <= _kMaxDataChunks) {
      return;
    }
    final int cursor = _cursor;
    final int keepFrom = max(0, cursor - _kBackChunks);
    final int? hint = _hintChunk;
    final List<int> keys = _data.keys.toList()..sort();
    for (final int index in keys) {
      if (_data.length <= _kMaxDataChunks) {
        break;
      }
      final bool nearHint = hint != null && (index - hint).abs() <= 8;
      if (index < keepFrom && !nearHint) {
        _data.remove(index);
      }
    }
    // 还超的话从最远的尾部丢。
    if (_data.length > _kMaxDataChunks) {
      final List<int> rest = _data.keys.toList()..sort();
      for (final int index in rest.reversed) {
        if (_data.length <= _kMaxDataChunks) {
          break;
        }
        _data.remove(index);
      }
    }
  }

  // ------------------------------------------------------------------ 持久缓存

  Future<void> _maybePersistPrefix() async {
    if (_prefixPersisted || _closed) {
      return;
    }
    final int? count = _chunkCount;
    final int wanted = count == null ? _kPrefixChunks : min(count, _kPrefixChunks);
    for (int index = 0; index < wanted; index++) {
      if (!_data.containsKey(index)) {
        return;
      }
    }
    _prefixPersisted = true;
    try {
      final Directory? dir = await _cacheDir();
      if (dir == null) {
        return;
      }
      final BytesBuilder builder = BytesBuilder(copy: false);
      for (int index = 0; index < wanted; index++) {
        builder.add(_data[index]!);
      }
      final Uint8List bytes = builder.takeBytes();
      debugPrint('[proxy] 文件头就绪 @${_clock.elapsedMilliseconds}ms');
      final File target = File('${dir.path}/${_cacheKey()}.bin');
      final File temp = File('${target.path}.tmp');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
      final File meta = File('${dir.path}/${_cacheKey()}.json');
      await meta.writeAsString(jsonEncode(<String, Object?>{
        'total': total,
        'contentType': contentType,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'bytes': bytes.length,
      }), flush: true);
      debugPrint('[proxy] 文件头已缓存 ${bytes.length ~/ 1024}KB');
      unawaited(_pruneCache(dir));
    } catch (e) {
      debugPrint('[proxy] 写缓存失败：$e');
    }
  }

  /// 每个文件头 12MB，不能无限攒：只留最近 24 个，超过缓存时间的删掉。
  Future<void> _pruneCache(Directory dir) async {
    try {
      final DateTime now = DateTime.now();
      final List<File> bins = <File>[];
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.bin')) {
          bins.add(entity);
        }
      }
      final List<({File file, DateTime at})> entries = <({File file, DateTime at})>[];
      for (final File file in bins) {
        try {
          entries.add((file: file, at: (await file.stat()).modified));
        } catch (_) {}
      }
      entries.sort((({File file, DateTime at}) a, ({File file, DateTime at}) b) => b.at.compareTo(a.at));
      for (int i = 0; i < entries.length; i++) {
        final bool tooOld = now.difference(entries[i].at) > _kCacheTtl;
        if (tooOld || i >= 24) {
          final File file = entries[i].file;
          try {
            await file.delete();
            final File meta = File('${file.path.substring(0, file.path.length - 4)}.json');
            if (await meta.exists()) {
              await meta.delete();
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _loadPrefixCache() async {
    try {
      final Directory? dir = await _cacheDir();
      if (dir == null) {
        return;
      }
      final File meta = File('${dir.path}/${_cacheKey()}.json');
      final File prefix = File('${dir.path}/${_cacheKey()}.bin');
      if (!await meta.exists() || !await prefix.exists()) {
        return;
      }
      final Map<String, dynamic> data = jsonDecode(await meta.readAsString()) as Map<String, dynamic>;
      final int savedAt = (data['savedAt'] as num?)?.toInt() ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - savedAt > _kCacheTtl.inMilliseconds) {
        return;
      }
      final int? cachedTotal = (data['total'] as num?)?.toInt();
      final String? type = data['contentType'] as String?;
      if (type != null && type.isNotEmpty) {
        contentType = type;
      }
      final Uint8List bytes = await prefix.readAsBytes();
      if (cachedTotal != null && cachedTotal > 0 && bytes.length <= cachedTotal) {
        total = cachedTotal;
      }
      for (int index = 0; index * _kChunkSize < bytes.length; index++) {
        final int from = index * _kChunkSize;
        final int to = min(from + _kChunkSize, bytes.length);
        _data[index] = Uint8List.sublistView(bytes, from, to);
      }
      if (_data.isNotEmpty) {
        final int wantedBytes =
            total == null ? bytes.length : min(total!, _kPrefixChunks * _kChunkSize);
        // 缓存只覆盖了一半的话，等这次补全再写一次。
        _prefixPersisted = total != null && bytes.length >= wantedBytes;
        debugPrint('[proxy] 命中文件头缓存 ${bytes.length ~/ 1024}KB');
      }
    } catch (e) {
      debugPrint('[proxy] 读缓存失败：$e');
    }
  }

  Future<Directory?> _cacheDir() {
    final Future<Directory?> Function()? custom = _cacheDirectory;
    if (custom != null) return custom();
    return playbackCacheDirectory();
  }

  /// 用 URL 的 path 做 key：同一集每次拿到的签名参数会变，但路径是稳定的。
  String _cacheKey() {
    var hash = 0x811c9dc5;
    for (final int byte in utf8.encode(remote.path)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<void> close() async {
    _closed = true;
    for (final HttpClientRequest request in _requests.values) {
      try {
        request.abort();
      } catch (_) {}
    }
    _inflight.clear();
    _requests.clear();
    for (final MapEntry<int, Completer<Uint8List>> entry in _pending.entries) {
      final Completer<Uint8List> waiter = entry.value;
      if (!waiter.isCompleted && _requested.contains(entry.key)) {
        waiter.completeError(MediaProxyException('会话已关闭'));
      }
    }
    _pending.clear();
    _data.clear();
    _readers.clear();
    _requested.clear();
    _failed.clear();
    if (!_totalKnown.isCompleted) {
      _totalKnown.complete();
    }
  }
}

class _ByteRange {
  const _ByteRange(this.start, this.end, this.partial);

  final int start;
  final int end;
  final bool partial;
}
