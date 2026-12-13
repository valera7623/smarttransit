import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/clock.dart';
import '../../core/config.dart';
import '../../core/freshness/freshness.dart';
import '../../core/location/location_service.dart';
import '../../core/theme.dart';
import '../../shared/connection_banner.dart';
import '../../shared/source_credit.dart';
import '../../shared/transport.dart';
import '../arrivals/arrivals_sheet.dart';
import '../routes/transit_route.dart';
import '../stops/stop.dart';
import '../stops/stops_controller.dart';
import '../trip/schedule_notice.dart';
import '../trip/trip_controller.dart';
import '../vehicles/realtime_controller.dart';
import '../vehicles/vehicle.dart';
import 'map_filter.dart';
import 'map_filter_bar.dart';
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
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  String? _selectedId;
  Set<String> _types = {...defaultTransportTypes};
  int? _routeId;
  String? _routeType;
  String? _routeShortName;
  String? _routeLabel;
  StoredRouteFilter? _pendingRoute;
  bool _routeRestored = false;
  StopsController? _stops;
  bool _missingRoute = false;
  String _queryText = '';
  bool _filtersOpen = false;
  bool _tilesDown = false;

  static const _demo = LatLng(AppConfig.demoLat, AppConfig.demoLon);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final stops = context.read<StopsController>();
      stops.loadRoutes();
      stops.loadNearby(_demo);
    });
    unawaited(_loadFilters());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final stops = context.read<StopsController>();
    if (identical(_stops, stops)) return;
    _stops?.removeListener(_onRoutes);
    _stops = stops;
    _stops!.addListener(_onRoutes);
  }

  Future<void> _loadFilters() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || _routeRestored) return;
    setState(() => _types = typesFromStored(prefs.getStringList(transportTypesKey)));
    _pendingRoute = StoredRouteFilter.decode(prefs.getString(routeFilterKey));
    _applyStoredRoute(context.read<StopsController>().routes);
  }

  void _onRoutes() {
    final routes = _stops?.routes ?? const <TransitRoute>[];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyStoredRoute(routes);
    });
  }

  /// Каталог ещё пуст — ждём. Маршрута нет — забываем сохранённый фильтр.
  void _applyStoredRoute(List<TransitRoute> routes) {
    if (_routeRestored || _pendingRoute == null || routes.isEmpty) return;
    final match = restoreRoute(routes, _pendingRoute);
    _routeRestored = true;
    if (match == null || !routeFitsTypes(match.transportType, _types)) {
      _pendingRoute = null;
      setState(() {
        _routeId = null;
        _routeType = null;
        _routeShortName = null;
        _routeLabel = null;
      });
      unawaited(_saveRoute());
      return;
    }
    setState(() => _remember(match));
    if (match.id != _pendingRoute!.id) unawaited(_saveRoute());
  }

  void _remember(TransitRoute route) {
    _routeId = route.id;
    _routeType = route.transportType;
    _routeShortName = route.shortName;
    _routeLabel = '${transportLabel(route.transportType)} ${route.shortName}';
    _missingRoute = false;
    _queryText = '';
  }

  Future<void> _saveTypes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(transportTypesKey, _types.toList());
  }

  Future<void> _saveRoute() async {
    final prefs = await SharedPreferences.getInstance();
    final id = _routeId;
    final type = _routeType;
    final name = _routeShortName;
    if (id == null || type == null || name == null || name.isEmpty) {
      await prefs.remove(routeFilterKey);
      return;
    }
    await prefs.setString(
      routeFilterKey,
      StoredRouteFilter(id: id, shortName: name, transportType: type).encode(),
    );
  }

  @override
  void dispose() {
    _stops?.removeListener(_onRoutes);
    _debounce?.cancel();
    _query.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _toggleType(String type) {
    final next = {..._types};
    if (next.contains(type)) {
      next.remove(type);
    } else {
      next.add(type);
    }
    final dropped = _routeId != null && !routeFitsTypes(_routeType, next);
    setState(() {
      _types = next;
      if (dropped) {
        _routeId = null;
        _routeType = null;
        _routeShortName = null;
        _routeLabel = null;
        _pendingRoute = null;
      }
    });
    unawaited(_saveTypes());
    if (dropped) unawaited(_saveRoute());
    if (dropped && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Маршрут сброшен, он не относится к выбранным видам')),
      );
    }
  }

  void _pickRoute(TransitRoute route) {
    _routeRestored = true;
    _pendingRoute = StoredRouteFilter(
      id: route.id,
      shortName: route.shortName,
      transportType: route.transportType,
    );
    setState(() => _remember(route));
    _query.clear();
    unawaited(_saveRoute());
  }

  void _submitQuery(List<TransitRoute> routes) {
    final query = _query.text;
    if (foldRouteName(query).isEmpty) return;
    final chosen = chosenRoute(routes, query, _types);
    if (chosen != null) {
      _pickRoute(chosen);
      return;
    }
    setState(() => _missingRoute = routeQueryMisses(routes, query, _types));
  }

  void _clearRoute() {
    _routeRestored = true;
    _pendingRoute = null;
    setState(() {
      _routeId = null;
      _routeType = null;
      _routeShortName = null;
      _routeLabel = null;
      _missingRoute = false;
    });
    unawaited(_saveRoute());
  }

  void _resetFilters() {
    _routeRestored = true;
    _pendingRoute = null;
    setState(() {
      _types = {...defaultTransportTypes};
      _routeId = null;
      _routeType = null;
      _routeShortName = null;
      _routeLabel = null;
      _missingRoute = false;
      _queryText = '';
    });
    _query.clear();
    unawaited(_saveTypes());
    unawaited(_saveRoute());
  }

  void _noteTileError(int x, int y, int z) {
    if (_tilesDown || !mounted) return;
    try {
      final camera = _mapController.camera;
      final center = slippyTile(camera.center.latitude, camera.center.longitude, z);
      if (x != center.x || y != center.y) return;
    } catch (_) {
      return;
    }
    setState(() => _tilesDown = true);
  }

  void _onMoved(MapCamera camera, bool hasGesture) {
    if (_tilesDown) setState(() => _tilesDown = false);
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

  void _moveToFeed(double lat, double lon) {
    final point = LatLng(lat, lon);
    _mapController.move(point, 13);
    context.read<StopsController>().loadNearby(point);
  }

  void _demoCity() {
    _mapController.move(_demo, 13.2);
    context.read<StopsController>().loadNearby(_demo);
  }

  @override
  Widget build(BuildContext context) {
    final stops = context.watch<StopsController>();
    final suggestions = suggestRoutes(stops.routes, _queryText, _types);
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
              urlTemplate: '${AppConfig.apiRoot}/api/v1/tiles/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.smarttransit.smart_transit',
              // Запасного адреса нет: чужой тайл-сервер не вызываем.
              errorTileCallback: (tile, error, stackTrace) {
                _noteTileError(tile.coordinates.x, tile.coordinates.y, tile.coordinates.z);
              },
            ),
            _RouteLine(routeFilter: _routeId, selectedVehicleId: _selectedId),
            const _TripLines(),
            _StopMarkers(routeFilter: _routeId, selectedVehicleId: _selectedId),
            _VehicleMarkers(
              types: _types,
              routeFilter: _routeId,
              selectedId: _selectedId,
              onSelect: (id) => setState(() => _selectedId = id),
            ),
          ],
        ),
        Positioned(
          left: 0,
          top: 0,
          width: 0,
          height: 0,
          child: _FeedFollower(onOrigin: _moveToFeed),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ConnectionBanner(),
              if (_tilesDown) ...[
                const SizedBox(height: 8),
                const _TileGapNote(),
              ],
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 56),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _FiltersButton(
                      open: _filtersOpen,
                      active: _types.length != defaultTransportTypes.length || _routeId != null,
                      onPressed: () => setState(() => _filtersOpen = !_filtersOpen),
                    ),
                    if (!_filtersOpen && _routeLabel != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: InputChip(
                          label: Text(_routeLabel!),
                          deleteButtonTooltipMessage: 'Сбросить маршрут',
                          onDeleted: _clearRoute,
                        ),
                      ),
                    ],
                    if (_filtersOpen) ...[
                      const SizedBox(height: 8),
                      _FilterPanel(
                        onClose: () => setState(() => _filtersOpen = false),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            MapFilterBar(
                              types: _types,
                              queryController: _query,
                              suggestions: suggestions,
                              routeLabel: _routeLabel,
                              missingRoute: _missingRoute,
                              onQuery: (value) => setState(() {
                                _queryText = value;
                                _missingRoute = false;
                              }),
                              onSubmit: () => _submitQuery(stops.routes),
                              onPick: _pickRoute,
                              onToggle: _toggleType,
                              onClearRoute: _clearRoute,
                              onReset: _resetFilters,
                            ),
                            _FilterCount(types: _types, routeFilter: _routeId),
                            _ShapeNote(routeFilter: _routeId, selectedVehicleId: _selectedId),
                            _FilterEmpty(
                              types: _types,
                              routeFilter: _routeId,
                              onClearRoute: _clearRoute,
                              onReset: _resetFilters,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 12,
          top: 120,
          child: _MapTools(
            onRefresh: _refreshFeed,
            onLocate: _locate,
            onDemo: _demoCity,
          ),
        ),
        Positioned(
          left: 12,
          right: 68,
          bottom: 200,
          child: _SelectedCard(
            selectedId: _selectedId,
            types: _types,
            routeFilter: _routeId,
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

}

class _FiltersButton extends StatelessWidget {
  const _FiltersButton({required this.open, required this.active, required this.onPressed});

  final bool open;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Material(
      color: palette.card.withValues(alpha: 0.96),
      elevation: 2,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(open ? Icons.expand_less : Icons.tune, size: 18, color: palette.ink),
              const SizedBox(width: 6),
              Text('Фильтры', style: TextStyle(color: palette.ink, fontWeight: FontWeight.w700)),
              if (active) ...[
                const SizedBox(width: 8),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: palette.warning, shape: BoxShape.circle),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterPanel extends StatelessWidget {
  const _FilterPanel({required this.onClose, required this.child});

  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragEnd: (details) {
            final speed = details.primaryVelocity ?? 0;
            if (speed < -80) onClose();
          },
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6, top: 4),
            child: Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.muted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: NotificationListener<OverscrollNotification>(
            onNotification: (notification) {
              if (notification.overscroll > 12) onClose();
              return false;
            },
            child: SingleChildScrollView(child: child),
          ),
        ),
      ],
    );
  }
}

