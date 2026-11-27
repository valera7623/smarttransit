import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../core/config.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/local_cache.dart';
import '../routes/transit_route.dart';
import 'stop.dart';

class StopsController extends ChangeNotifier {
  StopsController({required this.api, required this.cache});

  final ApiClient api;
  final LocalCache cache;

  bool _disposed = false;
  List<TransitRoute> routes = const [];
  List<Stop> nearby = const [];
  LatLng center = const LatLng(AppConfig.demoLat, AppConfig.demoLon);
  bool loading = false;
  String? error;

  Future<void> loadRoutes() async {
    try {
      routes = await api.fetchRoutes();
      error = null;
      _emit();
      await cache.write(LocalCache.routesKey, routes.map((route) => route.toJson()).toList());
    } catch (_) {
      final cached = await cache.read(LocalCache.routesKey, maxAge: const Duration(days: 7));
      if (cached is List && routes.isEmpty) {
        routes = [
          for (final item in cached)
            if (item is Map) TransitRoute.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
      _emit();
    }
  }

  Future<void> loadNearby(LatLng point) async {
    center = point;
    loading = nearby.isEmpty;
    _emit();
    try {
      nearby = await api.fetchNearby(point.latitude, point.longitude);
      error = null;
      await cache.write(LocalCache.nearbyKey, nearby.map((stop) => stop.toJson()).toList());
    } catch (error) {
      if (nearby.isEmpty) {
        final cached = await cache.readEntry(LocalCache.nearbyKey);
        if (cached?.value is List) {
          nearby = [
            for (final item in cached!.value as List)
              if (item is Map)
                Stop.fromJson(
                  Map<String, dynamic>.from(item),
                  fetchedAt: cached.savedAt,
                ),
          ];
        }
      }
      final message = error is ApiException ? error.message : 'Не удалось загрузить остановки';
      this.error = nearby.isEmpty ? message : '$message. Показаны сохранённые остановки';
    } finally {
      loading = false;
      _emit();
    }
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
