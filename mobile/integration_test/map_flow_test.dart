import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/map_flow.dart';

/// Тот же сценарий, что и widget-тест, но на эмуляторе в CI.
/// Данные подставные, поэтому прогон не зависит от живого фида.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('карта, прогноз остановки и избранное', (tester) async {
    await runMapToFavorites(tester);
  });
}
