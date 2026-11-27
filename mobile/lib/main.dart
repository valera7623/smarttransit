import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/clock.dart';
import 'core/network/api_client.dart';
import 'core/storage/device_id.dart';
import 'core/storage/local_cache.dart';
import 'features/account/auth_controller.dart';
import 'features/arrivals/arrival_mode.dart';
import 'features/favorites/favorites_controller.dart';
import 'features/trip/schedule_notice.dart';
import 'features/trip/trip_controller.dart';
import 'features/trip/trip_service.dart';
import 'features/settings/city_controller.dart';
import 'features/settings/display_settings.dart';
import 'features/stops/stops_controller.dart';
import 'features/vehicles/realtime_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await configureTripService();
  final deviceId = await DeviceIdStore().load();
  final cache = LocalCache();
  runApp(
    MultiProvider(
      providers: [
        Provider(create: (_) => ApiClient(deviceId: deviceId), dispose: (_, client) => client.close()),
        Provider.value(value: cache),
        ChangeNotifierProvider(create: (_) => AppClock()),
        ChangeNotifierProvider(
          create: (context) => RealtimeController(
            api: context.read<ApiClient>(),
            clock: context.read<AppClock>(),
            cache: context.read<LocalCache>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (context) => AuthController(api: context.read<ApiClient>()),
        ),
        ChangeNotifierProvider(create: (_) => TripController()),
        ChangeNotifierProvider(create: (_) => ScheduleNotice()),
        ChangeNotifierProvider(create: (_) => ArrivalModeController()),
        ChangeNotifierProvider(create: (_) => CityController()),
        ChangeNotifierProvider(create: (_) => DisplaySettings()),
        ChangeNotifierProvider(
          create: (context) => FavoritesController(
            api: context.read<ApiClient>(),
            cache: context.read<LocalCache>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (context) => StopsController(
            api: context.read<ApiClient>(),
            cache: context.read<LocalCache>(),
          ),
        ),
      ],
      child: const SmartTransitApp(),
    ),
  );
}