class _RouteLine extends StatefulWidget {
  const _RouteLine({required this.routeFilter, required this.selectedVehicleId});

  final int? routeFilter;
  final String? selectedVehicleId;

  @override
  State<_RouteLine> createState() => _RouteLineState();
}

class _RouteLineState extends State<_RouteLine> {
  Timer? _timer;
  int? _wanted;
  int? _shown;
  final Map<String, List<LatLng>> _cache = {};

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int? _target(RealtimeController realtime) {
    if (widget.routeFilter != null) return widget.routeFilter;
    final selected = widget.selectedVehicleId;
    if (selected == null) return null;
    for (final vehicle in realtime.vehicles) {
      if (vehicle.id == selected) return vehicle.routeId;
    }
    return null;
  }

  void _aim(int? next) {
    if (next == _wanted) return;
    _wanted = next;
    _timer?.cancel();
    if (next == null) {
      if (_shown != null) setState(() => _shown = null);
      return;
    }
    _timer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || _wanted != next) return;
      setState(() => _shown = next);
    });
  }

  List<LatLng> _points(TransitRoute route) {
    final key = '${route.id}:${route.shape.length}';
    final cached = _cache[key];
    if (cached != null) return cached;
    final simple = simplifyPath([
      for (final point in route.shape) [point.lat, point.lon],
    ]);
    final line = [for (final point in simple) LatLng(point[0], point[1])];
    _cache[key] = line;
    return line;
  }

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    final stops = context.watch<StopsController>();
    final next = _target(realtime);
    if (next != _wanted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _aim(next);
      });
    }
    TransitRoute? route;
    if (_shown != null) {
      for (final item in stops.routes) {
        if (item.id == _shown) {
          route = item;
          break;
        }
      }
    }
    final points = route == null ? const <LatLng>[] : _points(route);
    if (points.length < 2) return PolylineLayer(polylines: <Polyline>[]);
    return PolylineLayer(
      polylines: [
        Polyline(
          points: points,
          color: parseHex(route!.color).withValues(alpha: 0.9),
          strokeWidth: 5,
        ),
      ],
    );
  }
}

