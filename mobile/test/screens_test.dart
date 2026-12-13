import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_transit/core/clock.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/core/network/api_client.dart';
import 'package:smart_transit/core/storage/local_cache.dart';
import 'package:smart_transit/core/theme.dart';
import 'package:smart_transit/features/account/auth_controller.dart';
import 'package:smart_transit/features/favorites/favorites_controller.dart';
import 'package:smart_transit/features/favorites/favorites_page.dart';
import 'package:smart_transit/features/map/map_page.dart';
import 'package:smart_transit/features/map/nearby_sheet.dart';
import 'package:smart_transit/features/map/vehicle_marker.dart';
import 'package:smart_transit/features/stops/stops_controller.dart';
import 'package:smart_transit/features/trip/schedule_notice.dart';
import 'package:smart_transit/features/vehicles/realtime_controller.dart';
import 'package:smart_transit/features/vehicles/vehicle.dart';
import 'package:smart_transit/shared/connection_banner.dart';

import 'support/flow_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('пустая карта объясняет, что остановок рядом нет', (tester) async {
    final api = FlowApi();
    final stops = StopsController(api: api, cache: LocalCache());
    await tester.pumpWidget(
      _app(
        api: api,
        stops: stops,
        child: NearbySheet(scrollController: ScrollController()),
      ),
    );
    expect(find.text('Остановок рядом нет'), findsOneWidget);
  });

  testWidgets('ошибка загрузки остановок остаётся на экране', (tester) async {
    final api = FlowApi();
    final stops = StopsController(api: api, cache: LocalCache());
    stops.error = 'Не удалось загрузить остановки';
    await tester.pumpWidget(
      _app(
        api: api,
        stops: stops,
        child: NearbySheet(scrollController: ScrollController()),
      ),
    );
    expect(find.text('Не удалось загрузить остановки'), findsOneWidget);
  });

  testWidgets('пустое избранное подсказывает, куда нажать', (tester) async {
    final api = FlowApi();
    final favorites = FavoritesController(api: api, cache: LocalCache());
    await tester.pumpWidget(
      _app(
        api: api,
        favorites: favorites,
        child: const FavoritesPage(),
      ),
    );
    expect(find.text('Избранных остановок нет'), findsOneWidget);
  });

  testWidgets('потерянный маркер показывает возраст, свежий его прячет', (tester) async {
    final vehicle = _vehicle();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              VehicleMarker(vehicle: vehicle, freshness: Freshness.lost, age: 130, selected: false),
              VehicleMarker(vehicle: vehicle, freshness: Freshness.fresh, age: 4, selected: true),
            ],
          ),
        ),
      ),
    );
    expect(find.text('12'), findsNWidgets(2));
    expect(find.text('2 мин назад'), findsOneWidget);
    expect(find.byIcon(Icons.gps_off), findsOneWidget);
    final headings = tester.widgetList<VehicleHeadingBadge>(find.byType(VehicleHeadingBadge));
    expect(headings.where((badge) => badge.showHeading).length, 1);
    expect(headings.singleWhere((badge) => badge.showHeading).bearingDegrees, 90);
    expect(find.byKey(const ValueKey('marker-bus')), findsNWidgets(2));
  });

  testWidgets('стрелка остаётся при задержке и снимается при потере', (tester) async {
    Future<void> pump(Freshness freshness, double age) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VehicleMarker(
              vehicle: _vehicle(),
              freshness: freshness,
              age: age,
              selected: false,
            ),
          ),
        ),
      );
    }

    await pump(Freshness.delayed, 20);
    expect(find.text('20 сек назад'), findsOneWidget);
    expect(tester.widget<VehicleHeadingBadge>(find.byType(VehicleHeadingBadge)).showHeading, isTrue);

    await pump(Freshness.stale, 60);
    expect(find.text('1 мин назад'), findsOneWidget);
    expect(tester.widget<VehicleHeadingBadge>(find.byType(VehicleHeadingBadge)).showHeading, isTrue);

    await pump(Freshness.lost, 130);
    expect(tester.widget<VehicleHeadingBadge>(find.byType(VehicleHeadingBadge)).showHeading, isFalse);
    expect(find.byIcon(Icons.gps_off), findsOneWidget);
  });

  testWidgets('курс маркера обновляется, вид транспорта виден по форме', (tester) async {
    await tester.pumpWidget(_oneMarker(_vehicle(bearing: 15, transportType: 'trolley')));
    expect(tester.widget<VehicleHeadingBadge>(find.byType(VehicleHeadingBadge)).bearingDegrees, 15);
    expect(find.byKey(const ValueKey('marker-trolley')), findsOneWidget);

    await tester.pumpWidget(_oneMarker(_vehicle(bearing: 200, transportType: 'tram')));
    expect(tester.widget<VehicleHeadingBadge>(find.byType(VehicleHeadingBadge)).bearingDegrees, 200);
    expect(find.byKey(const ValueKey('marker-tram')), findsOneWidget);
  });

  test('тайл центра Петербурга считается так же, как на сервере', () {
    final tile = slippyTile(59.9343, 30.3351, 13);
    expect(tile.x, 4786);
    expect(tile.y, 2381);
  });

  testWidgets('баннер называет недоступный фид и загрузку расписания', (tester) async {
    final api = FlowApi();
    final cache = LocalCache();
    final clock = AppClock();
    final realtime = RealtimeController(api: api, clock: clock, cache: cache);
    realtime.link = LinkStatus.live;
    realtime.degraded = true;
    realtime.degradedMessage = 'Фид недоступен. Показаны последние координаты, прибытия по расписанию';
    final schedule = ScheduleNotice()
      ..current = const ScheduleSnapshot(state: 'loading', message: 'Расписание загружается…');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: clock),
          ChangeNotifierProvider.value(value: realtime),
          ChangeNotifierProvider.value(value: schedule),
        ],
        child: MaterialApp(theme: buildAppTheme(Brightness.light), home: const Scaffold(body: ConnectionBanner())),
      ),
    );
    expect(find.text('Фид недоступен'), findsOneWidget);
    expect(find.textContaining('по расписанию'), findsOneWidget);
    expect(find.text('Расписание загружается…'), findsOneWidget);
  });
}

