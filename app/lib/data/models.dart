// 数据模型层：与 https://www.cycani.org/api 的响应字段一一对应。
// 站点是 Vite + React 的单页应用，接口返回统一信封 {code, msg, data}。

String _s(dynamic v) => v == null ? '' : v.toString();

int _i(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

double _d(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

List<String> _strList(dynamic v) {
  if (v is List) {
    return v.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
  }
  return const <String>[];
}

/// 列表 / 搜索 / 推荐 / 排行榜通用的番剧摘要。
class AnimeSummary {
  final int id;
  final int zoneId;
  final String title;
  final String coverUrl;
  final String description;
  final String remarks;
  final String area;
  final String version;
  final String state;
  final int? year;
  final int? weekday;
  final double score;
  final int hits;
  final int total;
  final bool completed;
  final List<String> tags;
  final List<String> categories;

  const AnimeSummary({
    required this.id,
    required this.zoneId,
    required this.title,
    required this.coverUrl,
    required this.description,
    required this.remarks,
    required this.area,
    required this.version,
    required this.state,
    required this.year,
    required this.weekday,
    required this.score,
    required this.hits,
    required this.total,
    required this.completed,
    required this.tags,
    required this.categories,
  });

  factory AnimeSummary.fromJson(Map<String, dynamic> j) {
    final id = _i(j['video_id'] ?? j['id']);
    return AnimeSummary(
      id: id,
      zoneId: _i(j['zone_id']),
      title: _s(j['title']).isEmpty ? '未命名番剧' : _s(j['title']),
      coverUrl: _s(j['cover_url']),
      description: _s(j['description']),
      remarks: _s(j['remarks']),
      area: _s(j['area']),
      version: _s(j['version']),
      state: _s(j['state']),
      year: j['year'] == null ? null : _i(j['year']),
      weekday: j['weekday'] == null ? null : _i(j['weekday']),
      score: _d(j['score']),
      hits: _i(j['hits']),
      total: _i(j['total']),
      completed: j['completed'] == true,
      tags: _strList(j['tags']),
      categories: _strList(j['categories']),
    );
  }

  /// 供磁盘缓存回写用，字段与 [AnimeSummary.fromJson] 对应。
  Map<String, dynamic> toJson() => <String, dynamic>{
        'video_id': id,
        'zone_id': zoneId,
        'title': title,
        'cover_url': coverUrl,
        'description': description,
        'remarks': remarks,
        'area': area,
        'version': version,
        'state': state,
        'year': year,
        'weekday': weekday,
        'score': score,
        'hits': hits,
        'total': total,
        'completed': completed,
        'tags': tags,
        'categories': categories,
      };

  /// 更新集数：'09|周日22:45后' -> 9
  int get updateEpisode {
    final m = RegExp(r'^(\d+)').firstMatch(remarks);
    if (m != null) return int.tryParse(m.group(1)!) ?? total;
    return total;
  }
}

/// 播放线路（detail.play_from）。
class PlaySource {
  final String code;
  final String title;
  final int count;

  const PlaySource({required this.code, required this.title, required this.count});

  factory PlaySource.fromJson(Map<String, dynamic> j) => PlaySource(
        code: _s(j['code']),
        title: _s(j['title']).isEmpty ? _s(j['code']) : _s(j['title']),
        count: _i(j['count']),
      );
}

/// 单集。
class AnimeSection {
  final int id;
  final String title;
  final int order;

  const AnimeSection({required this.id, required this.title, required this.order});

  factory AnimeSection.fromJson(Map<String, dynamic> j, [int index = 0]) {
    final order = _i(j['order'], index + 1);
    return AnimeSection(
      id: _i(j['id']),
      title: _s(j['title']).isEmpty ? '第 $order 集' : _s(j['title']),
      order: order,
    );
  }
}

/// 番剧详情。
class AnimeDetail {
  final AnimeSummary base;
  final String subtitle;
  final String englishTitle;
  final String publishDate;
  final String director;
  final String writer;
  final String language;
  final List<String> actors;
  final List<PlaySource> sources;
  final List<AnimeSection> sections;
  final int watchSectionId;

  /// 服务端记录的已看秒数。
  ///
  /// 站点接口里 `watch_progress.progress` 是**毫秒**（Web 端上报 `currentTime * 1000`、
  /// 显示时再 `/1000`），这里解析时统一换算成秒，避免和播放器里的 Duration 混淆。
  final double watchProgress;

  /// 服务端续播记录的更新时间；没看过或站点没给时为 null。
  final DateTime? watchUpdatedAt;

  const AnimeDetail({
    required this.base,
    required this.subtitle,
    required this.englishTitle,
    required this.publishDate,
    required this.director,
    required this.writer,
    required this.language,
    required this.actors,
    required this.sources,
    required this.sections,
    required this.watchSectionId,
    required this.watchProgress,
    this.watchUpdatedAt,
  });

  factory AnimeDetail.fromJson(Map<String, dynamic> j) {
    // 服务端字段类型异常时按空列表处理，别把 TypeError 抛到页面外面（页面只接 ApiException）。
    final Object? rawSections = j['sections'];
    final List<Object?> sectionList = rawSections is List ? rawSections : const <Object?>[];
    final sections = <AnimeSection>[];
    for (var i = 0; i < sectionList.length; i++) {
      final raw = sectionList[i];
      if (raw is Map<String, dynamic>) {
        sections.add(AnimeSection.fromJson(raw, i));
      }
    }
    sections.sort((a, b) => a.order.compareTo(b.order));
    final Object? rawPlayFrom = j['play_from'];
    final rawSources = rawPlayFrom is List ? rawPlayFrom : const <Object?>[];
    final progress = j['watch_progress'];
    return AnimeDetail(
      base: AnimeSummary.fromJson(j),
      subtitle: _s(j['subtitle']),
      englishTitle: _s(j['english_title']),
      publishDate: _s(j['publish_date']),
      director: _strList(j['director']).join('、'),
      writer: _s(j['writer']),
      language: _s(j['language']),
      actors: _strList(j['actor']),
      sources: rawSources
          .whereType<Map<String, dynamic>>()
          .map(PlaySource.fromJson)
          .where((e) => e.code.isNotEmpty)
          .toList(),
      sections: sections,
      watchSectionId: progress is Map ? _i(progress['section_id']) : 0,
      watchProgress: progress is Map ? _d(progress['progress']) / 1000 : 0,
      watchUpdatedAt: progress is Map ? DateTime.tryParse(progress['update_time']?.toString() ?? '') : null,
    );
  }
}

/// /v2/sections/{id}/play-url 返回的播放地址。
class PlayInfo {
  final String name;
  final String url;

  const PlayInfo({required this.name, required this.url});

  factory PlayInfo.fromJson(Map<String, dynamic> j) =>
      PlayInfo(name: _s(j['name']).isEmpty ? '默认线路' : _s(j['name']), url: _s(j['url']));
}

/// 弹幕。
class DanmakuItem {
  final String content;
  final double timePoint;
  final String mode;
  final int color;

  const DanmakuItem({
    required this.content,
    required this.timePoint,
    required this.mode,
    required this.color,
  });

  factory DanmakuItem.fromJson(Map<String, dynamic> j) => DanmakuItem(
        content: _s(j['content']),
        timePoint: _d(j['time_point']),
        mode: _s(j['mode']),
        color: _i(j['color'], 0xFFFFFF),
      );
}

/// 首页推荐区块（/index/recommend 的 list 元素）。
class RecommendBlock {
  final String name;
  final int zoneId;
  final List<AnimeSummary> videos;

  const RecommendBlock({required this.name, required this.zoneId, required this.videos});

  factory RecommendBlock.fromJson(Map<String, dynamic> j) {
    final Object? videos = j['videos'];
    final raw = videos is List ? videos : const <Object?>[];
    return RecommendBlock(
      name: _s(j['name']).isEmpty ? '推荐' : _s(j['name']),
      zoneId: _i(j['zone_id']),
      videos: raw.whereType<Map<String, dynamic>>().map(AnimeSummary.fromJson).toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'zone_id': zoneId,
        'videos': <Map<String, dynamic>>[for (final AnimeSummary v in videos) v.toJson()],
      };
}

/// 放送时间表区块（/index/weekday）。
class WeekdayBlock {
  final int weekday;
  final List<AnimeSummary> videos;

  const WeekdayBlock({required this.weekday, required this.videos});

  factory WeekdayBlock.fromJson(Map<String, dynamic> j) {
    final Object? videos = j['videos'];
    final raw = videos is List ? videos : const <Object?>[];
    return WeekdayBlock(
      weekday: _i(j['weekday']),
      videos: raw.whereType<Map<String, dynamic>>().map(AnimeSummary.fromJson).toList(),
    );
  }

  static const List<String> labels = <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  Map<String, dynamic> toJson() => <String, dynamic>{
        'weekday': weekday,
        'videos': <Map<String, dynamic>>[for (final AnimeSummary v in videos) v.toJson()],
      };
}

/// 分区（/video-zones），带筛选条件。
class Zone {
  final int id;
  final String name;
  final List<String> categories;
  final List<String> years;

  const Zone({required this.id, required this.name, required this.categories, required this.years});

  factory Zone.fromJson(Map<String, dynamic> j) {
    final filters = j['filters'];
    final map = filters is Map ? filters : const {};
    return Zone(
      id: _i(j['id']),
      name: _s(j['name']).isEmpty ? '分区' : _s(j['name']),
      categories: _strList(map['categories']),
      years: _strList(map['years']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'filters': <String, dynamic>{
          'categories': categories,
          'years': years,
        },
      };

  /// /videos 的 order_by 只认这三种（站点 Web 端就是这三个），固定从高到低。
  static const List<String> sorts = <String>['update_time', 'hits', 'score'];
  static const Map<String, String> sortLabels = <String, String>{
    'update_time': '最近更新',
    'hits': '热度',
    'score': '评分',
  };
}

/// 站点排行榜里的一个榜单（/ranks）。
/// [type] 是周期：daily / weekly / monthly / all_time（站点也可能给 day / week / month 这类别名）。
class RankInfo {
  final int id;
  final String name;
  final String type;
  final int videoCount;

  const RankInfo({required this.id, required this.name, required this.type, required this.videoCount});

  factory RankInfo.fromJson(Map<String, dynamic> j) => RankInfo(
        id: _i(j['id']),
        name: _s(j['name']).isEmpty ? '默认榜单' : _s(j['name']),
        type: _s(j['type']).toLowerCase(),
        videoCount: _i(j['video_count']),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'type': type,
        'video_count': videoCount,
      };

  /// 这个榜单属于哪个周期（把 day/week/month/all 这些别名归一）。
  String get period {
    switch (type) {
      case 'day':
        return 'daily';
      case 'week':
        return 'weekly';
      case 'month':
        return 'monthly';
      case 'all':
      case 'total':
        return 'all_time';
      default:
        return type;
    }
  }
}

/// 分页容器。
class Paged<T> {
  final List<T> items;
  final int total;
  final int page;
  final int pageSize;

  const Paged({required this.items, required this.total, required this.page, required this.pageSize});
}

/// 登录用户。
class UserInfo {
  final int id;
  final String username;
  final String nickname;
  final String avatarUrl;

  const UserInfo({
    required this.id,
    required this.username,
    required this.nickname,
    required this.avatarUrl,
  });

  factory UserInfo.fromJson(Map<String, dynamic> j) => UserInfo(
        id: _i(j['id']),
        username: _s(j['username']),
        nickname: _s(j['nickname']),
        avatarUrl: _s(j['avatar_url']),
      );

  String get displayName => nickname.isNotEmpty ? nickname : (username.isNotEmpty ? username : '未命名用户');
}

/// 登录态。
class AuthSession {
  final String token;
  final DateTime? expiresAt;
  final UserInfo? user;

  const AuthSession({required this.token, this.expiresAt, this.user});
}