class _TripLines extends StatelessWidget {
  const _TripLines();

  @override
  Widget build(BuildContext context) {
    final active = context.watch<TripController>().active;
    if (active == null) return PolylineLayer(polylines: <Polyline>[]);
    return PolylineLayer(
      polylines: [
        for (final leg in active.legs)
          if (leg.mode == 'walk' && leg.path.length >= 2)
            Polyline(
              points: [for (final point in leg.path) LatLng(point.lat, point.lon)],
              // Прямая — пунктир. Линия по улицам остаётся сплошной.
              color: leg.approximate ? const Color(0xFF8B93A1) : const Color(0xFF152033),
              strokeWidth: leg.approximate ? 4 : 5,
              pattern: leg.approximate
                  ? StrokePattern.dashed(segments: [12, 8])
                  : StrokePattern.solid(),
            ),
      ],
    );
  }
}

class _StopMarkers extends StatelessWidget {
  const _StopMarkers({required this.routeFilter, required this.selectedVehicleId});

  final int? routeFilter;
  final String? selectedVehicleId;

  @override
  Widget build(BuildContext context) {
    final stops = context.watch<StopsController>();
    final onlyRoute = _selectedRouteId(
      routeFilter: routeFilter,
      selectedVehicleId: selectedVehicleId,
      vehicles: context.watch<RealtimeController>().vehicles,
    );
    final unique = <int, RouteStop>{};
    for (final route in stops.routes) {
      if (onlyRoute != null && route.id != onlyRoute) continue;
      for (final stop in route.stops) {
        unique[stop.id] = stop;
      }
    }
    return MarkerLayer(
      markers: [
        for (final stop in unique.values)
          Marker(
            point: LatLng(stop.lat, stop.lon),
            width: 22,
            height: 22,
            child: GestureDetector(
              onTap: () => _openStop(context, stop, stops.nearby),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF152033), width: 2),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

int? _selectedRouteId({
  required int? routeFilter,
  required String? selectedVehicleId,
  required List<Vehicle> vehicles,
}) {
  if (routeFilter != null) return routeFilter;
  if (selectedVehicleId == null) return null;
  for (final vehicle in vehicles) {
    if (vehicle.id == selectedVehicleId) return vehicle.routeId;
  }
  return null;
}

void _openStop(BuildContext context, RouteStop brief, List<Stop> nearby) {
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

class _VehicleMarkers extends StatelessWidget {
  const _VehicleMarkers({
    required this.types,
    required this.routeFilter,
    required this.selectedId,
    required this.onSelect,
  });

  final Set<String> types;
  final int? routeFilter;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    final now = context.watch<AppClock>().now;
    final onlyRoute = _selectedRouteId(
      routeFilter: routeFilter,
      selectedVehicleId: selectedId,
      vehicles: realtime.vehicles,
    );
    return MarkerLayer(
      markers: [
        for (final vehicle in realtime.vehicles)
          if (markerVisible(
            transportType: vehicle.transportType,
            routeId: vehicle.routeId,
            ghost: vehicle.ghost,
            types: types,
            routeFilter: onlyRoute,
          ))
            Marker(
              point: LatLng(vehicle.lat, vehicle.lon),
              width: vehicleMarkerWidth,
              height: vehicleMarkerHeight,
              alignment: Alignment.center,
              child: GestureDetector(
                onTap: () => onSelect(vehicle.id),
                child: VehicleMarker(
                  vehicle: vehicle,
                  freshness: realtime.policy.classify(ageSeconds(vehicle.observedAt, now)),
                  age: ageSeconds(vehicle.observedAt, now),
                  selected: vehicle.id == selectedId,
                ),
              ),
            ),
      ],
    );
  }
}

class _FilterCount extends StatelessWidget {
  const _FilterCount({required this.types, required this.routeFilter});

  final Set<String> types;
  final int? routeFilter;

  @override
  Widget build(BuildContext context) {
    final narrowed = types.length != defaultTransportTypes.length || routeFilter != null;
    if (!narrowed) return const SizedBox.shrink();
    final realtime = context.watch<RealtimeController>();
    var shown = 0;
    for (final vehicle in realtime.vehicles) {
      if (markerVisible(
        transportType: vehicle.transportType,
        routeId: vehicle.routeId,
        ghost: vehicle.ghost,
        types: types,
        routeFilter: routeFilter,
      )) {
        shown++;
      }
    }
    final palette = context.transit;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: palette.card.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text('Показано $shown из ${realtime.vehicles.length}'),
        ),
      ),
    );
  }
}

class _ShapeNote extends StatelessWidget {
  const _ShapeNote({required this.routeFilter, required this.selectedVehicleId});