Widget _app({
  required FlowApi api,
  required Widget child,
  StopsController? stops,
  FavoritesController? favorites,
}) {
  final cache = LocalCache();
  return MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: api),
      ChangeNotifierProvider(create: (_) => AppClock()),
      ChangeNotifierProvider(
        create: (context) => RealtimeController(api: api, clock: context.read<AppClock>(), cache: cache),
      ),
      ChangeNotifierProvider(create: (_) => AuthController(api: api)),
      ChangeNotifierProvider.value(value: favorites ?? FavoritesController(api: api, cache: cache)),
      ChangeNotifierProvider.value(value: stops ?? StopsController(api: api, cache: cache)),
    ],
    child: MaterialApp(theme: buildAppTheme(Brightness.light), home: Scaffold(body: child)),
  );
}

Widget _oneMarker(Vehicle vehicle) {
  return MaterialApp(
    home: Scaffold(
      body: VehicleMarker(vehicle: vehicle, freshness: Freshness.fresh, age: 4, selected: false),
    ),
  );
}

Vehicle _vehicle({double bearing = 90, String transportType = 'bus'}) {
  return Vehicle(
    id: 'v1',
    routeId: 12,
    routeShortName: '12',
    headsign: 'Парк',
    transportType: transportType,
    color: '#1F9D78',
    lat: 59.93,
    lon: 30.33,
    bearing: bearing,
    speedMps: 5,
    nextStopName: null,
    dwelling: false,
    observedAt: DateTime.utc(2026, 11, 28),
    telemetryGap: false,
  );
}
