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
    required this.sourceName,
    required this.sourceUrl,
    required this.sourceLicense,
    required this.cities,
  });

  final FreshnessPolicy policy;
  final double lat;
  final double lon;
  final String city;
  final String cityId;
  // Текст с /meta. Запасные строки ниже совпадают с backend/app/services/cities.py
  // и нужны только пока ответ ещё не пришёл.
  final String attribution;
  final String sourceName;
  final String sourceUrl;
  final String sourceLicense;
  final List<CityInfo> cities;

  static const fallback = FeedMeta(
    policy: FreshnessPolicy(),
    lat: 59.9343,
    lon: 30.3351,
    city: 'Санкт-Петербург',
    cityId: 'spb',
    attribution: 'Данные: Комитет по транспорту СПб',
    sourceName: 'Комитет по транспорту Санкт-Петербурга (СПб ГКУ «Организатор перевозок»)',
    sourceUrl: 'https://transport.orgp.spb.ru',
    sourceLicense: 'Open Government Data License',
    cities: [
      CityInfo(id: 'spb', name: 'Санкт-Петербург', kind: 'live', lat: 59.9343, lon: 30.3351),
      CityInfo(id: 'moscow', name: 'Москва', kind: 'demo', lat: 55.758, lon: 37.620),
    ],
  );

  static String? _text(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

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
      attribution: _text(json['data_attribution_text']) ?? _text(json['attribution']) ?? fallback.attribution,
      sourceName: _text(json['data_source_name']) ?? '',
      sourceUrl: _text(json['data_source_url']) ?? '',
      sourceLicense: _text(json['data_license']) ?? '',
      cities: _cities(json['cities']),
    );
  }
}
