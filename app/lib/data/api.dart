// 接口层：cycani.org 的 Web 客户端（Vite/React）在 bundle 里使用
//   baseURL = "/api"，统一信封 {code, msg, data}，鉴权头 Authorization: Bearer <token>，
//   并带三个自定义头：X-App-Name / X-App-Version / X-Time-Zone。
// 这里用 dio 复刻同一套协议。

import 'dart:developer' as developer;

import 'package:dio/dio.dart';

import 'models.dart';

/// 诊断开关：`flutter build apk --dart-define=NET_LOG=true` 时把每个请求打到 logcat。
const bool _netLog = bool.fromEnvironment('NET_LOG');

class ApiException implements Exception {
  final String message;
  final int code;
  final int? status;

  const ApiException(this.message, {this.code = -1, this.status});

  bool get unauthorized => status == 401 || code == 401;
  bool get authChanged => status == 409 || code == 409;

  @override
  String toString() => message;
}

/// 刷新令牌的结果：成功 / 服务端明确拒绝（需登出）/ 瞬时失败（网络问题，保留登录态）。
enum _RefreshOutcome { success, rejected, transient }

/// 登录态仓储：api 层只依赖这两个回调，避免和 UI 状态耦合。
abstract class TokenStore {
  String? get token;
  DateTime? get expiresAt;
  Future<void> onTokenRefreshed(String token, DateTime? expiresAt);
  Future<void> onUnauthorized();
}

class CycApi {
  static const String origin = 'https://www.cycani.org';
  static const String baseUrl = '$origin/api/';

  final Dio _dio;
  final TokenStore? store;

