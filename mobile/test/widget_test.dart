import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/features/arrivals/freshness_badge.dart';

void main() {
  testWidgets('badge shows stale label and age', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FreshnessBadge(freshness: Freshness.stale, age: 70),
        ),
      ),
    );
    expect(find.text('Данные устарели'), findsOneWidget);
    expect(find.text('1 мин назад'), findsOneWidget);
  });
}
