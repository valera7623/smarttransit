import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class CacheEntry {
  const CacheEntry({required this.savedAt, required this.value});

  final DateTime savedAt;
  final Object? value;
}

/// Короткий кэш последних удачных ответов. Нужен, когда сеть пропала
/// между открытием приложения и следующим пакетом.
class LocalCache {
  static const vehiclesKey = 'cache.vehicles';
  static const nearbyKey = 'cache.nearby';
  static const favoritesKey = 'cache.favorites';
  static const routesKey = 'cache.routes';
  static const feedKey = 'cache.feed';

  Future<void> write(String key, Object value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      key,
      jsonEncode({
        'saved_at': DateTime.now().toUtc().toIso8601String(),
        'value': value,
      }),
    );
  }

  Future<CacheEntry?> readEntry(
    String key, {
    Duration maxAge = const Duration(hours: 12),
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final saved = DateTime.tryParse('${decoded['saved_at']}');
    if (saved == null) return null;
    final savedAt = saved.toUtc();
    if (DateTime.now().toUtc().difference(savedAt) > maxAge) return null;
    return CacheEntry(savedAt: savedAt, value: decoded['value']);
  }

  Future<Object?> read(
    String key, {
    Duration maxAge = const Duration(hours: 12),
  }) async {
    final entry = await readEntry(key, maxAge: maxAge);
    return entry?.value;
  }
}
