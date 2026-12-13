import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/features/map/map_filter.dart';
import 'package:smart_transit/features/routes/transit_route.dart';

TransitRoute _route(int id, String name, String type, {int points = 0}) {
  return TransitRoute(
    id: id,
    shortName: name,
    longName: '',
    transportType: type,
    color: '#152033',
    stops: const [],
    shape: [
      for (var i = 0; i < points; i++) ShapePoint(lat: 59.9 + i * 0.00001, lon: 30.3),
    ],
  );
}

void main() {
  test('по умолчанию все виды, сохранённый пустой набор не подменяется', () {
    expect(typesFromStored(null), defaultTransportTypes);
    expect(typesFromStored(['tram']), {'tram'});
    expect(typesFromStored([]), isEmpty);
    expect(typesFromStored(['metro', 'bus']), {'bus'});
  });

  test('фильтр вида и маршрута локальный, призрак скрыт только на выбранном маршруте', () {
    expect(
      markerVisible(
        transportType: 'tram',
        routeId: 3,
        ghost: false,
        types: defaultTransportTypes,
        routeFilter: null,
      ),
      isTrue,
    );
    expect(
      markerVisible(
        transportType: 'bus',
        routeId: 7,
        ghost: false,
        types: {'tram'},
        routeFilter: null,
      ),
      isFalse,
    );
    expect(
      markerVisible(
        transportType: 'tram',
        routeId: 3,
        ghost: true,
        types: {'tram'},
        routeFilter: null,
      ),
      isTrue,
    );
    expect(
      markerVisible(
        transportType: 'tram',
        routeId: 3,
        ghost: true,
        types: {'tram'},
        routeFilter: 3,
      ),
      isFalse,
    );
    expect(
      markerVisible(
        transportType: 'tram',
        routeId: 4,
        ghost: false,
        types: {'tram'},
        routeFilter: 3,
      ),
      isFalse,
    );
  });

  test('номер с буквами сужается видом и не выбирает чужой маршрут', () {
    final routes = [
      _route(1, 'К-7', 'bus'),
      _route(2, '3А', 'tram'),
      _route(3, '7', 'tram'),
    ];
    expect(suggestRoutes(routes, 'к-7', {'bus', 'tram'}).map((route) => route.id).toList(), [1]);
    expect(suggestRoutes(routes, '7', {'tram'}).map((route) => route.id).toList(), [3]);
    expect(chosenRoute(routes, '7', {'bus', 'tram'})?.id, 3);
    expect(
      chosenRoute(
        [_route(3, '7', 'tram'), _route(4, '7', 'bus')],
        '7',
        {'bus', 'tram'},
      ),
      isNull,
    );
    expect(chosenRoute(routes, '3а', {'tram'})?.id, 2);
    expect(routeQueryMisses(routes, 'Т15', {'bus', 'tram'}), isTrue);
    expect(routeFitsTypes('tram', {'bus'}), isFalse);
  });

  test('сохранённый маршрут находится по id, а пропавший сбрасывается', () {
    final routes = [
      _route(3, '7', 'tram'),
      _route(8, '7', 'bus'),
    ];
    const stored = StoredRouteFilter(id: 3, shortName: '7', transportType: 'tram');
    expect(stored.encode(), '3\ttram\t7');
    expect(StoredRouteFilter.decode(stored.encode())?.id, 3);
    expect(StoredRouteFilter.decode(''), isNull);
    expect(StoredRouteFilter.decode('нет'), isNull);
    expect(restoreRoute(routes, stored)?.id, 3);
    expect(restoreRoute(routes, const StoredRouteFilter(id: 99, shortName: '7', transportType: 'tram'))?.id, 3);
    expect(restoreRoute(routes, const StoredRouteFilter(id: 99, shortName: '7', transportType: 'bus'))?.id, 8);
    expect(restoreRoute(routes, const StoredRouteFilter(id: 99, shortName: '15', transportType: 'tram')), isNull);
    expect(
      restoreRoute(
        [_route(3, '7', 'tram'), _route(4, '7', 'tram')],
        const StoredRouteFilter(id: 99, shortName: '7', transportType: 'tram'),
      ),
      isNull,
    );
    expect(restoreRoute(const [], stored), isNull);
  });

  test('длинная прямая упрощается, излом остаётся', () {
    final straight = [
      for (var i = 0; i < 400; i++) [59.9, 30.0 + i * 0.0001],
    ];
    final simple = simplifyPath(straight);
    expect(simple.length, lessThan(20));
    expect(simple.first, straight.first);
    expect(simple.last, straight.last);

    final corner = [
      for (var i = 0; i < 200; i++) [59.9, 30.0 + i * 0.0001],
      for (var i = 1; i < 200; i++) [59.9 + i * 0.0001, 30.02],
    ];
    final kept = simplifyPath(corner, epsilon: 0.00005);
    expect(kept.length, greaterThan(2));
    expect(kept.first, corner.first);
    expect(kept.last, corner.last);
  });

  test('короткая геометрия не меняется', () {
    final short = [
      [59.9, 30.3],
      [59.91, 30.31],
      [59.92, 30.32],
    ];
    expect(simplifyPath(short), same(short));
  });
}
