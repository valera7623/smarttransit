import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/features/trip/itinerary.dart';
import 'package:smart_transit/features/trip/trip_alerts.dart';

void main() {
  test('alerts switch at 450 and 160 meters', () {
    expect(TripAlerts.levelFor(500), AlertLevel.none);
    expect(TripAlerts.levelFor(450), AlertLevel.soon);
    expect(TripAlerts.levelFor(160), AlertLevel.alight);
    expect(TripAlerts.message(AlertLevel.soon, 'Невский'), 'Скоро выходить: Невский');
    expect(TripAlerts.message(AlertLevel.alight, 'Невский'), 'Выходите: Невский');
  });

  test('remaining distance follows the path instead of a shortcut', () {
    const path = [
      TripPoint(lat: 59.93, lon: 30.33),
      TripPoint(lat: 59.94, lon: 30.33),
      TripPoint(lat: 59.94, lon: 30.34),
    ];
    final fromStart = TripAlerts.remainingAlong(59.93, 30.33, path);
    final shortcut = TripAlerts.haversine(59.93, 30.33, 59.94, 30.34);
    expect(fromStart, greaterThan(shortcut));
    expect(TripAlerts.remainingAlong(59.94, 30.34, path), lessThan(30));
  });
}
