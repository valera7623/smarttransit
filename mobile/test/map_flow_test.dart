import 'package:flutter_test/flutter_test.dart';

import 'support/map_flow.dart';

void main() {
  testWidgets('карта открывает прогноз остановки и переносит её в избранное', (tester) async {
    await runMapToFavorites(tester);
  });
}
