import 'package:flutter/foundation.dart';

import '../../core/network/api_client.dart';
import '../../core/storage/local_cache.dart';
import '../stops/stop.dart';
import 'saved_item.dart';

class _Pending {
  _Pending({required this.kind, required this.key, required this.deleted, required this.updatedAt, required this.body});

  final String kind;
  final String key;
  final bool deleted;
  final DateTime updatedAt;
  final Map<String, dynamic> body;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'key': key,
    'deleted': deleted,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'body': body,
  };

  static _Pending? fromJson(Map<String, dynamic> json) {
    final body = json['body'];
    final updated = DateTime.tryParse('${json['updated_at']}');
    if (body is! Map || updated == null) return null;
    return _Pending(
      kind: json['kind'] as String? ?? '',
      key: json['key'] as String? ?? '',
      deleted: json['deleted'] == true,
      updatedAt: updated.toUtc(),
      body: Map<String, dynamic>.from(body),
    );
  }
}

class FavoritesController extends ChangeNotifier {
  FavoritesController({required this.api, required this.cache});

  final ApiClient api;
  final LocalCache cache;
  static const _journalKey = 'favorite.journal';

  bool _disposed = false;
  List<Stop> stops = const [];
  List<SavedRoute> routes = const [];
  List<SavedTrip> trips = const [];
  bool loading = false;
  String? error;
  final List<_Pending> _pending = [];
  final Map<int, int> _stopVersion = {};
  final Map<int, int> _routeVersion = {};
  final Map<String, int> _tripVersion = {};

  bool contains(int stopId) => stops.any((stop) => stop.id == stopId);
  bool containsRoute(int routeId) => routes.any((route) => route.routeId == routeId);
  bool containsTrip(int originId, int destId) =>
      trips.any((trip) => trip.originStopId == originId && trip.destStopId == destId);

  Future<void> load() async {
    await _readCache();
    loading = stops.isEmpty && routes.isEmpty && trips.isEmpty;
    _emit();
    await _push();
  }

  Future<String?> toggle(Stop stop) async {
    final removing = contains(stop.id);
    final updatedAt = DateTime.now().toUtc();
    stops = removing ? [for (final item in stops) if (item.id != stop.id) item] : [...stops, stop];
    _queue(
      _Pending(
        kind: 'stop',
        key: 'stop:${stop.id}',
        deleted: removing,
        updatedAt: updatedAt,
        body: {
          'stop_id': stop.id,
          'updated_at': updatedAt.toIso8601String(),
          'deleted': removing,
          if (_stopVersion[stop.id] != null) 'version': _stopVersion[stop.id],
        },
      ),
    );
    _emit();
    return _push(failure: 'Изменение сохранится, когда появится сеть');
  }

  Future<String?> toggleRoute({
    required int routeId,
    required String shortName,
    required String longName,
    required String transportType,
    required String color,
  }) async {
    final removing = containsRoute(routeId);
    final updatedAt = DateTime.now().toUtc();
    final route = SavedRoute(
      routeId: routeId,
      shortName: shortName,
      longName: longName,
      transportType: transportType,
      color: color,
      updatedAt: updatedAt,
    );
    routes = removing ? [for (final item in routes) if (item.routeId != routeId) item] : [...routes, route];
    _queue(
      _Pending(
        kind: 'route',
        key: 'route:$routeId',
        deleted: removing,
        updatedAt: updatedAt,
        body: {
          'route_id': routeId,
          'updated_at': updatedAt.toIso8601String(),
          'deleted': removing,
          if (_routeVersion[routeId] != null) 'version': _routeVersion[routeId],
        },
      ),
    );
    _emit();
    return _push(failure: 'Маршрут сохранится, когда появится сеть');
  }

