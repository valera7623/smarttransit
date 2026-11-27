import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_transit/core/clock.dart';
import 'package:smart_transit/core/storage/local_cache.dart';
import 'package:smart_transit/features/settings/city_controller.dart';
import 'package:smart_transit/features/stops/stops_controller.dart';
import 'package:smart_transit/features/vehicles/realtime_controller.dart';

import 'support/flow_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'city': 'spb'});
  });

  test('смена города перезапускает фид и двигает список остановок', () async {
    final api = FlowApi();
    final clock = AppClock();
    final cache = LocalCache();
    final realtime = _QuietRealtime(api: api, clock: clock, cache: cache);
    final stops = _RecordingStops(api: api, cache: cache);
    final city = CityController();
    await city.restore(api);

    await city.select(next: 'spb', api: api, realtime: realtime, stops: stops);
    expect(realtime.restarts, 0);

    await city.select(next: 'moscow', api: api, realtime: realtime, stops: stops);

    expect(city.id, 'moscow');
    expect(api.city, 'moscow');
    expect(realtime.restarts, 1);
    expect(stops.loads, 1);
    expect(stops.center.latitude, closeTo(55.758, 0.001));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('city'), 'moscow');
  });
}

class _QuietRealtime extends RealtimeController {
  _QuietRealtime({required super.api, required super.clock, required super.cache});

  int restarts = 0;

  @override
  Future<void> restart() async {
    restarts += 1;
    if (api.city == 'moscow') {
      originLat = 55.758;
      originLon = 37.62;
    } else {
      originLat = 59.9343;
      originLon = 30.3351;
    }
  }

  @override
  Future<void> start() async {}
}

class _RecordingStops extends StopsController {
  _RecordingStops({required super.api, required super.cache});

  int loads = 0;

  @override
  Future<void> loadNearby(LatLng point) async {
    loads += 1;
    center = point;
  }
}
