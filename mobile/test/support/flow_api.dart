import 'package:http/http.dart' as http;
import 'package:smart_transit/core/feed_meta.dart';
import 'package:smart_transit/core/network/api_client.dart';
import 'package:smart_transit/features/favorites/saved_item.dart';
import 'package:smart_transit/features/stops/stop.dart';
import 'package:smart_transit/features/trip/schedule_notice.dart';
import 'package:smart_transit/features/vehicles/feed_status.dart';
import 'package:smart_transit/features/vehicles/vehicle.dart';

/// Ответы без сети. Сценарии сами решают, когда синхронизация избранного падает.
class FlowApi extends ApiClient {
  FlowApi({this.offline = false}) : super(deviceId: 'flow-test', client: _BlockedClient());

  bool offline;
  Map<String, dynamic>? lastSync;

  static final fetchedAt = DateTime.utc(2026, 11, 28, 1);

  static Stop sampleStop({List<Arrival> arrivals = const []}) {
    return Stop(
      id: 42,
      name: 'Невский проспект',
      code: '42',
      lat: 59.9343,
      lon: 30.3351,
      distanceM: 180,
      arrivals: arrivals,
      fetchedAt: fetchedAt,
    );
  }

  static Arrival timetableArrival() {
    return Arrival(
      routeId: 191,
      routeShortName: '191',
      headsign: 'Улица Дыбенко',
      transportType: 'bus',
      color: '#1F9D78',
      vehicleId: null,
      etaSeconds: 240,
      uncertaintySeconds: 0,
      observedAt: null,
      dwelling: false,
      message: 'по расписанию',
      fetchedAt: fetchedAt,
      source: 'schedule',
    );
  }

  @override
  Future<FeedMeta> fetchMeta() async => FeedMeta.fallback;

  @override
  Future<List<Stop>> fetchNearby(double lat, double lon) async => [sampleStop()];

  @override
  Future<List<Arrival>> fetchArrivals(int stopId, {String mode = 'mixed'}) async {
    return [timetableArrival()];
  }

  @override
  Future<VehicleSnapshot> fetchVehicles() async {
    return VehicleSnapshot(
      serverTime: fetchedAt,
      degraded: false,
      message: null,
      vehicles: const [],
    );
  }

  @override
  Future<FeedStatus> fetchFeedStatus() async {
    return FeedStatus(
      serverTime: fetchedAt,
      vehiclesTotal: 0,
      vehiclesOnline: 0,
      ageMedianSeconds: null,
      routesTotal: 0,
      routesLive: 0,
      routesLivePercent: 0,
      level: 'offline',
      degraded: false,
      message: null,
      notice: null,
    );
  }

  @override
  Future<ScheduleSnapshot> fetchScheduleStatus() async {
    return const ScheduleSnapshot(state: 'ready', message: 'Расписание готово');
  }

  @override
  Future<FavoriteBundle> syncFavorites(Map<String, dynamic> body) async {
    lastSync = body;
    if (offline) throw ApiException('нет сети');
    final posted = body['stops'];
    if (posted is! List || posted.isEmpty) {
      return const FavoriteBundle(stops: [], routes: [], trips: []);
    }
    final first = Map<String, dynamic>.from(posted.first as Map);
    if (first['deleted'] == true) {
      return const FavoriteBundle(stops: [], routes: [], trips: []);
    }
    return FavoriteBundle(stops: [sampleStop()], routes: const [], trips: const []);
  }
}

class _BlockedClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    throw ApiException('тест не ходит в сеть');
  }
}
