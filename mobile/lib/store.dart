import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'util.dart';

class CrmStore extends ChangeNotifier {
  CrmStore(this.api, this.prefs, {this.onUnauthorized}) {
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => refresh());
  }

  Api api;
  final SharedPreferences prefs;
  final void Function()? onUnauthorized;
  Timer? _timer;
  bool _disposed = false;

  List<Client> clients = [];
  List<Deal> deals = [];
  List<Act> acts = [];
  List<AppUser> users = [];
  bool loaded = false;
  String? error;

  String get serverUrl => api.base;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> setServer(String url) async {
    api = Api(url, token: api.token);
    await prefs.setString('serverUrl', api.base);
    await refresh();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    try {
      final d = await api.all();
      final u = await api.users();
      clients = (d['clients'] as List).map((e) => Client.fromJson(e as Map<String, dynamic>)).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      deals = (d['deals'] as List).map((e) => Deal.fromJson(e as Map<String, dynamic>)).toList();
      acts = (d['acts'] as List).map((e) => Act.fromJson(e as Map<String, dynamic>)).toList();
      users = u.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
      error = null;
    } on ApiException catch (e) {
      if (_disposed) return;
      if (e.unauthorized) {
        onUnauthorized?.call();
        return;
      }
      error = e.message;
    } catch (_) {
      error = 'Не удалось прочитать ответ сервера';
    }
    loaded = true;
    notifyListeners();
  }

  /// Выполняет действие на сервере и обновляет данные. Возвращает true при успехе.
  Future<bool> run(Future<void> Function() action, {void Function(String msg)? onError}) async {
    try {
      await action();
    } on ApiException catch (e) {
      if (e.unauthorized) {
        onUnauthorized?.call();
        return false;
      }
      onError?.call(e.message);
      return false;
    } catch (_) {
      onError?.call('Что-то пошло не так');
      return false;
    }
    await refresh();
    return true;
  }

  String userName(String? id) {
    if (id == null) return '';
    for (final u in users) {
      if (u.id == id) return u.name;
    }
    return 'сотрудник удалён';
  }

  Client? clientById(String id) {
    for (final c in clients) {
      if (c.id == id) return c;
    }
    return null;
  }

  List<Deal> dealsOf(String clientId) => deals.where((d) => d.clientId == clientId).toList()
    ..sort((a, b) {
      final o = (b.isOpen ? 1 : 0) - (a.isOpen ? 1 : 0);
      return o != 0 ? o : b.updatedAt.compareTo(a.updatedAt);
    });

  List<Act> actsOf(String clientId) => acts.where((a) => a.clientId == clientId).toList()
    ..sort((a, b) => b.at.compareTo(a.at));

  int lastContact(Client c) {
    var last = c.createdAt;
    for (final a in acts) {
      if (a.clientId == c.id && a.type != 'system' && a.at > last) last = a.at;
    }
    return last;
  }

  // ---- сводка ----
  List<Deal> get openDeals => deals.where((d) => d.isOpen).toList();
  int get openAmount => openDeals.fold(0, (s, d) => s + d.amount);
  List<Deal> get wonThisMonth {
    final now = DateTime.now();
    final ms = DateTime(now.year, now.month, 1).millisecondsSinceEpoch;
    return deals.where((d) => d.stage == 'won' && (d.closedAt ?? 0) >= ms).toList();
  }

  List<Deal> get dueDeals {
    final t = todayStr();
    return openDeals.where((d) => d.nextDate.isNotEmpty && d.nextDate.compareTo(t) <= 0).toList();
  }
}
