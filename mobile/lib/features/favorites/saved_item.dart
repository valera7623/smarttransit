import '../stops/stop.dart';

class SavedRoute {
  const SavedRoute({
    required this.routeId,
    required this.shortName,
    required this.longName,
    required this.transportType,
    required this.color,
    required this.updatedAt,
    this.version,
  });

  final int routeId;
  final String shortName;
  final String longName;
  final String transportType;
  final String color;
  final DateTime updatedAt;
  final int? version;

  factory SavedRoute.fromJson(Map<String, dynamic> json) {
    return SavedRoute(
      routeId: (json['route_id'] as num).toInt(),
      shortName: json['short_name'] as String? ?? '',
      longName: json['long_name'] as String? ?? '',
      transportType: json['transport_type'] as String? ?? 'bus',
      color: json['color'] as String? ?? '#152033',
      updatedAt: DateTime.tryParse('${json['updated_at']}')?.toUtc() ?? DateTime.now().toUtc(),
      version: (json['version'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'route_id': routeId,
    'short_name': shortName,
    'long_name': longName,
    'transport_type': transportType,
    'color': color,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    if (version != null) 'version': version,
  };
}

class SavedTrip {
  const SavedTrip({
    required this.originStopId,
    required this.destStopId,
    required this.originName,
    required this.destName,
    required this.updatedAt,
    this.version,
  });

  final int originStopId;
  final int destStopId;
  final String originName;
  final String destName;
  final DateTime updatedAt;
  final int? version;

  factory SavedTrip.fromJson(Map<String, dynamic> json) {
    return SavedTrip(
      originStopId: (json['origin_stop_id'] as num).toInt(),
      destStopId: (json['dest_stop_id'] as num).toInt(),
      originName: json['origin_name'] as String? ?? '',
      destName: json['dest_name'] as String? ?? '',
      updatedAt: DateTime.tryParse('${json['updated_at']}')?.toUtc() ?? DateTime.now().toUtc(),
      version: (json['version'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'origin_stop_id': originStopId,
    'dest_stop_id': destStopId,
    'origin_name': originName,
    'dest_name': destName,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    if (version != null) 'version': version,
  };
}

class FavoriteRevision {
  const FavoriteRevision({
    required this.kind,
    required this.version,
    required this.deleted,
    required this.conflict,
    this.stopId,
    this.routeId,
    this.originStopId,
    this.destStopId,
  });

  final String kind;
  final int version;
  final bool deleted;
  final bool conflict;
  final int? stopId;
  final int? routeId;
  final int? originStopId;
  final int? destStopId;

  factory FavoriteRevision.fromJson(Map<String, dynamic> json) {
    return FavoriteRevision(
      kind: json['kind'] as String? ?? '',
      version: (json['version'] as num?)?.toInt() ?? 0,
      deleted: json['deleted'] == true,
      conflict: json['conflict'] == true,
      stopId: (json['stop_id'] as num?)?.toInt(),
      routeId: (json['route_id'] as num?)?.toInt(),
      originStopId: (json['origin_stop_id'] as num?)?.toInt(),
      destStopId: (json['dest_stop_id'] as num?)?.toInt(),
    );
  }
}

class FavoriteBundle {
  const FavoriteBundle({
    required this.stops,
    required this.routes,
    required this.trips,
    this.revisions = const [],
    this.conflicts = const [],
  });

  final List<Stop> stops;
  final List<SavedRoute> routes;
  final List<SavedTrip> trips;
  final List<FavoriteRevision> revisions;
  final List<FavoriteRevision> conflicts;

  factory FavoriteBundle.fromJson(Map<String, dynamic> json) {
    final fetchedAt = DateTime.now().toUtc();
    final stops = json['stops'];
    final routes = json['routes'];
    final trips = json['trips'];
    final revisions = json['revisions'];
    final conflicts = json['conflicts'];
    return FavoriteBundle(
      revisions: _revisions(revisions),
      conflicts: _revisions(conflicts),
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

  static List<FavoriteRevision> _revisions(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) FavoriteRevision.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Map<String, dynamic> toJson() => {
    'stops': stops.map((item) => item.toJson()).toList(),
    'routes': routes.map((item) => item.toJson()).toList(),
    'trips': trips.map((item) => item.toJson()).toList(),
  };
}
