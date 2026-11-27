class FeedStatus {
  const FeedStatus({
    required this.serverTime,
    required this.vehiclesTotal,
    required this.vehiclesOnline,
    required this.ageMedianSeconds,
    required this.routesTotal,
    required this.routesLive,
    required this.routesLivePercent,
    required this.level,
    required this.degraded,
    required this.message,
    required this.notice,
  });

  final DateTime serverTime;
  final int vehiclesTotal;
  final int vehiclesOnline;
  final double? ageMedianSeconds;
  final int routesTotal;
  final int routesLive;
  final int routesLivePercent;
  final String level;
  final bool degraded;
  final String? message;
  final String? notice;

  factory FeedStatus.fromJson(Map<String, dynamic> json) {
    return FeedStatus(
      serverTime: DateTime.parse(json['server_time'] as String).toUtc(),
      vehiclesTotal: (json['vehicles_total'] as num?)?.toInt() ?? 0,
      vehiclesOnline: (json['vehicles_online'] as num?)?.toInt() ?? 0,
      ageMedianSeconds: (json['age_median_seconds'] as num?)?.toDouble(),
      routesTotal: (json['routes_total'] as num?)?.toInt() ?? 0,
      routesLive: (json['routes_live'] as num?)?.toInt() ?? 0,
      routesLivePercent: (json['routes_live_percent'] as num?)?.toInt() ?? 0,
      level: json['level'] as String? ?? 'offline',
      degraded: json['degraded'] == true,
      message: json['message'] as String?,
      notice: json['notice'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'server_time': serverTime.toUtc().toIso8601String(),
    'vehicles_total': vehiclesTotal,
    'vehicles_online': vehiclesOnline,
    'age_median_seconds': ageMedianSeconds,
    'routes_total': routesTotal,
    'routes_live': routesLive,
    'routes_live_percent': routesLivePercent,
    'level': level,
    'degraded': degraded,
    'message': message,
    'notice': notice,
  };
}
