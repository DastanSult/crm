import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';

/// Кто сейчас вошёл. Хранит адрес сервера, токен и данные пользователя.
class Session extends ChangeNotifier {
  Session(this.prefs) {
    final saved = prefs.getString('serverUrl');
    serverUrl = (saved == null || saved.isEmpty) ? defaultServer : saved;
    token = prefs.getString('token');
    final id = prefs.getString('userId');
    if (token != null && id != null) {
      user = AppUser.fromJson({
        'id': id,
        'name': prefs.getString('userName') ?? '',
        'login': prefs.getString('userLogin') ?? '',
        'role': prefs.getString('userRole') ?? 'employee',
      });
    } else {
      token = null;
    }
  }

  // Адрес сервера подставляет run-android.sh / build_apk.sh (--dart-define=SERVER_URL=http://IP:8000).
  // Без него адрес вводится при первом входе. Для Android-эмулятора: http://10.0.2.2:8000.
  static const defaultServer = String.fromEnvironment('SERVER_URL');

  final SharedPreferences prefs;
  late final theme = ThemeSetting(prefs);
  late String serverUrl;
  String? token;
  AppUser? user;
  CrmStore? _store;

  bool get loggedIn => token != null && user != null;

  Api get api => Api(serverUrl, token: token);

  /// Хранилище данных админа (создаётся при первом обращении).
  CrmStore get adminStore => _store ??= CrmStore(Api(serverUrl, token: token), prefs, onUnauthorized: expire);

  Future<void> login(String url, String login, String password) async {
    final base = Api.normalize(url);
    final r = await Api(base).login(login.trim(), password);
    final u = AppUser.fromJson(r['user'] as Map<String, dynamic>);
    serverUrl = base;
    token = r['token'] as String;
    user = u;
    await prefs.setString('serverUrl', base);
    await prefs.setString('token', token!);
    await prefs.setString('userId', u.id);
    await prefs.setString('userName', u.name);
    await prefs.setString('userLogin', u.login);
    await prefs.setString('userRole', u.role);
    _disposeStore();
    notifyListeners();
  }

  Future<void> logout() async {
    try {
      await api.logout();
    } catch (_) {/* сервер недоступен — всё равно выходим */}
    await _clear();
  }

  /// Сервер сказал «не авторизован» (сессия истекла, доступ закрыт).
  void expire() {
    _clear();
  }

  Future<void> _clear() async {
    token = null;
    user = null;
    for (final k in ['token', 'userId', 'userName', 'userLogin', 'userRole']) {
      await prefs.remove(k);
    }
    _disposeStore();
    notifyListeners();
  }

  void _disposeStore() {
    _store?.dispose();
    _store = null;
  }
}
