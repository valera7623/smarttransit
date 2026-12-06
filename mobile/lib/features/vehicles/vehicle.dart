class Vehicle {
  const Vehicle({
    required this.id,
    required this.routeId,
    required this.routeShortName,
    required this.headsign,
    required this.transportType,
    required this.color,
    required this.lat,
    required this.lon,
    required this.bearing,
    required this.speedMps,
    required this.nextStopName,
    required this.dwelling,
    required this.observedAt,
    required this.telemetryGap,
    this.ghost = false,
  });

  final String id;
  final int routeId;
  final String routeShortName;
  final String headsign;
  final String transportType;
  final String color;
  final double lat;
  final double lon;
  final double bearing;
  final double speedMps;
  final String? nextStopName;
  final bool dwelling;
  final DateTime observedAt;
  final bool telemetryGap;
  final bool ghost;

  factory Vehicle.fromJson(Map<String, dynamic> json) {
    return Vehicle(
      id: json['id'] as String,
      routeId: (json['route_id'] as num).toInt(),
      routeShortName: json['route_short_name'] as String,
      headsign: json['headsign'] as String? ?? '',
      transportType: json['transport_type'] as String? ?? 'bus',
      color: json['color'] as String? ?? '#152033',
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
      bearing: (json['bearing'] as num?)?.toDouble() ?? 0,
      speedMps: (json['speed_mps'] as num?)?.toDouble() ?? 0,
      nextStopName: json['next_stop_name'] as String?,
      dwelling: json['dwelling'] == true,
      observedAt: DateTime.parse(json['observed_at'] as String).toUtc(),
      telemetryGap: json['telemetry_gap'] == true,
      ghost: json['ghost'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'route_id': routeId,
    'route_short_name': routeShortName,
    'headsign': headsign,
    'transport_type': transportType,
    'color': color,
    'lat': lat,
    'lon': lon,
    'bearing': bearing,
    'speed_mps': speedMps,
    'next_stop_name': nextStopName,
    'dwelling': dwelling,
    'observed_at': observedAt.toUtc().toIso8601String(),
    'telemetry_gap': telemetryGap,
    'ghost': ghost,
  };
}

class VehicleSnapshot {
  const VehicleSnapshot({
    required this.serverTime,
    required this.degraded,
    required this.message,
    required this.vehicles,
    this.feed,
    this.attributionText = '',
    this.sourceName = '',
    this.sourceUrl = '',
    this.sourceLicense = '',
  });

  final DateTime serverTime;
  final bool degraded;
  final String? message;
  final List<Vehicle> vehicles;
  final Map<String, dynamic>? feed;
  final String attributionText;
  final String sourceName;
  final String sourceUrl;
  final String sourceLicense;

  factory VehicleSnapshot.fromJson(Map<String, dynamic> json) {
    final raw = json['vehicles'];
    final vehicles = <Vehicle>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          vehicles.add(Vehicle.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return VehicleSnapshot(
      serverTime: DateTime.parse(json['server_time'] as String).toUtc(),
      degraded: json['degraded'] == true,
      message: json['message'] as String?,
      vehicles: vehicles,
      feed: json['feed'] is Map ? Map<String, dynamic>.from(json['feed'] as Map) : null,
      attributionText: json['data_attribution_text'] as String? ?? '',
      sourceName: json['data_source_name'] as String? ?? '',
      sourceUrl: json['data_source_url'] as String? ?? '',
      sourceLicense: json['data_license'] as String? ?? '',
    );
  }
}
