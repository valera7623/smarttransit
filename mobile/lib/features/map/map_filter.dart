import '../routes/transit_route.dart';

/// Виды, которые реально есть в фиде Санкт-Петербурга.
const transportChoices = <String, String>{
  'bus': 'Автобус',
  'trolley': 'Троллейбус',
  'tram': 'Трамвай',
};

const defaultTransportTypes = {'bus', 'trolley', 'tram'};

const transportTypesKey = 'map_transport_types';

/// Один ключ: id, вид и номер. Таб в номере маршрута не встречается.
const routeFilterKey = 'map_route_filter';

class StoredRouteFilter {
  const StoredRouteFilter({
    required this.id,
    required this.shortName,
    required this.transportType,
  });

  final int id;
  final String shortName;
  final String transportType;

  String encode() => '$id\t$transportType\t$shortName';

  static StoredRouteFilter? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('\t');
    if (parts.length != 3) return null;
    final id = int.tryParse(parts[0]);
    final type = parts[1];
    final name = parts[2];
    if (id == null || name.isEmpty || !transportChoices.containsKey(type)) return null;
    return StoredRouteFilter(id: id, shortName: name, transportType: type);
  }
}

/// Сохранённый маршрут ищется по id, затем по номеру и виду.
/// Несколько одноимённых или пропавший маршрут дают null: фильтр сбрасывают.
TransitRoute? restoreRoute(List<TransitRoute> routes, StoredRouteFilter? stored) {
  if (stored == null || routes.isEmpty) return null;
  for (final route in routes) {
    if (route.id == stored.id && route.transportType == stored.transportType) return route;
  }
  final needle = foldRouteName(stored.shortName);
  final same = [
    for (final route in routes)
      if (route.transportType == stored.transportType && foldRouteName(route.shortName) == needle) route,
  ];
  if (same.length == 1) return same.first;
  return null;
}

/// null в хранилище — первый запуск, все виды включены.
/// Пустой список — пользователь выключил всё, так и оставляем.
Set<String> typesFromStored(List<String>? raw) {
  if (raw == null) return {...defaultTransportTypes};
  return raw.where(transportChoices.containsKey).toSet();
}

bool markerVisible({
  required String transportType,
  required int routeId,
  required bool ghost,
  required Set<String> types,
  required int? routeFilter,
}) {
  if (!types.contains(transportType)) return false;
  if (routeFilter == null) return true;
  if (routeId != routeFilter) return false;
  // На выбранном маршруте призрак не рисуем: линия остаётся, маркера нет.
  return !ghost;
}

String foldRouteName(String value) => value.toLowerCase().replaceAll(' ', '');

List<TransitRoute> suggestRoutes(List<TransitRoute> routes, String query, Set<String> types) {
  final needle = foldRouteName(query);
  if (needle.isEmpty) return const [];
  final hits = [
    for (final route in routes)
      if (types.contains(route.transportType) && foldRouteName(route.shortName).contains(needle)) route,
  ];
  hits.sort((a, b) {
    final aStarts = foldRouteName(a.shortName).startsWith(needle);
    final bStarts = foldRouteName(b.shortName).startsWith(needle);
    if (aStarts != bStarts) return aStarts ? -1 : 1;
    final byName = a.shortName.compareTo(b.shortName);
    if (byName != 0) return byName;
    return a.transportType.compareTo(b.transportType);
  });
  if (hits.length <= 8) return hits;
  return hits.sublist(0, 8);
}

/// Один точный номер выбирает маршрут. Несколько совпадений не выбирают ничего.
TransitRoute? chosenRoute(List<TransitRoute> routes, String query, Set<String> types) {
  final needle = foldRouteName(query);
  if (needle.isEmpty) return null;
  final exact = [
    for (final route in routes)
      if (types.contains(route.transportType) && foldRouteName(route.shortName) == needle) route,
  ];
  if (exact.length == 1) return exact.first;
  final hits = suggestRoutes(routes, query, types);
  if (exact.isEmpty && hits.length == 1) return hits.first;
  return null;
}

bool routeQueryMisses(List<TransitRoute> routes, String query, Set<String> types) {
  final needle = foldRouteName(query);
  if (needle.isEmpty) return false;
  return suggestRoutes(routes, query, types).isEmpty &&
      chosenRoute(routes, query, types) == null;
}

/// Маршрут сбрасывается, если его вида больше нет среди включённых.
bool routeFitsTypes(String? transportType, Set<String> types) {
  if (transportType == null) return true;
  return types.contains(transportType);
}

double _distance2(List<double> point, List<double> start, List<double> end) {
  final dx = end[1] - start[1];
  final dy = end[0] - start[0];
  final length2 = dx * dx + dy * dy;
  if (length2 == 0) {
    final ex = point[1] - start[1];
    final ey = point[0] - start[0];
    return ex * ex + ey * ey;
  }
  final t = (((point[1] - start[1]) * dx) + ((point[0] - start[0]) * dy)) / length2;
  final clamped = t.clamp(0.0, 1.0);
  final lon = start[1] + (clamped * dx);
  final lat = start[0] + (clamped * dy);
  final ex = point[1] - lon;
  final ey = point[0] - lat;
  return (ex * ex) + (ey * ey);
}

/// Douglas–Peucker. Точки — [широта, долгота]. Короткие линии не трогаем.
List<List<double>> simplifyPath(List<List<double>> points, {double epsilon = 0.00012, int minPoints = 180}) {
  if (points.length < 3 || points.length <= minPoints) return points;
  final limit = epsilon * epsilon;
  final keep = List<bool>.filled(points.length, false);
  keep[0] = true;
  keep[points.length - 1] = true;
  final stack = <List<int>>[
    [0, points.length - 1],
  ];
  while (stack.isNotEmpty) {
    final span = stack.removeLast();
    final start = span[0];
    final end = span[1];
    var farthest = 0.0;
    var index = start;
    for (var i = start + 1; i < end; i++) {
      final distance = _distance2(points[i], points[start], points[end]);
      if (distance > farthest) {
        farthest = distance;
        index = i;
      }
    }
    if (farthest > limit && index != start) {
      keep[index] = true;
      if (index - start > 1) stack.add([start, index]);
      if (end - index > 1) stack.add([index, end]);
    }
  }
  return [for (var i = 0; i < points.length; i++) if (keep[i]) points[i]];
}
