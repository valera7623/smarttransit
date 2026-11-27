class TripPoint {
  const TripPoint({required this.lat, required this.lon});

  final double lat;
  final double lon;

  factory TripPoint.fromJson(Map<String, dynamic> json) {
    return TripPoint(lat: (json['lat'] as num).toDouble(), lon: (json['lon'] as num).toDouble());
  }
}

class TripLeg {
  const TripLeg({
    required this.mode,
    required this.durationSeconds,
    required this.distanceM,
    required this.instruction,
    required this.routeShortName,
    required this.toStopName,
    required this.path,
    this.routeId,
    this.color,
    this.transportType,
    this.approximate = true,
  });

  final String mode;
  final int durationSeconds;
  final int distanceM;
  final String instruction;
  final String? routeShortName;
  final String? toStopName;
  final List<TripPoint> path;
  final int? routeId;
  final String? color;
  final String? transportType;
  final bool approximate;

  factory TripLeg.fromJson(Map<String, dynamic> json) {
    final raw = json['path'];
    return TripLeg(
      mode: json['mode'] as String? ?? 'walk',
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      distanceM: (json['distance_m'] as num?)?.toInt() ?? 0,
      instruction: json['instruction'] as String? ?? '',
      routeShortName: json['route_short_name'] as String?,
      toStopName: json['to_stop_name'] as String?,
      routeId: (json['route_id'] as num?)?.toInt(),
      color: json['color'] as String?,
      transportType: json['transport_type'] as String?,
      approximate: json['approximate'] != false,
      path: [
        if (raw is List)
          for (final item in raw)
            if (item is Map) TripPoint.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}

class Itinerary {
  const Itinerary({
    required this.durationSeconds,
    required this.walkSeconds,
    required this.transfers,
    required this.legs,
    this.label = '',
    this.reliability = 80,
    this.note = '',
  });

  final int durationSeconds;
  final int walkSeconds;
  final int transfers;
  final List<TripLeg> legs;
  final String label;
  final int reliability;
  final String note;

  factory Itinerary.fromJson(Map<String, dynamic> json) {
    final raw = json['legs'];
    return Itinerary(
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      walkSeconds: (json['walk_seconds'] as num?)?.toInt() ?? 0,
      transfers: (json['transfers'] as num?)?.toInt() ?? 0,
      label: json['label'] as String? ?? '',
      reliability: (json['reliability'] as num?)?.toInt() ?? 80,
      note: json['note'] as String? ?? '',
      legs: [
        if (raw is List)
          for (final item in raw)
            if (item is Map) TripLeg.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}
