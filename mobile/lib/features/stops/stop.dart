class Arrival {
  const Arrival({
    required this.routeId,
    required this.routeShortName,
    required this.headsign,
    required this.transportType,
    required this.color,
    required this.vehicleId,
    required this.etaSeconds,
    required this.uncertaintySeconds,
    required this.observedAt,
    required this.dwelling,
    required this.message,
    required this.fetchedAt,
    this.source = 'realtime',
  });

  final int routeId;
  final String routeShortName;
  final String headsign;
  final String transportType;
  final String color;
  final String? vehicleId;
  final int? etaSeconds;
  final int uncertaintySeconds;
  final DateTime? observedAt;
  final bool dwelling;
  final String? message;
  final DateTime fetchedAt;
  final String source;

  factory Arrival.fromJson(Map<String, dynamic> json, {required DateTime fetchedAt}) {
    final observed = json['observed_at'];
    return Arrival(
      routeId: (json['route_id'] as num).toInt(),
      routeShortName: json['route_short_name'] as String? ?? '',
      headsign: json['headsign'] as String? ?? '',
      transportType: json['transport_type'] as String? ?? 'bus',
      color: json['color'] as String? ?? '#152033',
      vehicleId: json['vehicle_id'] as String?,
      etaSeconds: (json['eta_seconds'] as num?)?.toInt(),
      uncertaintySeconds: (json['uncertainty_seconds'] as num?)?.toInt() ?? 0,
      observedAt: observed == null ? null : DateTime.parse(observed as String).toUtc(),
      dwelling: json['dwelling'] == true,
      message: json['message'] as String?,
      fetchedAt: fetchedAt,
      source: json['source'] as String? ?? 'realtime',
    );
  }

  Map<String, dynamic> toJson() => {
    'route_id': routeId,
    'route_short_name': routeShortName,
    'headsign': headsign,
    'transport_type': transportType,
    'color': color,
    'vehicle_id': vehicleId,
    'eta_seconds': etaSeconds,
    'uncertainty_seconds': uncertaintySeconds,
    'observed_at': observedAt?.toUtc().toIso8601String(),
    'dwelling': dwelling,
    'message': message,
    'source': source,
  };
}

class Stop {
  const Stop({
    required this.id,
    required this.name,
    required this.code,
    required this.lat,
    required this.lon,
    required this.distanceM,
    required this.arrivals,
    required this.fetchedAt,
    this.version,
  });

  final int id;
  final String name;
  final String code;
  final double lat;
  final double lon;
  final double? distanceM;
  final List<Arrival> arrivals;
  final DateTime fetchedAt;
  final int? version;

  factory Stop.fromJson(Map<String, dynamic> json, {required DateTime fetchedAt}) {
    final raw = json['arrivals'];
    final arrivals = <Arrival>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          arrivals.add(
            Arrival.fromJson(Map<String, dynamic>.from(item), fetchedAt: fetchedAt),
          );
        }
      }
    }
    return Stop(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String? ?? 'Остановка',
      code: json['code'] as String? ?? '',
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
      distanceM: (json['distance_m'] as num?)?.toDouble(),
      arrivals: arrivals,
      fetchedAt: fetchedAt,
      version: (json['version'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'code': code,
    'lat': lat,
    'lon': lon,
    'distance_m': distanceM,
    'arrivals': arrivals.map((item) => item.toJson()).toList(),
    if (version != null) 'version': version,
  };

  Stop copyWith({List<Arrival>? arrivals, DateTime? fetchedAt}) {
    return Stop(
      id: id,
      name: name,
      code: code,
      lat: lat,
      lon: lon,
      distanceM: distanceM,
      arrivals: arrivals ?? this.arrivals,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      version: version,
    );
  }
}
