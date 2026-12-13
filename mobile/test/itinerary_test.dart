import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/features/trip/itinerary.dart';

void main() {
  test('itinerary keeps the reliability label from the planner', () {
    final trip = Itinerary.fromJson({
      'duration_seconds': 900,
      'walk_seconds': 180,
      'transfers': 1,
      'label': 'Надёжнее',
      'reliability': 74,
      'note': 'Час пик: к времени добавлена типичная задержка',
      'legs': [
        {
          'mode': 'ride',
          'duration_seconds': 720,
          'distance_m': 2400,
          'instruction': 'Автобус 12 до Гаммы',
          'route_short_name': '12',
          'route_id': 1,
          'to_stop_name': 'Гамма',
          'approximate': false,
          'path': [
            {'lat': 59.9, 'lon': 30.3},
            {'lat': 59.92, 'lon': 30.3},
          ],
        },
      ],
    });
    expect(trip.label, 'Надёжнее');
    expect(trip.reliability, 74);
    expect(trip.note, contains('Час пик'));
    expect(trip.legs.single.routeId, 1);
    expect(trip.legs.single.approximate, isFalse);
    expect(trip.legs.single.path, hasLength(2));
    expect(legCaption(trip.legs.single), 'Автобус 12 до Гаммы');
  });

  test('прямая пешая линия подписывается расстоянием', () {
    const straight = TripLeg(
      mode: 'walk',
      durationSeconds: 180,
      distanceM: 240,
      instruction: 'Пешком 3 мин до Невского',
      routeShortName: null,
      toStopName: 'Невский',
      path: [],
    );
    const alongStreets = TripLeg(
      mode: 'walk',
      durationSeconds: 240,
      distanceM: 310,
      instruction: 'Пешком 4 мин до Невского',
      routeShortName: null,
      toStopName: 'Невский',
      path: [],
      approximate: false,
    );
    expect(legCaption(straight), 'Пешком 3 мин до Невского · примерно 240 м по прямой');
    expect(formatWalkDistance(1250), '1,3 км');
    expect(legCaption(alongStreets), 'Пешком 4 мин до Невского');
  });
}
