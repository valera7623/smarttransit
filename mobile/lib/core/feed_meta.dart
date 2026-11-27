import 'freshness/freshness.dart';

class CityInfo {
  const CityInfo({required this.id, required this.name, required this.kind, required this.lat, required this.lon});

  final String id;
  final String name;
  final String kind;
  final double lat;
  final double lon;

  factory CityInfo.fromJson(Map<String, dynamic> json) {
    final center = json['center'];
    return CityInfo(
      id: json['id'] as String? ?? 'spb',
      name: json['name'] as String? ?? 'Город',
      kind: json['kind'] as String? ?? 'live',
      lat: center is Map ? (center['lat'] as num?)?.toDouble() ?? 59.9343 : 59.9343,
      lon: center is Map ? (center['lon'] as num?)?.toDouble() ?? 30.3351 : 30.3351,
    );
  }
}

class FeedMeta {
  const FeedMeta({
    required this.policy,
    required this.lat,
    required this.lon,
    required this.city,
    required this.cityId,
    required this.attribution,
    required this.cities,
  });

  final FreshnessPolicy policy;
  final double lat;
  final double lon;
  final String city;
  final String cityId;
  final String attribution;
  final List<CityInfo> cities;

  static const fallback = FeedMeta(
    policy: FreshnessPolicy(),
    lat: 59.9343,
    lon: 30.3351,
    city: 'Санкт-Петербург',
    cityId: 'spb',
    attribution: 'Портал общественного транспорта Санкт-Петербурга',
    cities: [
      CityInfo(id: 'spb', name: 'Санкт-Петербург', kind: 'live', lat: 59.9343, lon: 30.3351),
      CityInfo(id: 'moscow', name: 'Москва', kind: 'demo', lat: 55.758, lon: 37.620),
    ],
  );

  static List<CityInfo> _cities(Object? raw) {
    final parsed = <CityInfo>[
      if (raw is List)
        for (final item in raw)
          if (item is Map) CityInfo.fromJson(Map<String, dynamic>.from(item)),
    ];
    return parsed.isEmpty ? fallback.cities : parsed;
  }

  factory FeedMeta.fromJson(Map<String, dynamic> json) {
    final center = json['center'];
    final policy = json['freshness'];
    return FeedMeta(
      policy: policy is Map
          ? FreshnessPolicy.fromJson(Map<String, dynamic>.from(policy))
          : const FreshnessPolicy(),
      lat: center is Map ? (center['lat'] as num?)?.toDouble() ?? fallback.lat : fallback.lat,
      lon: center is Map ? (center['lon'] as num?)?.toDouble() ?? fallback.lon : fallback.lon,
      city: json['city'] as String? ?? fallback.city,
      cityId: json['city_id'] as String? ?? fallback.cityId,
      attribution: json['attribution'] as String? ?? fallback.attribution,
      cities: _cities(json['cities']),
    );
  }
}
