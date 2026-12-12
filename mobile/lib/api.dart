import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  final String message;
  final bool network;
  final bool unauthorized;
  final bool notFound;
  ApiException(this.message, {this.network = false, this.unauthorized = false, this.notFound = false});
  @override
  String toString() => message;
}

class Api {
  final String base;
  final String? token;
  Api(String url, {this.token}) : base = normalize(url);

  static String normalize(String url) {
    var u = url.trim();
    if (u.isEmpty) return u;
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'http://$u';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  static const _timeout = Duration(seconds: 8);
  static const _uploadTimeout = Duration(seconds: 90);

  Map<String, String> get authHeaders => {if (token != null) 'Authorization': 'Bearer $token'};

  Future<dynamic> _call(String method, String path, [Object? body]) async {
    if (base.isEmpty) throw ApiException('Не указан адрес сервера', network: true);
    final uri = Uri.parse('$base/api$path');
    final file = body is Uint8List;
    final headers = {'Content-Type': file ? 'application/octet-stream' : 'application/json; charset=utf-8', ...authHeaders};
    http.Response r;
    try {
      switch (method) {
        case 'GET':
          r = await http.get(uri, headers: headers).timeout(_timeout);
        case 'POST':
          r = await http.post(uri, headers: headers, body: file ? body : jsonEncode(body ?? {})).timeout(file ? _uploadTimeout : _timeout);
        case 'PUT':
          r = await http.put(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(_timeout);
        default:
          r = await http.delete(uri, headers: headers).timeout(_timeout);
      }
    } catch (_) {
      throw ApiException('Нет связи с сервером', network: true);
    }
    if (r.statusCode >= 400) {
      var msg = 'Ошибка ${r.statusCode}';
      try {
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final d = j['detail'];
        if (d is String) {
          msg = d;
        } else if (d is List && d.isNotEmpty && d[0] is Map) {
          msg = (d[0]['msg'] as String? ?? msg).replaceFirst('Value error, ', '');
        }
      } catch (_) {}
      throw ApiException(msg, unauthorized: r.statusCode == 401 && path != '/auth/login', notFound: r.statusCode == 404);
    }
    if (r.statusCode == 204 || r.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<Map<String, dynamic>> all() async => (await _call('GET', '/all')) as Map<String, dynamic>;
  Future<void> health() => _call('GET', '/health');

  // ---- вход ----
  Future<Map<String, dynamic>> login(String login, String password) async =>
      (await _call('POST', '/auth/login', {'login': login, 'password': password})) as Map<String, dynamic>;
  Future<void> logout() => _call('POST', '/auth/logout');
  Future<Map<String, dynamic>> me() async => (await _call('GET', '/auth/me')) as Map<String, dynamic>;
  Future<List<dynamic>> users() async => (await _call('GET', '/users')) as List<dynamic>;

  // ---- сотрудник ----
  Future<List<dynamic>> workOrders() async => (await _call('GET', '/work/orders')) as List<dynamic>;
  Future<void> takeOrder(String id) => _call('POST', '/work/orders/$id/take');
  Future<void> doneOrder(String id) => _call('POST', '/work/orders/$id/done');
  Future<void> releaseOrder(String id) => _call('POST', '/work/orders/$id/release');

  Future<void> createClient(Map<String, dynamic> d) => _call('POST', '/clients', d);
  Future<void> updateClient(String id, Map<String, dynamic> d) => _call('PUT', '/clients/$id', d);
  Future<void> deleteClient(String id) => _call('DELETE', '/clients/$id');

  /// Возвращает id нового заказа.
  Future<String> createDeal(Map<String, dynamic> d) async => (await _call('POST', '/deals', d))['id'] as String;
  Future<void> updateDeal(String id, Map<String, dynamic> d) => _call('PUT', '/deals/$id', d);
  Future<void> moveDeal(String id, String stage) => _call('POST', '/deals/$id/move', {'stage': stage});
  Future<void> deleteDeal(String id) => _call('DELETE', '/deals/$id');

  // ---- фото заказа ----
  String photoUrl(String id, {bool thumb = false}) => '$base/api/photos/$id${thumb ? '?thumb=1' : ''}';
  Future<Photo> addPhoto(String orderId, Uint8List bytes) async =>
      Photo.fromJson((await _call('POST', '/orders/$orderId/photos', bytes)) as Map<String, dynamic>);
  Future<void> deletePhoto(String id) async {
    try {
      await _call('DELETE', '/photos/$id');
    } on ApiException catch (e) {
      if (!e.notFound) rethrow; // уже удалили с другого устройства
    }
  }

  Future<void> addAct(Map<String, dynamic> d) => _call('POST', '/acts', d);
  Future<void> deleteAct(String id) => _call('DELETE', '/acts/$id');

  Future<void> seedDemo() => _call('POST', '/demo');
  Future<void> clearDemo() => _call('DELETE', '/demo');
}
