import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_transit/core/storage/local_cache.dart';
import 'package:smart_transit/features/favorites/favorites_controller.dart';

import 'support/flow_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('офлайн-изменение избранного доезжает, когда сеть возвращается', () async {
    final api = FlowApi(offline: true);
    final cache = LocalCache();
    final favorites = FavoritesController(api: api, cache: cache);

    final message = await favorites.toggle(FlowApi.sampleStop());

    expect(message, contains('сеть'));
    expect(favorites.contains(42), isTrue);
    expect(favorites.error, contains('сеть'));

    api.offline = false;
    final again = FavoritesController(api: api, cache: cache);
    await again.load();

    expect(again.error, isNull);
    expect(again.contains(42), isTrue);
    expect(api.lastSync, isNotNull);
  });

  test('повторное нажатие снимает остановку и на сервере', () async {
    final api = FlowApi();
    final favorites = FavoritesController(api: api, cache: LocalCache());

    await favorites.toggle(FlowApi.sampleStop());
    expect(favorites.contains(42), isTrue);

    await favorites.toggle(FlowApi.sampleStop());
    expect(favorites.contains(42), isFalse);
    final posted = api.lastSync!['stops'] as List;
    expect(posted.last['deleted'], isTrue);
  });
}