  /// [dio] 只给测试用：注入一个带假 adapter 的 Dio，不联网。
  CycApi({this.store, Dio? dio})
      : _dio = dio ?? Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 25),
          responseType: ResponseType.json,
          headers: <String, dynamic>{
            'Accept': 'application/json',
            'X-App-Name': 'cyc_web',
            'X-App-Version': 'cycweb',
            'X-Time-Zone': 'Asia/Shanghai',
            'Referer': '$origin/',
            'Origin': origin,
            'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
          },
        )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final token = store?.token;
        if (token != null && token.isNotEmpty) {
          options.headers['Authorization'] =
              token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token';
        }
        handler.next(options);
      },
    ));
  }

  /// 统一请求 + 信封解包 + 401 自动刷新重试一次。
  Future<dynamic> _request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? query,
    Object? body,
    bool auth = false,
    bool retried = false,
    Map<String, String>? headers,
  }) async {
    if (auth) {
      final token = store?.token;
      if (token == null || token.isEmpty) {
        throw const ApiException('请先登录后再继续操作。', code: 401, status: 401);
      }
    }
    final Response<dynamic> resp;
    if (_netLog) developer.log('[net] $method $path', name: 'cycani.net');
    try {
      resp = await _dio.request<dynamic>(
        path,
        queryParameters: query,
        data: body,
        options: Options(method: method, contentType: 'application/json', headers: headers),
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      final msg = data is Map ? (data['msg']?.toString() ?? '') : '';
      final code = data is Map ? (data['code'] is int ? data['code'] as int : -1) : -1;
      if (status == 401 && !retried && auth) {
        final _RefreshOutcome outcome = await _refresh();
        if (outcome == _RefreshOutcome.success) {
          return _request(path,
              method: method,
              query: query,
              body: body,
              auth: auth,
              retried: true,
              headers: headers);
        }
        if (outcome == _RefreshOutcome.transient) {
          // 刷新期间网络抖动 / 超时：不是凭证失效，保留登录态，让用户稍后重试。
          throw ApiException(
            '网络异常，暂时无法验证登录状态，请检查网络后重试。',
            code: code,
            status: status,
          );
        }
        await store?.onUnauthorized();
      }
      if (status == 401) throw const ApiException('登录已过期，请重新登录。', code: 401, status: 401);
      throw ApiException(
        msg.isNotEmpty ? msg : '网络异常（${status ?? e.type.name}），请稍后重试。',
        code: code,
        status: status,
      );
    }

    final data = resp.data;
    if (data == null) return null;
    if (data is! Map) return data;
    final code = data['code'] is int ? data['code'] as int : -1;
    if (code != 0) {
      throw ApiException(
        (data['msg']?.toString().isNotEmpty ?? false) ? data['msg'].toString() : '请求失败，请稍后重试。',
        code: code,
        status: resp.statusCode,
      );
    }
    return data['data'];
  }

  /// 正在进行的刷新请求：多个受鉴权请求同时 401 时共用同一次刷新，
  /// 避免并发打 /auth/refresh（服务端若轮换 refresh token，会互相把对方作废）。
  Future<_RefreshOutcome>? _refreshing;

  Future<_RefreshOutcome> _refresh() {
    final Future<_RefreshOutcome>? running = _refreshing;
    if (running != null) return running;
    final Future<_RefreshOutcome> future = _doRefresh();
    _refreshing = future;
    future.whenComplete(() {
      if (identical(_refreshing, future)) _refreshing = null;
    });
    return future;
  }

  Future<_RefreshOutcome> _doRefresh() async {
    final token = store?.token;
    if (token == null || token.isEmpty) return _RefreshOutcome.rejected;
    try {
      final data = await _request('/auth/refresh', method: 'POST', auth: true, retried: true);
      if (data is Map && data['token'] != null) {
        await store?.onTokenRefreshed(
          data['token'].toString(),
          _parseDate(data['expires_at']),
        );
        return _RefreshOutcome.success;
      }
      // 请求成功但没有新令牌，视为服务端拒绝了这次刷新。
      return _RefreshOutcome.rejected;
    } on ApiException catch (e) {
      // 只有明确的鉴权失败才登出；网络异常等瞬时错误保留登录态。
      if (e.unauthorized || e.authChanged) return _RefreshOutcome.rejected;
      return _RefreshOutcome.transient;
    }
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v * 1000);
    return DateTime.tryParse(v.toString());
  }

  List<dynamic> _list(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final raw = data['list'] ?? data['items'] ?? data['sections'];
      if (raw is List) return raw;
    }
    return const <dynamic>[];
  }

  /// 列表接口的总条数：站点把它放在 `pager.total`，个别接口在顶层 `total`。
  /// 读不到就退回当前页条数（至少不会因为 0 把“还有下一页”误判成到底）。
  int _totalOf(dynamic data, int fallback) {
    if (data is Map) {
      if (data['pager'] is Map) return _intAt(data['pager'], 'total', fallback);
      if (data['total'] is num) return (data['total'] as num).toInt();
    }
    return fallback;
  }

  int _intAt(dynamic data, String key, int fallback) {
    if (data is Map && data[key] is num) return (data[key] as num).toInt();
    return fallback;
  }

  // ---------------------------------------------------------------- 目录

  Future<List<RecommendBlock>> recommend() async {
    final data = await _request('/index/recommend');
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(RecommendBlock.fromJson)
        .where((e) => e.videos.isNotEmpty)
        .toList();
  }

  Future<List<WeekdayBlock>> weekday({int? weekday}) async {
    final data = await _request('/index/weekday',
        query: weekday == null ? null : <String, dynamic>{'weekday': weekday});
    return _list(data).whereType<Map<String, dynamic>>().map(WeekdayBlock.fromJson).toList();
  }

  Future<List<Zone>> zones() async {
    final data = await _request('/video-zones');
    final items = _list(data).whereType<Map<String, dynamic>>().map(Zone.fromJson).toList();
    // 去掉站点文案型「分类资源不代表全部资源」这类非筛选值。
    return items
        .map((z) => Zone(
              id: z.id,
              name: z.name,
              categories: z.categories.where((c) => c.length <= 8).toList(),
              years: z.years,
            ))
        .toList();
  }

  /// 番剧列表。参数名照站点 Web 端：分类是 `tag`、排序是 `order_by`
  /// （只有 `update_time` / `hits` / `score` 三种，且固定从高到低，没有单独的升/降序参数）。
  Future<Paged<AnimeSummary>> videos({
    required int zoneId,
    int page = 1,
    int pageSize = 24,
    String? category,
    String? year,
    String orderBy = 'update_time',
  }) async {
    final data = await _request('/videos', query: <String, dynamic>{
      'zone_id': zoneId,
      'page': page,
      'page_size': pageSize,
      if (category != null && category.isNotEmpty) 'tag': category,
      if (year != null && year.isNotEmpty) 'year': year,
      'order_by': orderBy,
    });
    final items = _list(data).whereType<Map<String, dynamic>>().map(AnimeSummary.fromJson).toList();
    return Paged(
      items: items,
      total: _totalOf(data, items.length),
      page: page,
      pageSize: pageSize,
    );
  }

  Future<Paged<AnimeSummary>> search(String keyword, {int page = 1, int pageSize = 24}) async {
    final data = await _request('/videos/search', query: <String, dynamic>{
      'q': keyword,
      'page': page,
      'page_size': pageSize,
    });
    final items = _list(data).whereType<Map<String, dynamic>>().map(AnimeSummary.fromJson).toList();
    return Paged(
      items: items,
      total: _totalOf(data, items.length),
      page: page,
      pageSize: pageSize,
    );
  }

  Future<List<AnimeSummary>> rankVideos(int rankId) async {
    final data = await _request('/ranks/$rankId/videos');
    return _list(data).whereType<Map<String, dynamic>>().map(AnimeSummary.fromJson).toList();
  }

  Future<List<RankInfo>> ranks() async {
    final data = await _request('/ranks');
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(RankInfo.fromJson)
        .where((RankInfo r) => r.id > 0)
        .toList();
  }

  Future<List<AnimeSummary>> recommendations(int videoId, {int limit = 12}) async {
    final data = await _request('/videos/$videoId/recommendations',
        query: <String, dynamic>{'limit': limit});
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(AnimeSummary.fromJson)
        .where((e) => e.id != videoId)
        .toList();
  }

  // ---------------------------------------------------------------- 详情 / 播放

  Future<AnimeDetail> detail(int videoId) async {
    final data = await _request('/videos/$videoId');
    if (data is! Map<String, dynamic>) {
      throw const ApiException('番剧不存在或已下架', code: 404, status: 404);
    }
    return AnimeDetail.fromJson(data);
  }

  /// 某一线路下的全部分集（站点 Web 端 page_size 上限 100，内部翻页拉全量）。
  Future<List<AnimeSection>> allSections(int videoId, String playerCode) async {
    final out = <AnimeSection>[];
    var page = 1;
    while (page <= 20) {
      final data = await _request('/videos/$videoId/sections', query: <String, dynamic>{
        'player_code': playerCode,
        'page': page,
        'page_size': 100,
      });
      final items = _list(data);
      if (items.isEmpty) break;
      for (final raw in items) {
        if (raw is Map<String, dynamic>) {
          out.add(AnimeSection.fromJson(raw, out.length));
        }
      }
      final total = data is Map && data['pager'] is Map ? _intAt(data['pager'], 'total', out.length) : out.length;
      if (out.length >= total) break;
      page++;
    }
    return out;
  }

  /// 取真实播放地址。站点要求登录，未登录会直接返回 401。
  ///
  /// 这里必须用官方 App 的身份（`cyc_android`）请求：后端按 X-App-Name 分配 CDN，
  /// `cyc_web` 拿到的是海外节点（*.cycstream.com，单连接只有几百 KB/s），
  /// `cyc_android` 才会给国内的 `vhub.babel.gold`（官方 App 用的就是这条线路）。
  /// 其它接口仍保持 web 身份，避免影响字段/行为。
  Future<PlayInfo> playUrl(int sectionId) async {
    final data = await _request(
      '/v2/sections/$sectionId/play-url',
      auth: true,
      headers: const <String, String>{
        'X-App-Name': 'cyc_android',
        'X-App-Version': '5.6.1',
      },
    );
    if (data is! Map<String, dynamic>) {
      throw const ApiException('播放地址获取失败', code: -1);
    }
    final info = PlayInfo.fromJson(data);
    if (info.url.isEmpty) throw const ApiException('播放地址为空，可能该集已下架', code: 404);
    return info;
  }

  Future<List<DanmakuItem>> danmaku(int sectionId) async {
    final data = await _request('/sections/$sectionId/danmaku');
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(DanmakuItem.fromJson)
        .where((e) => e.content.isNotEmpty)
        .toList();
  }

  /// 发送弹幕：POST /danmaku {section_id, content, time_point, mode, color}
  Future<void> sendDanmaku({
    required int sectionId,
    required String content,
    required double timePoint,
    String mode = 'normal',
    int? color,
  }) async {
    await _request('/danmaku', method: 'POST', auth: true, body: <String, dynamic>{
      'section_id': sectionId,
      'content': content,
      'time_point': timePoint,
      'mode': mode,
      if (color != null) 'color': color,
    });
  }
  /// 上报观看进度。[progress] / [duration] 的单位是**秒**，这里换算成站点要的毫秒。
  ///
  /// 站点 Web 端就是按毫秒上报的（`Math.round(currentTime * 1000)`），历史页显示时再 `/1000`。
  /// 站点 Go 后端这两个字段是 int，所以取整后发，传 double 会反序列化失败。
  Future<void> reportProgress({
    required int sectionId,
    required int progressSeconds,
    required int durationSeconds,
  }) async {
    await _request('/user/histories/report',
        method: 'POST',
        auth: true,
        body: <String, dynamic>{
          'section_id': sectionId,
          'progress': (progressSeconds * 1000).round(),
          'duration': (durationSeconds * 1000).round(),
        });
  }

  // ---------------------------------------------------------------- 账户

  Future<({AuthSession session, UserInfo? user})> login(String username, String password) async {
    final data = await _request('/auth/login',
        method: 'POST', body: <String, dynamic>{'username': username, 'password': password});
    if (data is! Map || data['token'] == null) {
      throw const ApiException('登录失败，请稍后重试。', code: -1);
    }
    final user = data['user'] is Map<String, dynamic>
        ? UserInfo.fromJson(data['user'] as Map<String, dynamic>)
        : null;
    return (
      session: AuthSession(
        token: data['token'].toString(),
        expiresAt: _parseDate(data['expires_at']),
        user: user,
      ),
      user: user,
    );
  }

  Future<UserInfo?> me() async {
    final data = await _request('/user/me', auth: true);
    if (data is Map<String, dynamic>) return UserInfo.fromJson(data);
    return null;
  }

  Future<void> sendEmailCode(String email, {String type = 'register'}) async {
    await _request('/auth/send-code',
        method: 'POST', body: <String, dynamic>{'email': email, 'type': type});
  }

  Future<void> register({
    required String username,
    required String password,
    required String email,
    required String emailCode,
    String? nickname,
  }) async {
    await _request('/v2/auth/register',
        method: 'POST',
        body: <String, dynamic>{
          'username': username,
          'password': password,
          'nickname': (nickname == null || nickname.isEmpty) ? null : nickname,
          'email': email,
          'email_code': emailCode,
        });
  }

  Future<List<AnimeSummary>> favorites({int page = 1, int pageSize = 24}) async {
    final data = await _request('/user/favorites',
        auth: true, query: <String, dynamic>{'page': page, 'page_size': pageSize});
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map((e) => e['video'] is Map<String, dynamic>
            ? AnimeSummary.fromJson(e['video'] as Map<String, dynamic>)
            : AnimeSummary.fromJson(e))
        .toList();
  }

  Future<void> setFavorite(int videoId, {String category = 'watching'}) async {
    await _request('/user/favorites',
        method: 'POST',
        auth: true,
        body: <String, dynamic>{'video_id': videoId, 'category': category});
  }

  Future<void> removeFavorite(int videoId) async {
    await _request('/user/favorites/batch-delete',
        method: 'POST', auth: true, body: <String, dynamic>{'video_ids': <int>[videoId]});
  }

  /// 单部番剧的追番状态（/user/favorites/{id} → {favorited, category}）
  Future<bool> isFavorite(int videoId) async {
    final data = await _request('/user/favorites/$videoId', auth: true);
    if (data is Map) return data['favorited'] == true;
    return false;
  }

  /// 删除观看历史（按视频维度批量删）
  Future<void> deleteHistories(List<int> videoIds) async {
    await _request(
      '/user/histories/batch-delete',
      method: 'POST',
      auth: true,
      body: <String, dynamic>{'video_ids': videoIds},
    );
  }

  /// 清空全部观看历史
  Future<void> clearHistories() async {
    await _request('/user/histories/clear', method: 'POST', auth: true);
  }
  Future<List<Map<String, dynamic>>> histories({int pageSize = 20}) async {
    final data = await _request('/user/histories',
        auth: true, query: <String, dynamic>{'page_size': pageSize});
    return _list(data).whereType<Map<String, dynamic>>().toList();
  }
}
