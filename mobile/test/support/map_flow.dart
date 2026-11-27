import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_transit/core/clock.dart';
import 'package:smart_transit/core/storage/local_cache.dart';
import 'package:smart_transit/core/theme.dart';
import 'package:smart_transit/features/account/auth_controller.dart';
import 'package:smart_transit/core/network/api_client.dart';
import 'package:smart_transit/features/arrivals/arrival_mode.dart';
import 'package:smart_transit/features/arrivals/arrivals_sheet.dart';
import 'package:smart_transit/features/favorites/favorites_controller.dart';
import 'package:smart_transit/features/favorites/favorites_page.dart';
import 'package:smart_transit/features/map/nearby_sheet.dart';
import 'package:smart_transit/features/stops/stops_controller.dart';
import 'package:smart_transit/features/trip/schedule_notice.dart';
import 'package:smart_transit/features/vehicles/realtime_controller.dart';

import 'flow_api.dart';

/// Карта здесь — список остановок, без тайлов. Так сценарий не зависит от сети и фида.
class MapFlowShell extends StatefulWidget {
  const MapFlowShell({super.key});

  @override
  State<MapFlowShell> createState() => _MapFlowShellState();
}

class _MapFlowShellState extends State<MapFlowShell> {
  int _index = 0;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          NearbySheet(scrollController: _scroll),
          const FavoritesPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.map_outlined), label: 'Карта'),
          NavigationDestination(icon: Icon(Icons.star_border), label: 'Избранное'),
        ],
      ),
    );
  }
}

Future<void> runMapToFavorites(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final api = FlowApi();
  final cache = LocalCache();
  final stops = StopsController(api: api, cache: cache);
  await stops.loadNearby(const LatLng(59.9343, 30.3351));
  final favorites = FavoritesController(api: api, cache: cache);
  await favorites.load();

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider(create: (_) => AppClock()),
        ChangeNotifierProvider(
          create: (context) => RealtimeController(api: api, clock: context.read<AppClock>(), cache: cache),
        ),
        ChangeNotifierProvider(create: (_) => AuthController(api: api)),
        ChangeNotifierProvider(create: (_) => ScheduleNotice()),
        ChangeNotifierProvider(create: (_) => ArrivalModeController()),
        ChangeNotifierProvider.value(value: favorites),
        ChangeNotifierProvider.value(value: stops),
      ],
      child: MaterialApp(theme: buildAppTheme(Brightness.light), home: const MapFlowShell()),
    ),
  );
  await _until(tester, find.text('Остановки рядом'));
  expect(find.text('Невский проспект'), findsOneWidget);

  await tester.tap(find.text('Невский проспект'));
  await _until(tester, find.text('по расписанию'));
  expect(find.text('191'), findsOneWidget);

  await tester.tap(find.descendant(of: find.byType(ArrivalsSheet), matching: find.byTooltip('В избранное')));
  await _until(tester, find.byTooltip('Убрать из избранного'));

  Navigator.of(tester.element(find.byType(ArrivalsSheet))).pop();
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(ArrivalsSheet).evaluate().isEmpty) break;
  }
  expect(find.byType(ArrivalsSheet), findsNothing);

  await tester.tap(find.text('Избранное'));
  await _until(
    tester,
    find.descendant(of: find.byType(FavoritesPage), matching: find.text('Невский проспект')),
  );
}

Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Не дождались: $finder');
}