  Future<String?> toggleTrip({
    required int originStopId,
    required int destStopId,
    required String originName,
    required String destName,
  }) async {
    final removing = containsTrip(originStopId, destStopId);
    final updatedAt = DateTime.now().toUtc();
    final trip = SavedTrip(
      originStopId: originStopId,
      destStopId: destStopId,
      originName: originName,
      destName: destName,
      updatedAt: updatedAt,
    );
    trips = removing
        ? [
            for (final item in trips)
              if (item.originStopId != originStopId || item.destStopId != destStopId) item,
          ]
        : [...trips, trip];
    _queue(
      _Pending(
        kind: 'trip',
        key: 'trip:$originStopId:$destStopId',
        deleted: removing,
        updatedAt: updatedAt,
        body: {
          'origin_stop_id': originStopId,
          'dest_stop_id': destStopId,
          'updated_at': updatedAt.toIso8601String(),
          'deleted': removing,
          if (_tripVersion['$originStopId:$destStopId'] != null) 'version': _tripVersion['$originStopId:$destStopId'],
        },
      ),
    );
    _emit();
    return _push(failure: 'Поездка сохранится, когда появится сеть');
  }

  void _queue(_Pending change) {
    _pending.removeWhere((item) => item.key == change.key);
    _pending.add(change);
  }

  Future<String?> _push({String? failure}) async {
    try {
      final bundle = await api.syncFavorites({
        'stops': [for (final item in _pending) if (item.kind == 'stop') item.body],
        'routes': [for (final item in _pending) if (item.kind == 'route') item.body],
        'trips': [for (final item in _pending) if (item.kind == 'trip') item.body],
      });
      stops = bundle.stops;
      routes = bundle.routes;
      trips = bundle.trips;
      _rememberVersions(bundle);
      // Журнал очищается после ответа. Конфликт не затирается молча:
      // показываем, что победила серверная копия, и не шлём ту же правку снова.
      _pending.clear();
      error = bundle.conflicts.isEmpty ? null : 'На другом устройстве избранное изменилось. Показана серверная копия';
      await _writeCache();
      await cache.write(_journalKey, const []);
      return error;
    } on ApiException catch (exc) {
      await _writeCache();
      await _writeJournal();
      error = exc.status == 401 ? exc.message : failure ?? exc.message;
      return error;
    } catch (_) {
      await _writeCache();
      await _writeJournal();
      error = failure ?? 'Нет связи. Показано сохранённое избранное';
      return error;
    } finally {
      loading = false;
      _emit();
    }
  }

  Future<void> _readCache() async {
    final cached = await cache.read(LocalCache.favoritesKey, maxAge: const Duration(days: 30));
    if (cached is Map) {
      final bundle = FavoriteBundle.fromJson(Map<String, dynamic>.from(cached));
      stops = bundle.stops;
      routes = bundle.routes;
      trips = bundle.trips;
      _rememberVersions(bundle);
    } else if (cached is List) {
      final fetchedAt = DateTime.now().toUtc();
      stops = [
        for (final item in cached)
          if (item is Map) Stop.fromJson(Map<String, dynamic>.from(item), fetchedAt: fetchedAt),
      ];
    }
    final journal = await cache.read(_journalKey, maxAge: const Duration(days: 30));
    _pending.clear();
    if (journal is List) {
      for (final item in journal) {
        if (item is Map) {
          final change = _Pending.fromJson(Map<String, dynamic>.from(item));
          if (change != null) _pending.add(change);
        }
      }
    }
  }

  Future<void> _writeCache() async {
    await cache.write(
      LocalCache.favoritesKey,
      FavoriteBundle(stops: stops, routes: routes, trips: trips).toJson(),
    );
  }

  Future<void> _writeJournal() async {
    await cache.write(_journalKey, _pending.map((item) => item.toJson()).toList());
  }

  void _rememberVersions(FavoriteBundle bundle) {
    for (final stop in bundle.stops) {
      if (stop.version != null) _stopVersion[stop.id] = stop.version!;
    }
    for (final route in bundle.routes) {
      if (route.version != null) _routeVersion[route.routeId] = route.version!;
    }
    for (final trip in bundle.trips) {
      if (trip.version != null) _tripVersion['${trip.originStopId}:${trip.destStopId}'] = trip.version!;
    }
    for (final revision in bundle.revisions) {
      if (revision.kind == 'stop' && revision.stopId != null) {
        _stopVersion[revision.stopId!] = revision.version;
      } else if (revision.kind == 'route' && revision.routeId != null) {
        _routeVersion[revision.routeId!] = revision.version;
      } else if (revision.kind == 'trip' && revision.originStopId != null && revision.destStopId != null) {
        _tripVersion['${revision.originStopId}:${revision.destStopId}'] = revision.version;
      }
    }
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
