// 本地续播记录（Kazumi 同思路：本地先存，服务端只作跨设备备份）。
// 站点 /user/histories 的写入有延迟、也可能乱序，所以「上次看到哪」以本地为准；
// 跨设备的部分由 ProgressRecorder 比较两边的时间戳，取更新的那个。

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// 某一部番剧看到哪儿了。
class ResumePoint {
  const ResumePoint({
    required this.sectionId,
    required this.order,
    required this.position,
    this.finished = false,
    required this.updatedAt,
  });

  /// 这一集的分集 id。
  final int sectionId;

  /// 这一集的序号（从 1 起）。线路不同时分集 id 会变，靠它对位。
  final int order;

  /// 已看的秒数。
  final int position;

  /// 这一集已经看完，下次从下一集的开头播。
  final bool finished;

  final DateTime updatedAt;
}

abstract class ResumeStore {
  Future<ResumePoint?> read(int videoId);
  Future<void> write(int videoId, ResumePoint point);
}

/// SharedPreferences 实现，每部番剧一条，key 形如 `resume.{账号}.{videoId}`。
/// 未登录时账号段为 `anon`。按账号隔离，换账号不会沿用上一个人的进度。
class PrefsResumeStore implements ResumeStore {
  const PrefsResumeStore();

  static const String _prefix = 'resume.';
  static const Duration _maxAge = Duration(days: 30);

  String _keyFor(int videoId) => '$_prefix${AccountScope.namespace}.$videoId';

  @override
  Future<ResumePoint?> read(int videoId) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    // 未登录时兼容旧版无账号段的 key，避免匿名用户升级后丢续播点；
    // 已登录不回退到旧 key（旧 key 不知道属于谁，回退会造成跨账号串数据）。
    String? raw = prefs.getString(_keyFor(videoId));
    if (raw == null && AccountScope.namespace == 'anon') {
      raw = prefs.getString('$_prefix$videoId');
    }
    if (raw == null) {
      return null;
    }
    try {
      final dynamic json = jsonDecode(raw);
      if (json is! Map) {
        return null;
      }
      final dynamic sectionId = json['section_id'];
      final dynamic position = json['position'];
      final DateTime? updatedAt = DateTime.tryParse(json['updated_at']?.toString() ?? '');
      if (sectionId is! int || position is! int || updatedAt == null) {
        return null;
      }
      // 太久以前的记录不再续播。
      if (DateTime.now().difference(updatedAt) > _maxAge) {
        return null;
      }
      return ResumePoint(
        sectionId: sectionId,
        // 旧版本写下的记录没有序号，按 0 处理：只用分集 id 对位。
        order: json['order'] is int ? json['order'] as int : 0,
        position: position,
        finished: json['finished'] == true,
        updatedAt: updatedAt,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(int videoId, ResumePoint point) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyFor(videoId),
      jsonEncode(<String, dynamic>{
        'section_id': point.sectionId,
        'order': point.order,
        'position': point.position,
        'finished': point.finished,
        'updated_at': point.updatedAt.toIso8601String(),
      }),
    );
  }
}
