import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'itinerary.dart';

class StoredTrip {
  const StoredTrip({required this.itinerary, required this.legIndex, required this.riding});

  final Itinerary itinerary;
  final int legIndex;
  final bool riding;

  Map<String, dynamic> toJson() => {
    'legIndex': legIndex,
    'riding': riding,
    'itinerary': {
      'duration_seconds': itinerary.durationSeconds,
      'walk_seconds': itinerary.walkSeconds,
      'transfers': itinerary.transfers,
      'legs': [
        for (final leg in itinerary.legs)
          {
            'mode': leg.mode,
            'duration_seconds': leg.durationSeconds,
            'distance_m': leg.distanceM,
            'instruction': leg.instruction,
            'route_short_name': leg.routeShortName,
            'to_stop_name': leg.toStopName,
            'route_id': leg.routeId,
            'color': leg.color,
            'transport_type': leg.transportType,
            'approximate': leg.approximate,
            'path': [
              for (final point in leg.path) {'lat': point.lat, 'lon': point.lon},
            ],
          },
      ],
    },
  };

  static StoredTrip? fromJson(Map<String, dynamic> json) {
    final raw = json['itinerary'];
    if (raw is! Map) return null;
    return StoredTrip(
      itinerary: Itinerary.fromJson(Map<String, dynamic>.from(raw)),
      legIndex: (json['legIndex'] as num?)?.toInt() ?? 0,
      riding: json['riding'] == true,
    );
  }
}

class TripStore {
  static const key = 'active_trip';

  static Future<void> save(StoredTrip trip) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(trip.toJson()));
  }

  static Future<StoredTrip?> load() async {
    final prefs = await SharedPreferences.getInstance();
    // Фоновый изолят держит свою копию настроек, её нужно перечитать с диска.
    await prefs.reload();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return StoredTrip.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}
