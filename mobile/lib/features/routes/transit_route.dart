class ShapePoint {
  const ShapePoint({required this.lat, required this.lon});

  final double lat;
  final double lon;

  factory ShapePoint.fromJson(Map<String, dynamic> json) {
    return ShapePoint(
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {'lat': lat, 'lon': lon};
}

class RouteStop {
  const RouteStop({
    required this.id,
    required this.name,
    required this.lat,
    required this.lon,
  });

  final int id;
  final String name;
  final double lat;
  final double lon;

  factory RouteStop.fromJson(Map<String, dynamic> json) {
    return RouteStop(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String? ?? '',
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'lat': lat,
    'lon': lon,
  };
}

class TransitRoute {
  const TransitRoute({
    required this.id,
    required this.shortName,
    required this.longName,
    required this.transportType,
    required this.color,
    required this.stops,
    this.shape = const [],
  });

  final int id;
  final String shortName;
  final String longName;
  final String transportType;
  final String color;
  final List<RouteStop> stops;
  final List<ShapePoint> shape;

  factory TransitRoute.fromJson(Map<String, dynamic> json) {
    final raw = json['stops'];
    final stops = <RouteStop>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          stops.add(RouteStop.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final rawShape = json['shape'];
    final shape = <ShapePoint>[];
    if (rawShape is List) {
      for (final item in rawShape) {
        if (item is Map) shape.add(ShapePoint.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return TransitRoute(
      id: (json['id'] as num).toInt(),
      shortName: json['short_name'] as String? ?? '',
      longName: json['long_name'] as String? ?? '',
      transportType: json['transport_type'] as String? ?? 'bus',
      color: json['color'] as String? ?? '#152033',
      stops: stops,
      shape: shape,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'short_name': shortName,
    'long_name': longName,
    'transport_type': transportType,
    'color': color,
    'stops': stops.map((stop) => stop.toJson()).toList(),
    'shape': shape.map((point) => point.toJson()).toList(),
  };
}
