// 当前登录账号的标识，用来给「按账号隔离」的本地数据（历史 / 追番缓存、
// 本机续播记录）打命名空间，避免 A 登出、B 登录后读到 A 的数据。
//
// 由 [Session] 在启动恢复、登录、登出时更新；未登录时用 'anon'。

class AccountScope {
  AccountScope._();

  static int? currentUserId;

  /// 可直接拼进缓存 / SharedPreferences key 的命名空间。
  static String get namespace => currentUserId?.toString() ?? 'anon';

  static void set(int? userId) {
    currentUserId = userId;
  }
}