  final int? routeFilter;
  final String? selectedVehicleId;

  @override
  Widget build(BuildContext context) {
    final stops = context.watch<StopsController>();
    if (stops.routes.isEmpty) return const SizedBox.shrink();
    final realtime = context.watch<RealtimeController>();
    int? routeId = routeFilter;
    if (routeId == null && selectedVehicleId != null) {
      for (final vehicle in realtime.vehicles) {
        if (vehicle.id == selectedVehicleId) routeId = vehicle.routeId;
      }
    }
    if (routeId == null) return const SizedBox.shrink();
    TransitRoute? route;
    for (final item in stops.routes) {
      if (item.id == routeId) route = item;
    }
    if (route != null && route.shape.length >= 2) return const SizedBox.shrink();
    final palette = context.transit;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: palette.card.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(10),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text('Линия маршрута недоступна'),
        ),
      ),
    );
  }
}

class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty({
    required this.types,
    required this.routeFilter,
    required this.onClearRoute,
    required this.onReset,
  });

  final Set<String> types;
  final int? routeFilter;
  final VoidCallback onClearRoute;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    var shown = 0;
    for (final vehicle in realtime.vehicles) {
      if (markerVisible(
        transportType: vehicle.transportType,
        routeId: vehicle.routeId,
        ghost: vehicle.ghost,
        types: types,
        routeFilter: routeFilter,
      )) {
        shown++;
      }
    }
    if (shown > 0) return const SizedBox.shrink();
    final starting = realtime.link == LinkStatus.reconnecting && realtime.vehicles.isEmpty;
    if (starting) return const SizedBox.shrink();
    final typesNarrowed = types.length != defaultTransportTypes.length;
    if (routeFilter != null) {
      return _EmptyNote(
        text: 'На выбранном маршруте сейчас нет машин',
        action: 'Сбросить маршрут',
        onReset: onClearRoute,
      );
    }
    if (types.isEmpty) {
      return _EmptyNote(text: 'Все виды транспорта выключены', onReset: onReset);
    }
    if (typesNarrowed) {
      return _EmptyNote(text: 'Нет машин выбранного вида', onReset: onReset);
    }
    if (realtime.vehicles.isEmpty) return const _QuietMap();
    return const SizedBox.shrink();
  }
}

