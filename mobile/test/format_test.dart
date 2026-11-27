import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/shared/format.dart';

void main() {
  test('eta wording', () {
    expect(formatEta(null), 'нет прогноза');
    expect(formatEta(10), 'прибывает');
    expect(formatEta(40), 'менее минуты');
    expect(formatEta(60), 'через 1 минуту');
    expect(formatEta(120), 'через 2 минуты');
    expect(formatEta(300), 'через 5 минут');
  });

  test('lost telemetry hides the countdown', () {
    final fetched = DateTime.utc(2026, 1, 1, 12);
    final eta = liveEta(
      etaSeconds: 90,
      fetchedAt: fetched,
      now: fetched.add(const Duration(seconds: 10)),
      freshness: Freshness.lost,
    );
    expect(eta, isNull);
  });

  test('eta counts down from the moment it was received', () {
    final fetched = DateTime.utc(2026, 1, 1, 12);
    final eta = liveEta(
      etaSeconds: 90,
      fetchedAt: fetched,
      now: fetched.add(const Duration(seconds: 20)),
      freshness: Freshness.fresh,
    );
    expect(eta, 70);
  });
}
