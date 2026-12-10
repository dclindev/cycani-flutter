// 接口契约测试：钉死「我们和站点说的是同一种语言」。
//
// 这个站点的参数错误是静默的——传错参数名、排序字段、总数位置，服务器照样 200 + 数据。
// 单测/组件测试都发现不了，只有断言「发出去的请求长什么样」才能拦住。
// 覆盖的是这次踩过的坑：/videos 的 tag/order_by、pager.total、进度毫秒单位、分集翻页。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cycani/data/api.dart';
import 'package:cycani/data/models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记住每次请求，并按 handler 返回 {code, msg, data} 信封。
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Map<String, dynamic> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(handler(options)),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _TokenStore implements TokenStore {
  @override
  String? get token => 'test-token';

  @override
  DateTime? get expiresAt => null;

  @override
  Future<void> onTokenRefreshed(String token, DateTime? expiresAt) async {}

  @override
  Future<void> onUnauthorized() async {}
}

CycApi _api(_RecordingAdapter adapter, {TokenStore? store}) {
  final Dio dio = Dio(BaseOptions(baseUrl: CycApi.baseUrl));
  dio.httpClientAdapter = adapter;
  return CycApi(store: store, dio: dio);
}

class _TallyStore implements TokenStore {
  int unauthorized = 0;

  @override
  String? get token => 't';

  @override
  DateTime? get expiresAt => null;

  @override
  Future<void> onTokenRefreshed(String token, DateTime? expiresAt) async {}

  @override
  Future<void> onUnauthorized() async {
    unauthorized++;
  }
}