class _EmptyNote extends StatelessWidget {
  const _EmptyNote({required this.text, required this.onReset, this.action = 'Сбросить фильтр'});

  final String text;
  final String action;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: palette.card.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: TextStyle(color: palette.ink, fontWeight: FontWeight.w600)),
              TextButton(onPressed: onReset, child: Text(action)),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedFollower extends StatefulWidget {
  const _FeedFollower({required this.onOrigin});

  final void Function(double lat, double lon) onOrigin;

  @override
  State<_FeedFollower> createState() => _FeedFollowerState();
}

class _FeedFollowerState extends State<_FeedFollower> {
  int _seen = -1;

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    final lat = realtime.originLat;
    final lon = realtime.originLon;
    final epoch = realtime.cityEpoch;
    if (lat != null && lon != null && _seen != epoch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _seen == epoch) return;
        _seen = epoch;
        widget.onOrigin(lat, lon);
      });
    }
    return const SizedBox.shrink();
  }
}

class _MapTools extends StatelessWidget {
  const _MapTools({required this.onRefresh, required this.onLocate, required this.onDemo});

  final Future<void> Function() onRefresh;
  final VoidCallback onLocate;
  final VoidCallback onDemo;

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    return Column(
      children: [
        _MapButton(
          icon: Icons.refresh,
          tooltip: 'Обновить данные',
          busy: realtime.refreshing,
          onPressed: realtime.refreshing ? null : () => onRefresh(),
        ),
        const SizedBox(height: 8),
        _MapButton(icon: Icons.my_location, tooltip: 'Моё местоположение', onPressed: onLocate),
        const SizedBox(height: 8),
        _MapButton(icon: Icons.explore_outlined, tooltip: 'Центр города', onPressed: onDemo),
      ],
    );
  }
}

