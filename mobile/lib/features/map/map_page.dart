import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../core/clock.dart';
import '../../core/config.dart';
import '../../core/freshness/freshness.dart';
import '../../core/location/location_service.dart';
import '../../core/theme.dart';
import '../../shared/connection_banner.dart';
import '../../shared/source_credit.dart';
import '../arrivals/arrivals_sheet.dart';
import '../routes/transit_route.dart';
import '../stops/stop.dart';
import '../stops/stops_controller.dart';
import '../trip/schedule_notice.dart';
import '../trip/trip_controller.dart';
import '../vehicles/realtime_controller.dart';
import '../vehicles/vehicle.dart';
import 'nearby_sheet.dart';
import 'vehicle_card.dart';
import 'vehicle_marker.dart';

class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  final MapController _mapController = MapController();
  final LocationService _location = const LocationService();
  Timer? _debounce;
  String? _selectedId;
  bool _followedFeed = false;
  int _cityEpoch = -1;

  static const _demo = LatLng(AppConfig.demoLat, AppConfig.demoLon);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final stops = context.read<StopsController>();
      stops.loadRoutes();
      stops.loadNearby(_demo);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  void _onMoved(MapCamera camera, bool hasGesture) {
    if (!hasGesture) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      context.read<StopsController>().loadNearby(camera.center);
    });
  }

  Future<void> _refreshFeed() async {
    final realtime = context.read<RealtimeController>();
    final stops = context.read<StopsController>();
    final ok = await realtime.refreshNow();
    if (!mounted) return;
    await stops.loadNearby(stops.center);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось обновить фид. На карте последние данные.')),
      );
    }
  }

  Future<void> _locate() async {
    final point = await _location.current();
    if (!mounted) return;
    if (point == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Геолокация недоступна. Можно вернуться к демо-маршрутам.')),
      );
      return;
    }
    _mapController.move(point, 15);
    await context.read<StopsController>().loadNearby(point);
  }

  void _followFeed(RealtimeController realtime) {
    final lat = realtime.originLat;
    final lon = realtime.originLon;
    if (lat == null || lon == null) return;
    if (_followedFeed && _cityEpoch == realtime.cityEpoch) return;
    _followedFeed = true;
    _cityEpoch = realtime.cityEpoch;
    final point = LatLng(lat, lon);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _mapController.move(point, 13);
      context.read<StopsController>().loadNearby(point);
    });
  }

  void _demoCity() {
    _mapController.move(_demo, 13.2);
    context.read<StopsController>().loadNearby(_demo);
  }

  void _openStop(RouteStop brief, List<Stop> nearby) {
    Stop? known;
    for (final stop in nearby) {
      if (stop.id == brief.id) known = stop;
    }
    final stop = known ??
        Stop(
          id: brief.id,
          name: brief.name,
          code: '',
          lat: brief.lat,
          lon: brief.lon,
          distanceM: null,
          arrivals: const [],
          fetchedAt: DateTime.now().toUtc(),
        );
    showArrivals(context, stop);
  }

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    final clock = context.watch<AppClock>();
    final stops = context.watch<StopsController>();
    final trip = context.watch<TripController>();
    final vehicles = realtime.vehicles;
    _followFeed(realtime);
    Vehicle? selected;
    for (final vehicle in vehicles) {
      if (vehicle.id == _selectedId) selected = vehicle;
    }

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _demo,
            initialZoom: 13.2,
            minZoom: 11,
            maxZoom: 18,
            onPositionChanged: _onMoved,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.smarttransit.smart_transit',
            ),
            PolylineLayer(
              polylines: [
                for (final route in stops.routes)
                  Polyline(
                    points: [
                      if (route.shape.length >= 2)
                        for (final point in route.shape) LatLng(point.lat, point.lon)
                      else
                        for (final stop in route.stops) LatLng(stop.lat, stop.lon),
                    ],
                    color: parseHex(route.color).withValues(alpha: 0.75),
                    strokeWidth: 4,
                  ),
              ],
            ),
            if (trip.active != null)
              PolylineLayer(
                polylines: [
                  for (final leg in trip.active!.legs)
                    if (leg.mode == 'walk' && leg.path.length >= 2)
                      Polyline(
                        points: [for (final point in leg.path) LatLng(point.lat, point.lon)],
                        color: const Color(0xFF152033),
                        strokeWidth: 5,
                      ),
                ],
              ),
            MarkerLayer(markers: _stopMarkers(stops)),
            MarkerLayer(markers: _vehicleMarkers(vehicles, realtime.policy, clock.now)),
          ],
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 12,
          child: const ConnectionBanner(),
        ),
        Positioned(
          right: 12,
          top: 120,
          child: Column(
            children: [
              _MapButton(
                icon: Icons.refresh,
                tooltip: 'Обновить данные',
                busy: realtime.refreshing,
                onPressed: realtime.refreshing ? null : _refreshFeed,
              ),
              const SizedBox(height: 8),
              _MapButton(icon: Icons.my_location, tooltip: 'Моё местоположение', onPressed: _locate),
              const SizedBox(height: 8),
              _MapButton(icon: Icons.explore_outlined, tooltip: 'Центр города', onPressed: _demoCity),
            ],
          ),
        ),
        if (vehicles.isEmpty && realtime.link != LinkStatus.reconnecting)
          const Positioned(
            left: 12,
            right: 76,
            top: 168,
            child: _QuietMap(),
          ),
        if (selected != null)
          Positioned(
            left: 12,
            right: 68,
            top: 120,
            child: VehicleCard(
              vehicle: selected,
              freshness: realtime.policy.classify(ageSeconds(selected.observedAt, clock.now)),
              age: ageSeconds(selected.observedAt, clock.now),
              onClose: () => setState(() => _selectedId = null),
            ),
          ),
        DraggableScrollableSheet(
          initialChildSize: 0.28,
          minChildSize: 0.16,
          maxChildSize: 0.78,
          builder: (context, scrollController) {
            return NearbySheet(scrollController: scrollController);
          },
        ),
        const Positioned(
          left: 8,
          bottom: 8,
          child: SourceCredit(compact: true),
        ),
      ],
    );
  }

  List<Marker> _stopMarkers(StopsController stops) {
    final unique = <int, RouteStop>{};
    for (final route in stops.routes) {
      for (final stop in route.stops) {
        unique[stop.id] = stop;
      }
    }
    return [
      for (final stop in unique.values)
        Marker(
          point: LatLng(stop.lat, stop.lon),
          width: 22,
          height: 22,
          child: GestureDetector(
            onTap: () => _openStop(stop, stops.nearby),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF152033), width: 2),
              ),
            ),
          ),
        ),
    ];
  }

  List<Marker> _vehicleMarkers(List<Vehicle> vehicles, FreshnessPolicy policy, DateTime now) {
    return [
      for (final vehicle in vehicles)
        Marker(
          point: LatLng(vehicle.lat, vehicle.lon),
          width: 84,
          height: 72,
          child: GestureDetector(
            onTap: () => setState(() => _selectedId = vehicle.id),
            child: VehicleMarker(
              vehicle: vehicle,
              freshness: policy.classify(ageSeconds(vehicle.observedAt, now)),
              age: ageSeconds(vehicle.observedAt, now),
              selected: vehicle.id == _selectedId,
            ),
          ),
        ),
    ];
  }
}

class _QuietMap extends StatelessWidget {
  const _QuietMap();

  @override
  Widget build(BuildContext context) {
    final link = context.watch<RealtimeController>();
    final schedule = context.watch<ScheduleNotice>();
    final palette = context.transit;
    final feedDown = link.degraded || link.link == LinkStatus.offline;
    final scheduleLine = schedule.visible ? ' ${schedule.current.message}' : '';
    return Material(
      color: palette.card.withValues(alpha: 0.96),
      elevation: 2,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          feedDown
              ? 'Машин на карте нет. Фид не отвечает, время прибытия можно смотреть по расписанию.$scheduleLine'
              : 'Рядом нет машин. Нажмите обновление или сдвиньте карту.$scheduleLine',
          style: TextStyle(color: palette.ink, height: 1.3, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.tooltip, required this.onPressed, this.busy = false});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Material(
      color: palette.card,
      elevation: 2,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        color: palette.ink,
        icon: busy
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: palette.ink),
              )
            : Icon(icon),
      ),
    );
  }
}
