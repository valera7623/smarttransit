import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/features/arrivals/freshness_badge.dart';
import 'package:smart_transit/shared/format.dart';

void main() {
  test('a schedule countdown stays visible after the telemetry is lost', () {
    final fetched = DateTime.utc(2026, 11, 27, 12);
    final eta = liveEta(
      etaSeconds: 180,
      fetchedAt: fetched,
      now: fetched.add(const Duration(seconds: 30)),
      freshness: Freshness.lost,
      timetable: true,
    );
    expect(eta, 150);
  });

  testWidgets('map legend states stay readable as text, not only a dot', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              FreshnessBadge(freshness: Freshness.fresh, age: 8),
              FreshnessBadge(freshness: Freshness.delayed, age: 30),
              FreshnessBadge(freshness: Freshness.stale, age: 80),
              FreshnessBadge(freshness: Freshness.lost, age: 140),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Данные 8 сек назад'), findsOneWidget);
    expect(find.text('Задержка фида'), findsOneWidget);
    expect(find.text('Данные устарели'), findsOneWidget);
    expect(find.text('Нет сигнала'), findsOneWidget);
  });

  testWidgets('large text still shows the freshness sentence', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: const Scaffold(body: FreshnessBadge(freshness: Freshness.fresh, age: 8)),
        ),
      ),
    );
    expect(find.text('Данные 8 сек назад'), findsOneWidget);
    expect(tester.getSize(find.text('Данные 8 сек назад')).height, greaterThan(20));
  });
}
