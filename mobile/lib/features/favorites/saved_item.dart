import '../stops/stop.dart';

class SavedRoute {
  const SavedRoute({
    required this.routeId,
    required this.shortName,
    required this.longName,
    required this.transportType,
    required this.color,
    required this.updatedAt,
  });

  final int routeId;
  final String shortName;
  final String longName;
  final String transportType;
  final String color;
  final DateTime updatedAt;

  factory SavedRoute.fromJson(Map<String, dynamic> json) {
    return SavedRoute(
      routeId: (json['route_id'] as num).toInt(),
      shortName: json['short_name'] as String? ?? '',
      longName: json['long_name'] as String? ?? '',
      transportType: json['transport_type'] as String? ?? 'bus',
      color: json['color'] as String? ?? '#152033',
      updatedAt: DateTime.tryParse('${json['updated_at']}')?.toUtc() ?? DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
    'route_id': routeId,
    'short_name': shortName,
    'long_name': longName,
    'transport_type': transportType,
    'color': color,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };
}

class SavedTrip {
  const SavedTrip({
    required this.originStopId,
    required this.destStopId,
    required this.originName,
    required this.destName,
    required this.updatedAt,
  });

  final int originStopId;
  final int destStopId;
  final String originName;
  final String destName;
  final DateTime updatedAt;

  factory SavedTrip.fromJson(Map<String, dynamic> json) {
    return SavedTrip(
      originStopId: (json['origin_stop_id'] as num).toInt(),
      destStopId: (json['dest_stop_id'] as num).toInt(),
      originName: json['origin_name'] as String? ?? '',
      destName: json['dest_name'] as String? ?? '',
      updatedAt: DateTime.tryParse('${json['updated_at']}')?.toUtc() ?? DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
    'origin_stop_id': originStopId,
    'dest_stop_id': destStopId,
    'origin_name': originName,
    'dest_name': destName,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };
}

class FavoriteBundle {
  const FavoriteBundle({required this.stops, required this.routes, required this.trips});

  final List<Stop> stops;
  final List<SavedRoute> routes;
  final List<SavedTrip> trips;

  factory FavoriteBundle.fromJson(Map<String, dynamic> json) {
    final fetchedAt = DateTime.now().toUtc();
    final stops = json['stops'];
    final routes = json['routes'];
    final trips = json['trips'];
    return FavoriteBundle(
      stops: [
        if (stops is List)
          for (final item in stops)
            if (item is Map) Stop.fromJson(Map<String, dynamic>.from(item), fetchedAt: fetchedAt),
      ],
      routes: [
        if (routes is List)
          for (final item in routes)
            if (item is Map) SavedRoute.fromJson(Map<String, dynamic>.from(item)),
      ],
      trips: [
        if (trips is List)
          for (final item in trips)
            if (item is Map) SavedTrip.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
    'stops': stops.map((item) => item.toJson()).toList(),
    'routes': routes.map((item) => item.toJson()).toList(),
    'trips': trips.map((item) => item.toJson()).toList(),
  };
}
