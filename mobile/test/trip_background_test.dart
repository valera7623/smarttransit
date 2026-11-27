import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/features/trip/itinerary.dart';
import 'package:smart_transit/features/trip/trip_alerts.dart';

void main() {
  const path = [
    TripPoint(lat: 59.9300, lon: 30.3300),
    TripPoint(lat: 59.9310, lon: 30.3300),
  ];

  test('остаток пути идёт по линии, а не по прямой до конца', () {
    final atStart = TripAlerts.remainingAlong(59.9300, 30.3300, path);
    final atEnd = TripAlerts.remainingAlong(59.9310, 30.3300, path);
    expect(atStart, greaterThan(100));
    expect(atStart, lessThan(130));
    expect(atEnd, lessThan(TripAlerts.advanceMeters));
  });

  test('фоновые пороги совпадают с предупреждениями на экране', () {
    expect(TripAlerts.levelFor(TripAlerts.soonMeters), AlertLevel.soon);
    expect(TripAlerts.levelFor(TripAlerts.alightMeters), AlertLevel.alight);
    expect(TripAlerts.levelFor(TripAlerts.soonMeters + 1), AlertLevel.none);
    expect(TripAlerts.message(AlertLevel.soon, 'Невский проспект'), 'Скоро выходить: Невский проспект');
    expect(TripAlerts.message(AlertLevel.alight, ''), 'Выходите: нужная остановка');
    expect(TripAlerts.message(AlertLevel.none, 'Невский проспект'), isNull);
  });
}