/// 受保护接口一律 401；刷新接口抛网络超时，用来验证「瞬时失败不登出」。
class _RefreshFailAdapter implements HttpClientAdapter {
  int refreshCalls = 0;
  Completer<void>? gate;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.contains('/auth/refresh')) {
      refreshCalls++;
      final Completer<void>? g = gate;
      if (g != null) await g.future;
      throw DioException(requestOptions: options, type: DioExceptionType.connectionTimeout);
    }
    return ResponseBody.fromString(
      jsonEncode(<String, dynamic>{'code': 401, 'msg': 'expired'}),
      401,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('/videos：分类用 tag、排序用 order_by、总数在 pager.total', () {
    late _RecordingAdapter adapter;
    late CycApi api;

    setUp(() {
      adapter = _RecordingAdapter((RequestOptions _) => <String, dynamic>{
            'code': 0,
            'msg': '',
            'data': <String, dynamic>{
              'list': <Map<String, dynamic>>[
                <String, dynamic>{'video_id': 1, 'title': '测试番剧'},
              ],
              'pager': <String, dynamic>{'page': 1, 'page_size': 24, 'total': 3310},
            },
          });
      api = _api(adapter);
    });

    test('请求参数和站点 Web 端一致', () async {
      final Paged<AnimeSummary> paged = await api.videos(
        zoneId: 1,
        page: 2,
        pageSize: 24,
        category: '原创',
        year: '2024',
        orderBy: 'hits',
      );

      final RequestOptions req = adapter.requests.single;
      expect(req.path, '/videos');
      final Map<String, dynamic> q = req.queryParameters;
      expect(q['zone_id'], 1);
      expect(q['page'], 2);
      expect(q['page_size'], 24);
      expect(q['tag'], '原创', reason: '分类参数名必须是 tag');
      expect(q['year'], '2024');
      expect(q['order_by'], 'hits', reason: '排序参数名必须是 order_by');
      // 这几个是错的写法，发出去会被站点静默忽略
      expect(q.containsKey('categories'), isFalse);
      expect(q.containsKey('sort'), isFalse);
      expect(q.containsKey('order'), isFalse);

      // 总数读 pager.total，而不是顶层 total（否则永远只能翻一页）
      expect(paged.total, 3310);
      expect(paged.items.single.id, 1);
    });

    test('不传分类/年份时，对应参数不出现', () async {
      await api.videos(zoneId: 2);
      final Map<String, dynamic> q = adapter.requests.single.queryParameters;
      expect(q.containsKey('tag'), isFalse);
      expect(q.containsKey('year'), isFalse);
      expect(q['order_by'], 'update_time');
    });
  });

  test('/videos/search：总数同样读 pager.total', () async {
    final _RecordingAdapter adapter = _RecordingAdapter((RequestOptions _) => <String, dynamic>{
          'code': 0,
          'data': <String, dynamic>{
            'list': <Map<String, dynamic>>[
              <String, dynamic>{'video_id': 7, 'title': '搜索结果'},
            ],
            'pager': <String, dynamic>{'page': 1, 'page_size': 24, 'total': 68},
          },
        });
    final CycApi api = _api(adapter);

    final Paged<AnimeSummary> paged = await api.search('鬼');
    expect(paged.total, 68);
    final Map<String, dynamic> q = adapter.requests.single.queryParameters;
    expect(q['q'], '鬼');
  });

  test('上报进度：秒 → 毫秒，并带登录头', () async {
    final _RecordingAdapter adapter = _RecordingAdapter(
      (RequestOptions _) => <String, dynamic>{'code': 0, 'data': null},
    );
    final CycApi api = _api(adapter, store: _TokenStore());

    await api.reportProgress(sectionId: 101, progressSeconds: 726, durationSeconds: 1452);

    final RequestOptions req = adapter.requests.single;
    expect(req.path, '/user/histories/report');
    expect(req.method, 'POST');
    final Map<String, dynamic> body = req.data as Map<String, dynamic>;
    expect(body['section_id'], 101);
    expect(body['progress'], 726000, reason: '站点用毫秒：12:06 = 726000');
    expect(body['duration'], 1452000);
    expect(req.headers['Authorization'], 'Bearer test-token');
  });

  test('详情接口：watch_progress 的毫秒换算成秒', () async {
    final _RecordingAdapter adapter = _RecordingAdapter((RequestOptions _) => <String, dynamic>{
          'code': 0,
          'data': <String, dynamic>{
            'video_id': 3935,
            'title': '测试番剧',
            'watch_progress': <String, dynamic>{
              'section_id': 102,
              'progress': 726000,
              'update_time': '2026-12-06 21:00:00',
            },
          },
        });
    final CycApi api = _api(adapter);

    final AnimeDetail detail = await api.detail(3935);
    expect(detail.watchSectionId, 102);
    expect(detail.watchProgress, 726);
  });

  test('分集列表：page_size=100，按 pager.total 翻页拉全量', () async {
    final _RecordingAdapter adapter = _RecordingAdapter((RequestOptions options) {
      final int page = options.queryParameters['page'] as int;
      final List<Map<String, dynamic>> list = page == 1
          ? <Map<String, dynamic>>[
              for (int i = 1; i <= 100; i++) <String, dynamic>{'id': i, 'title': '第 $i 集'},
            ]
          : <Map<String, dynamic>>[
              for (int i = 101; i <= 150; i++) <String, dynamic>{'id': i, 'title': '第 $i 集'},
            ];
      return <String, dynamic>{
        'code': 0,
        'data': <String, dynamic>{
          'list': list,
          'pager': <String, dynamic>{'page': page, 'page_size': 100, 'total': 150},
        },
      };
    });
    final CycApi api = _api(adapter);

    final List<AnimeSection> sections = await api.allSections(3935, 'main');

    expect(sections.length, 150);
    expect(adapter.requests.length, 2);
    for (final RequestOptions req in adapter.requests) {
      expect(req.queryParameters['player_code'], 'main');
      expect(req.queryParameters['page_size'], 100);
    }
    expect(sections.first.order, 1);
    expect(sections.last.order, 150);
  });

  test('排行榜：解析榜单 id / 周期别名', () async {
    final _RecordingAdapter adapter = _RecordingAdapter((RequestOptions _) => <String, dynamic>{
          'code': 0,
          'data': <String, dynamic>{
            'list': <Map<String, dynamic>>[
              <String, dynamic>{'id': 1, 'name': 'TV番组', 'type': 'weekly', 'video_count': 20},
              <String, dynamic>{'id': 2, 'name': '剧场番组', 'type': 'week', 'video_count': 20},
            ],
          },
        });
    final CycApi api = _api(adapter);

    final List<RankInfo> ranks = await api.ranks();
    expect(ranks.length, 2);
    expect(ranks.first.id, 1);
    expect(ranks.first.period, 'weekly');
    expect(ranks.last.period, 'weekly', reason: 'week 要归一成 weekly');
  });

  test('刷新令牌遇到网络异常：保留登录态，只报网络错误', () async {
    final _RefreshFailAdapter adapter = _RefreshFailAdapter();
    final _TallyStore store = _TallyStore();
    final Dio dio = Dio(BaseOptions(baseUrl: CycApi.baseUrl))..httpClientAdapter = adapter;
    final CycApi api = CycApi(store: store, dio: dio);

    await expectLater(
      api.me(),
      throwsA(isA<ApiException>().having((ApiException e) => e.message, 'message', contains('网络异常'))),
    );
    expect(store.unauthorized, 0, reason: '网络抖动不能把用户登出');
  });

  test('多个受鉴权请求同时 401，只发起一次刷新', () async {
    final _RefreshFailAdapter adapter = _RefreshFailAdapter();
    final Completer<void> gate = Completer<void>();
    adapter.gate = gate;
    final _TallyStore store = _TallyStore();
    final Dio dio = Dio(BaseOptions(baseUrl: CycApi.baseUrl))..httpClientAdapter = adapter;
    final CycApi api = CycApi(store: store, dio: dio);

    final Future<void> a = expectLater(api.me(), throwsA(isA<ApiException>()));
    final Future<void> b = expectLater(api.favorites(), throwsA(isA<ApiException>()));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    gate.complete();
    await Future.wait<void>(<Future<void>>[a, b]);

    expect(adapter.refreshCalls, 1, reason: '并发 401 应共用同一次刷新');
  });
}
