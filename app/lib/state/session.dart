// 登录态：token 持久化在 SharedPreferences，同时作为 api 层的 TokenStore。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_scope.dart';
import '../data/api.dart';
import '../data/catalog_cache.dart';
import '../data/models.dart';

class Session extends ChangeNotifier implements TokenStore {
  static const _kToken = 'cyc.token';
  static const _kExpires = 'cyc.expiresAt';
  static const _kUser = 'cyc.user';

  late final CycApi api = CycApi(store: this);

  String? _token;
  DateTime? _expiresAt;
  UserInfo? _user;
  bool _ready = false;

  @override
  String? get token => _token;

  @override
  DateTime? get expiresAt => _expiresAt;

  UserInfo? get user => _user;

  bool get isLoggedIn => _token != null && _token!.isNotEmpty;

  bool get ready => _ready;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_kToken);
    final exp = prefs.getString(_kExpires);
    _expiresAt = exp == null ? null : DateTime.tryParse(exp);
    final rawUser = prefs.getString(_kUser);
    if (rawUser != null) {
      try {
        final map = jsonDecode(rawUser);
        if (map is Map<String, dynamic>) _user = UserInfo.fromJson(map);
      } catch (_) {
        _user = null;
      }
    }
    _ready = true;
    // 先确定账号命名空间，再让界面读取任何账号相关的本地缓存。
    _applyAccountScope();
    notifyListeners();
    // 先用本地缓存把界面撑起来，/user/me 放到后台刷新；不要让它拖住启动首帧。
    if (isLoggedIn) {
      unawaited(_refreshProfile());
    }
  }

  Future<void> _refreshProfile() async {
    try {
      final me = await api.me();
      if (me != null) {
        _user = me;
        _applyAccountScope();
        await _persistUser();
        notifyListeners();
      }
    } on ApiException {
      // 网络波动不清登录态；401 会走 onUnauthorized。
    }
  }

  Future<void> _persistUser() async {
    final prefs = await SharedPreferences.getInstance();
    if (_user == null) {
      await prefs.remove(_kUser);
      return;
    }
    await prefs.setString(
      _kUser,
      jsonEncode(<String, dynamic>{
        'id': _user!.id,
        'username': _user!.username,
        'nickname': _user!.nickname,
        'avatar_url': _user!.avatarUrl,
      }),
    );
  }

  Future<UserInfo?> login(String username, String password) async {
    final result = await api.login(username.trim(), password);
    _token = result.session.token;
    _expiresAt = result.session.expiresAt;
    _user = result.user;
    _applyAccountScope();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kToken, _token!);
    if (_expiresAt != null) {
      await prefs.setString(_kExpires, _expiresAt!.toIso8601String());
    } else {
      await prefs.remove(_kExpires);
    }
    await _persistUser();
    notifyListeners();
    return _user;
  }

  /// 同步账号命名空间，并让账号相关的本地缓存整体失效（切换账号 / 登出）。
  void _applyAccountScope() {
    final int? id = isLoggedIn ? _user?.id : null;
    if (AccountScope.currentUserId == id) {
      return;
    }
    AccountScope.set(id);
    CatalogCache.instance.onAccountChanged();
  }

  Future<void> logout() async {
    _token = null;
    _expiresAt = null;
    _user = null;
    _applyAccountScope();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kExpires);
    await prefs.remove(_kUser);
    notifyListeners();
  }

  @override
  Future<void> onTokenRefreshed(String token, DateTime? expiresAt) async {
    _token = token;
    _expiresAt = expiresAt;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kToken, token);
    if (expiresAt != null) {
      await prefs.setString(_kExpires, expiresAt.toIso8601String());
    }
    notifyListeners();
  }

  @override
  Future<void> onUnauthorized() async {
    if (!isLoggedIn) return;
    await logout();
  }
}
