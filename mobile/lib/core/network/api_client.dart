import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/account/auth_session.dart';
import '../../features/routes/transit_route.dart';
import '../../features/favorites/saved_item.dart';
import '../../features/stops/stop.dart';
import '../../features/trip/itinerary.dart';
import '../../features/trip/schedule_notice.dart';
import '../../features/vehicles/feed_status.dart';
import '../../features/vehicles/vehicle.dart';
import '../config.dart';
import '../feed_meta.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.status});
  final String message;
  final int? status;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({required this.deviceId, http.Client? client}) : _client = client ?? http.Client();

  final String deviceId;
  final http.Client _client;
  String? token;
  String city = 'spb';

  Map<String, String> get _headers => {
    'Accept': 'application/json',
    'X-Device-Id': deviceId,
    'X-City': city,
    if (token != null) 'Authorization': 'Bearer $token',
  };

  void close() => _client.close();

  Future<FeedMeta> fetchMeta() async {
    try {
      return FeedMeta.fromJson(await _getMap('/api/v1/meta'));
    } catch (_) {
      // Экран открывается и без /meta: остаются пороги и центр Петербурга.
      return FeedMeta.fallback;
    }
  }

  Future<VehicleSnapshot> fetchVehicles() async {
    return VehicleSnapshot.fromJson(await _getMap('/api/v1/vehicles'));
  }

  Future<List<TransitRoute>> fetchRoutes() async {
    final list = await _getList('/api/v1/routes');
    return [for (final item in list) TransitRoute.fromJson(item)];
  }

  Future<List<Stop>> fetchNearby(double lat, double lon) async {
    final fetchedAt = DateTime.now().toUtc();
    final uri = Uri.parse('${AppConfig.apiRoot}/api/v1/stops/nearby').replace(
      queryParameters: {
        'lat': lat.toStringAsFixed(6),
        'lon': lon.toStringAsFixed(6),
        'radius_m': '${AppConfig.nearbyRadiusM}',
      },
    );
    final list = await _getListUri(uri);
    return [
      for (final item in list) Stop.fromJson(item, fetchedAt: fetchedAt),
    ];
  }

  Future<ScheduleSnapshot> fetchScheduleStatus() async {
    return ScheduleSnapshot.fromJson(await _getMap('/api/v1/schedule/status'));
  }

  Future<FeedStatus> fetchFeedStatus() async {
    return FeedStatus.fromJson(await _getMap('/api/v1/feed/status'));
  }

  Future<List<Arrival>> fetchArrivals(int stopId, {String mode = 'mixed'}) async {
    final fetchedAt = DateTime.now().toUtc();
    final uri = Uri.parse('${AppConfig.apiRoot}/api/v1/stops/$stopId/arrivals').replace(
      queryParameters: {'mode': mode},
    );
    final list = await _getListUri(uri);
    return [
      for (final item in list) Arrival.fromJson(item, fetchedAt: fetchedAt),
    ];
  }

  Future<FavoriteBundle> syncFavorites(Map<String, dynamic> body) async {
    final decoded = await _post('/api/v1/favorites/sync', body);
    if (decoded is! Map) throw ApiException('Неожиданный ответ сервера');
    return FavoriteBundle.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<void> addFavorite(int stopId) async {
    await _empty('PUT', '/api/v1/favorites/$stopId');
  }

  Future<void> removeFavorite(int stopId) async {
    await _empty('DELETE', '/api/v1/favorites/$stopId');
  }

  Future<List<Stop>> searchStops(String query) async {
    final fetchedAt = DateTime.now().toUtc();
    final uri = Uri.parse('${AppConfig.apiRoot}/api/v1/stops/search').replace(
      queryParameters: {'q': query},
    );
    final list = await _getListUri(uri);
    return [for (final item in list) Stop.fromJson(item, fetchedAt: fetchedAt)];
  }

  Future<List<Itinerary>> planTrip({
    required double originLat,
    required double originLon,
    required double destLat,
    required double destLon,
    int? originStopId,
    int? destStopId,
  }) async {
    final decoded = await _post('/api/v1/trips/plan', {
      'origin_lat': originLat,
      'origin_lon': originLon,
      'dest_lat': destLat,
      'dest_lon': destLon,
      'origin_stop_id': originStopId,
      'dest_stop_id': destStopId,
    }, timeout: const Duration(seconds: 25));
    if (decoded is! List) throw ApiException('Неожиданный ответ сервера');
    return [
      for (final item in decoded)
        if (item is Map) Itinerary.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<LegalDocument> legalDocument(String kind) async {
    final json = await _getMap('/api/v1/legal/$kind');
    return LegalDocument.fromJson(json);
  }

  Future<AuthSession> register(String email, String name, String password, {required String consentVersion}) async {
    final decoded = await _post('/api/v1/auth/register', {
      'email': email,
      'name': name,
      'password': password,
      'consent': true,
      'consent_version': consentVersion,
    });
    if (decoded is! Map) throw ApiException('Неожиданный ответ сервера');
    return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<AuthSession> login(String email, String password) async {
    final decoded = await _post('/api/v1/auth/login', {'email': email, 'password': password});
    if (decoded is! Map) throw ApiException('Неожиданный ответ сервера');
    return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<AuthSession> me() async {
    final json = await _getMap('/api/v1/auth/me');
    return AuthSession.fromJson(json);
  }

  Future<AuthSession> resendConfirmation() async {
    final decoded = await _post('/api/v1/auth/resend', {}, timeout: const Duration(seconds: 20));
    if (decoded is! Map) throw ApiException('Неожиданный ответ сервера');
    return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<void> logoutAll() async {
    await _empty('POST', '/api/v1/auth/logout-all');
  }

  Future<AuthSession> acceptConsent(String consentVersion) async {
    final decoded = await _post('/api/v1/auth/consent', {
      'consent': true,
      'consent_version': consentVersion,
    });
    if (decoded is! Map) throw ApiException('Неожиданный ответ сервера');
    return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<void> withdrawConsent() async {
    await _empty('POST', '/api/v1/auth/consent/withdraw');
  }

  Future<AuthSession> changePassword(String currentPassword, String newPassword) async {
    final decoded = await _post('/api/v1/auth/password', {
      'current_password': currentPassword,
      'new_password': newPassword,
    });
    if (decoded is! Map) throw ApiException('Неожиданный ответ сервера');
    return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<Map<String, dynamic>> _getMap(String path) async {
    final decoded = await _decode(await _send('GET', path));
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw ApiException('Неожиданный ответ сервера');
  }

  Future<List<Map<String, dynamic>>> _getList(String path) async {
    return _getListUri(Uri.parse('${AppConfig.apiRoot}$path'));
  }

  Future<List<Map<String, dynamic>>> _getListUri(Uri uri) async {
    final decoded = await _decode(await _request(http.Request('GET', uri)));
    if (decoded is! List) throw ApiException('Неожиданный ответ сервера');
    return [
      for (final item in decoded)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  Future<void> _empty(String method, String path) async {
    await _send(method, path);
  }

  Future<http.Response> _send(String method, String path) {
    return _request(http.Request(method, Uri.parse('${AppConfig.apiRoot}$path')));
  }

  Future<Object?> _post(String path, Map<String, dynamic> body, {Duration? timeout}) async {
    final request = http.Request('POST', Uri.parse('${AppConfig.apiRoot}$path'));
    request.headers['Content-Type'] = 'application/json';
    request.body = jsonEncode(body);
    return _decode(await _request(request, timeout: timeout));
  }

  Future<http.Response> _request(http.Request request, {Duration? timeout}) async {
    request.headers.addAll(_headers);
    try {
      final streamed = await _client.send(request).timeout(timeout ?? const Duration(seconds: 8));
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode >= 400) {
        throw ApiException(_errorMessage(response), status: response.statusCode);
      }
      return response;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException('Сервер не ответил вовремя');
    } on http.ClientException {
      throw ApiException('Нет сети');
    } catch (_) {
      throw ApiException('Не удалось связаться с сервером');
    }
  }

  String _errorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      final detail = decoded is Map ? decoded['detail'] : null;
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List) return 'Проверьте почту, имя и пароль от 8 символов';
    } catch (_) {}
    return 'Сервер ответил ${response.statusCode}';
  }

  Future<Object?> _decode(http.Response response) async {
    if (response.body.isEmpty) return null;
    try {
      return jsonDecode(response.body);
    } catch (_) {
      throw ApiException('Не удалось прочитать ответ сервера');
    }
  }
}

class LegalDocument {
  const LegalDocument({required this.kind, required this.version, required this.title, required this.body});

  final String kind;
  final String version;
  final String title;
  final String body;

  factory LegalDocument.fromJson(Map<String, dynamic> json) {
    return LegalDocument(
      kind: json['kind'] as String? ?? '',
      version: json['version'] as String? ?? '',
      title: json['title'] as String? ?? '',
      body: json['body'] as String? ?? '',
    );
  }
}
