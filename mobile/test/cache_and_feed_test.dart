import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_transit/core/clock.dart';
import 'package:smart_transit/core/storage/local_cache.dart';
import 'package:smart_transit/features/vehicles/feed_status.dart';
import 'package:smart_transit/features/vehicles/realtime_controller.dart';
import 'package:smart_transit/features/vehicles/vehicle.dart';

import 'support/flow_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('просроченный кэш не возвращается', () async {
    final cache = LocalCache();
    await cache.write('cache.probe', {'ok': true});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await cache.read('cache.probe', maxAge: const Duration(milliseconds: 1)), isNull);
    expect(await cache.read('cache.probe', maxAge: const Duration(hours: 1)), isNotNull);
  });

  test('ручное обновление ставит снимок и снимает деградацию, когда фид ожил', () async {
    final api = _FeedApi();
    final realtime = RealtimeController(api: api, clock: AppClock(), cache: LocalCache());

    expect(await realtime.refreshNow(), isTrue);
    expect(realtime.degraded, isTrue);
    expect(realtime.vehicles, hasLength(1));
    expect(realtime.degradedMessage, contains('расписанию'));

    api.recovered = true;
    expect(await realtime.refreshNow(), isTrue);
    expect(realtime.degraded, isFalse);
    expect(realtime.degradedMessage, isNull);
    expect(realtime.feed?.level, 'fresh');
  });
}

class _FeedApi extends FlowApi {
  bool recovered = false;

  @override
  Future<VehicleSnapshot> fetchVehicles() async {
    return VehicleSnapshot(
      serverTime: FlowApi.fetchedAt,
      degraded: !recovered,
      message: recovered ? null : 'Фид недоступен. Показаны последние координаты, прибытия по расписанию',
      vehicles: [
        Vehicle(
          id: 'bus-1',
          routeId: 12,
          routeShortName: '12',
          headsign: 'Парк',
          transportType: 'bus',
          color: '#1F9D78',
          lat: 59.93,
          lon: 30.33,
          bearing: 0,
          speedMps: 4,
          nextStopName: 'Невский проспект',
          dwelling: false,
          observedAt: FlowApi.fetchedAt,
          telemetryGap: !recovered,
        ),
      ],
    );
  }

  @override
  Future<FeedStatus> fetchFeedStatus() async {
    return FeedStatus(
      serverTime: FlowApi.fetchedAt,
      vehiclesTotal: 1,
      vehiclesOnline: recovered ? 1 : 0,
      ageMedianSeconds: recovered ? 8 : 180,
      routesTotal: 1,
      routesLive: recovered ? 1 : 0,
      routesLivePercent: recovered ? 100 : 0,
      level: recovered ? 'fresh' : 'lost',
      degraded: !recovered,
      message: recovered ? null : 'фид молчит',
      notice: null,
    );
  }
}