class _SelectedCard extends StatelessWidget {
  const _SelectedCard({
    required this.selectedId,
    required this.types,
    required this.routeFilter,
    required this.onClose,
  });

  final String? selectedId;
  final Set<String> types;
  final int? routeFilter;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    if (selectedId == null) return const SizedBox.shrink();
    final realtime = context.watch<RealtimeController>();
    final now = context.watch<AppClock>().now;
    Vehicle? selected;
    for (final vehicle in realtime.vehicles) {
      if (vehicle.id == selectedId) selected = vehicle;
    }
    if (selected == null) return const SizedBox.shrink();
    if (!markerVisible(
      transportType: selected.transportType,
      routeId: selected.routeId,
      ghost: selected.ghost,
      types: types,
      routeFilter: routeFilter,
    )) {
      return const SizedBox.shrink();
    }
    return VehicleCard(
      vehicle: selected,
      freshness: realtime.policy.classify(ageSeconds(selected.observedAt, now)),
      age: ageSeconds(selected.observedAt, now),
      onClose: onClose,
    );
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

/// Тайл slippy map, в который попадает точка. Совпадает с формулой в infra/maps/verify.sh.
({int x, int y}) slippyTile(double lat, double lon, int z) {
  final n = 1 << z;
  final x = ((lon + 180.0) / 360.0 * n).floor();
  final latRad = lat * math.pi / 180.0;
  final y = ((1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) / 2.0 * n).floor();
  return (x: x, y: y);
}

class _TileGapNote extends StatelessWidget {
  const _TileGapNote();

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Material(
      color: palette.card.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          'Подложка карты сейчас недоступна. Машины и остановки остаются на экране.',
          style: TextStyle(color: palette.ink, height: 1.3),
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
