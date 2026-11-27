import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/clock.dart';
import 'core/theme.dart';
import 'features/account/account_page.dart';
import 'features/arrivals/arrival_mode.dart';
import 'features/account/auth_controller.dart';
import 'features/favorites/favorites_controller.dart';
import 'features/favorites/favorites_page.dart';
import 'core/network/api_client.dart';
import 'features/map/map_page.dart';
import 'features/settings/arrivals_board.dart';
import 'features/settings/city_controller.dart';
import 'features/settings/display_settings.dart';
import 'features/stops/stops_controller.dart';
import 'features/trip/schedule_notice.dart';
import 'features/trip/trip_controller.dart';
import 'features/trip/trip_page.dart';
import 'features/vehicles/realtime_controller.dart';

class SmartTransitApp extends StatelessWidget {
  const SmartTransitApp({super.key});

  @override
  Widget build(BuildContext context) {
    final display = context.watch<DisplaySettings>();
    return MaterialApp(
      title: 'SmartTransit',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: display.themeMode,
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  Timer? _boardTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    context.read<AppClock>().start();
    _boot();
  }

  Future<void> _boot() async {
    final api = context.read<ApiClient>();
    final display = context.read<DisplaySettings>();
    final city = context.read<CityController>();
    await display.load();
    await city.restore(api);
    if (!mounted) return;
    context.read<RealtimeController>().start();
    context.read<AuthController>().restore().then((_) {
      if (!mounted) return;
      context.read<FavoritesController>().load().then((_) {
        if (mounted) _refreshBoard();
      });
    });
    context.read<TripController>().restore();
    context.read<ScheduleNotice>().start(api);
    context.read<ArrivalModeController>().load();
    _boardTimer = Timer.periodic(const Duration(minutes: 10), (_) => _refreshBoard());
    WidgetsBinding.instance.addPostFrameCallback((_) => _onboarding());
  }

  Future<void> _refreshBoard() async {
    if (!mounted) return;
    await refreshArrivalsBoard(
      api: context.read<ApiClient>(),
      favorites: context.read<FavoritesController>(),
      display: context.read<DisplaySettings>(),
    );
  }

  Future<void> _onboarding() async {
    final display = context.read<DisplaySettings>();
    if (display.seenOnboarding || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _Onboarding(),
    );
  }

  @override
  void dispose() {
    _boardTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<TripController>().ensureRunning();
      context.read<AuthController>().refresh().then((_) {
        if (!mounted) return;
        context.read<FavoritesController>().load().then((_) {
          if (mounted) _refreshBoard();
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          MapPage(),
          TripPage(),
          FavoritesPage(),
          AccountPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: 'Карта',
          ),
          NavigationDestination(
            icon: Icon(Icons.alt_route_outlined),
            selectedIcon: Icon(Icons.alt_route),
            label: 'Поездка',
          ),
          NavigationDestination(
            icon: Icon(Icons.star_border),
            selectedIcon: Icon(Icons.star),
            label: 'Избранное',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Аккаунт',
          ),
        ],
      ),
    );
  }
}

class _Onboarding extends StatelessWidget {
  const _Onboarding();

  @override
  Widget build(BuildContext context) {
    final cities = context.watch<RealtimeController>().cities;
    final selected = context.watch<CityController>().id;
    final palette = context.transit;
    return AlertDialog(
      backgroundColor: palette.card,
      title: const Text('Как пользоваться'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('На карте видно, насколько свежие координаты. Серый маркер — последняя точка, не живая машина.'),
            const SizedBox(height: 8),
            const Text('Поездка предлагает несколько вариантов: быстрее, надёжнее или с меньшим числом пересадок.'),
            const SizedBox(height: 8),
            const Text('Избранные остановки попадают в виджет на рабочий стол. Крупный шрифт берётся из настроек телефона.'),
            const SizedBox(height: 12),
            const Text('Город', style: TextStyle(fontWeight: FontWeight.w800)),
            Wrap(
              spacing: 8,
              children: [
                for (final city in cities)
                  ChoiceChip(
                    label: Text(city.kind == 'demo' ? '${city.name} · демо' : city.name),
                    selected: city.id == selected,
                    onSelected: (_) => context.read<CityController>().select(
                      next: city.id,
                      api: context.read<ApiClient>(),
                      realtime: context.read<RealtimeController>(),
                      stops: context.read<StopsController>(),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () async {
            await context.read<DisplaySettings>().completeOnboarding();
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Начать'),
        ),
      ],
    );
  }
}
