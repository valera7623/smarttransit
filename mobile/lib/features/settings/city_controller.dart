import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/api_client.dart';
import '../stops/stops_controller.dart';
import '../vehicles/realtime_controller.dart';

class CityController extends ChangeNotifier {
  static const _key = 'city';

  String id = 'spb';

  Future<void> restore(ApiClient api) async {
    final prefs = await SharedPreferences.getInstance();
    id = prefs.getString(_key) ?? 'spb';
    api.city = id;
  }

  Future<void> select({
    required String next,
    required ApiClient api,
    required RealtimeController realtime,
    required StopsController stops,
  }) async {
    if (next == id) return;
    id = next;
    api.city = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, next);
    notifyListeners();
    await realtime.restart();
    final lat = realtime.originLat;
    final lon = realtime.originLon;
    if (lat != null && lon != null) {
      await stops.loadNearby(LatLng(lat, lon));
    }
  }
}
