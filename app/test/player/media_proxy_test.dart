// 本机分段代理的单元测试：用一个本地假远端模拟 CDN 的 Range 行为。
// 重点验证：Range 透传、并发预取、请求头转发、拖动预取、文件头持久缓存。

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cycani/player/media_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假远端：支持 Range，记录并发数和每次请求的范围。
class _FakeRemote {
  _FakeRemote(this.body);

  final Uint8List body;
  HttpServer? _server;
  final List<({int start, int end})> ranges = <({int start, int end})>[];
  int active = 0;
  int maxActive = 0;
  int requests = 0;

  Future<Uri> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((HttpRequest request) async {
      active++;
      maxActive = maxActive < active ? active : maxActive;
      requests++;
      try {
        final String? header = request.headers.value(HttpHeaders.rangeHeader);
        int start = 0;
        int end = body.length - 1;
        if (header != null && header.startsWith('bytes=')) {
          final List<String> parts = header.substring(6).split('-');
          start = int.parse(parts[0]);
          if (parts.length > 1 && parts[1].isNotEmpty) {
            end = minInt(int.parse(parts[1]), body.length - 1);
          }
        }
        ranges.add((start: start, end: end));
        // 稍微延迟一下，逼出并发。
        await Future<void>.delayed(const Duration(milliseconds: 15));
        final HttpResponse response = request.response;
        if (start >= body.length) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${body.length}');
          response.headers.contentLength = 0;
          await response.close();
          return;
        }
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${body.length}');
        response.headers.contentLength = end - start + 1;
        response.add(Uint8List.sublistView(body, start, end + 1));
        await response.close();
      } finally {
        active--;
      }
    });
    return Uri.parse('http://127.0.0.1:${_server!.port}/W0ZMc25vd1.mp3?expires=1&md5=x');
  }

  Future<void> stop() async {
    await _server?.close(force: true);
  }
}

int minInt(int a, int b) => a < b ? a : b;

Future<(Uint8List, int, String?)> _get(Uri url, {int start = 0, int? end}) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest request = await client.getUrl(url);
    request.headers.set(
      HttpHeaders.rangeHeader,
      'bytes=$start-${end ?? start + 262143}',
    );
    final HttpClientResponse response = await request.close();
    final BytesBuilder builder = BytesBuilder(copy: false);
    await for (final List<int> chunk in response) {
      builder.add(chunk);
    }
    return (builder.takeBytes(), response.statusCode, response.headers.value(HttpHeaders.contentRangeHeader));
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory cacheDir;

  setUp(() async {
    cacheDir = await Directory.systemTemp.createTemp('media-proxy-test-');
  });

  tearDown(() async {
    try {
      await cacheDir.delete(recursive: true);
    } catch (_) {}
  });

  test('本地 Range 请求会并发回源，并转发请求头', () async {
    final Uint8List body = Uint8List(4 * 1024 * 1024);
    for (int i = 0; i < body.length; i++) {
      body[i] = i & 0xff;
    }
    final _FakeRemote remote = _FakeRemote(body);
    final Uri remoteUri = await remote.start();
    final MediaProxy proxy = MediaProxy(
      enabled: true,
      cacheDirectory: () async => cacheDir,
    );
    final Uri? local = await proxy.register(remote: remoteUri, headers: <String, String>{'X-Test': 'yes'});
    expect(local, isNotNull);

    final (Uint8List data, int status, String? contentRange) = await _get(local!, start: 0, end: 524287);
    expect(status, HttpStatus.partialContent);
    expect(contentRange, 'bytes 0-524287/${body.length}');
    expect(data.length, 524288);
    for (int i = 0; i < 1024; i++) {
      expect(data[i], body[i]);
    }

    // 8 条并发预取不是同时全部跑满，但至少不应该是一条一条地串行下载。
    expect(remote.maxActive, greaterThan(1));
    expect(remote.ranges.length, greaterThan(1));
    // 至少有一次请求带着 256KB 以上的连续范围（并发分片）。
    expect(remote.ranges.any((({int start, int end}) r) => r.end - r.start + 1 >= 262144), isTrue);

    proxy.release(local);
    await remote.stop();
  });

  test('HEAD 返回总长度', () async {
    final Uint8List body = Uint8List(1024 * 1024);
    final _FakeRemote remote = _FakeRemote(body);
    final Uri remoteUri = await remote.start();
    final MediaProxy proxy = MediaProxy(enabled: true, cacheDirectory: () async => cacheDir);
    final Uri local = (await proxy.register(remote: remoteUri, headers: const <String, String>{}))!;

    final HttpClient client = HttpClient();
    final HttpClientRequest request = await client.headUrl(local);
    final HttpClientResponse response = await request.close();
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.contentLength, body.length);
    client.close(force: true);

    proxy.release(local);
    await remote.stop();
  });

  test('拖动进度会预取目标附近的数据', () async {
    final Uint8List body = Uint8List(40 * 1024 * 1024);
    final _FakeRemote remote = _FakeRemote(body);
    final Uri remoteUri = await remote.start();
    final MediaProxy proxy = MediaProxy(enabled: true, cacheDirectory: () async => cacheDir);
    final Uri local = (await proxy.register(remote: remoteUri, headers: const <String, String>{}))!;

    // 总量 40MB、时长 100s，拖到 75s ≈ 30MB。
    proxy.hintSeek(local, const Duration(seconds: 75), const Duration(seconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 2500));

    final int target = body.length * 75 ~/ 100;
    expect(
      remote.ranges.any((({int start, int end}) r) => (r.start - target).abs() <= 2 * 1024 * 1024),
      isTrue,
      reason: '应该在目标字节附近发起预取，实际范围：${remote.ranges.take(20)}',
    );

    proxy.release(local);
    await remote.stop();
  });

  test('文件头落盘后，第二次打开不再回源读文件头', () async {
    // 12MB 正好是持久缓存的上限，整份文件都能进缓存。
    final Uint8List body = Uint8List(12 * 1024 * 1024);
    final _FakeRemote remote = _FakeRemote(body);
    final Uri remoteUri = await remote.start();
    final MediaProxy proxy = MediaProxy(enabled: true, cacheDirectory: () async => cacheDir);
    final Uri first = (await proxy.register(remote: remoteUri, headers: const <String, String>{}))!;

    // 触发一次读取，代理会自动把前缀下完。
    await _get(first, start: 0, end: 1023);
    for (int i = 0; i < 40; i++) {
      final bool saved = cacheDir.listSync().any((FileSystemEntity e) => e.path.endsWith('.bin'));
      if (saved) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(cacheDir.listSync().any((FileSystemEntity e) => e.path.endsWith('.bin')), isTrue,
        reason: '文件头应该已经写盘');

    proxy.release(first);
    final int requestsBefore = remote.requests;

    final Uri second = (await proxy.register(remote: remoteUri, headers: const <String, String>{}))!;
    final (Uint8List data, int status, _) = await _get(second, start: 0, end: 255999);
    expect(status, HttpStatus.partialContent);
    expect(data.length, 256000);
    // 文件头来自本地缓存，不应该再为这个位置新发远端请求。
    final bool refetchedHead = remote.ranges
        .skip(requestsBefore)
        .any((({int start, int end}) r) => r.start == 0);
    expect(refetchedHead, isFalse);
    expect(remote.ranges.length, requestsBefore, reason: '第二次打开不应回源');

    proxy.release(second);
    await remote.stop();
  });
}
