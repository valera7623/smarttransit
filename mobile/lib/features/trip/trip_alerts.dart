import 'dart:math' as math;

import 'itinerary.dart';

/// Пороги предупреждения общие для экрана и фонового сервиса.
enum AlertLevel { none, soon, alight }

class TripAlerts {
  static const soonMeters = 450.0;
  static const alightMeters = 160.0;
  static const advanceMeters = 70.0;

  static AlertLevel levelFor(double meters) {
    if (meters <= alightMeters) return AlertLevel.alight;
    if (meters <= soonMeters) return AlertLevel.soon;
    return AlertLevel.none;
  }

  /// Остаток пути по линии маршрута: до ближайшей точки и дальше по вершинам.
  static double remainingAlong(double lat, double lon, List<TripPoint> path) {
    if (path.isEmpty) return double.infinity;
    var nearest = 0;
    var nearestMeters = double.infinity;
    for (var i = 0; i < path.length; i++) {
      final meters = haversine(lat, lon, path[i].lat, path[i].lon);
      if (meters < nearestMeters) {
        nearestMeters = meters;
        nearest = i;
      }
    }
    var total = nearestMeters;
    for (var i = nearest; i < path.length - 1; i++) {
      total += haversine(path[i].lat, path[i].lon, path[i + 1].lat, path[i + 1].lon);
    }
    return total;
  }

  static double haversine(double lat1, double lon1, double lat2, double lon2) {
    const earth = 6371000.0;
    final dLat = _rad(lat2 - lat1);
    final dLon = _rad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.sin(dLon / 2) * math.sin(dLon / 2);
    return 2 * earth * math.asin(math.min(1, math.sqrt(a)));
  }

  static double _rad(double degrees) => degrees * math.pi / 180;

  static String? message(AlertLevel level, String? stopName) {
    final name = (stopName == null || stopName.isEmpty) ? 'нужная остановка' : stopName;
    switch (level) {
      case AlertLevel.alight:
        return 'Выходите: $name';
      case AlertLevel.soon:
        return 'Скоро выходить: $name';
      case AlertLevel.none:
        return null;
    }
  }
}
