import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/core/feed_meta.dart';
import 'package:smart_transit/features/stops/stop.dart';
import 'package:smart_transit/features/vehicles/feed_status.dart';
import 'package:smart_transit/features/vehicles/vehicle.dart';

void main() {
  test('meta lists both cities and keeps the selected center', () {
    final meta = FeedMeta.fromJson({
      'city': 'Москва',
      'city_id': 'moscow',
      'attribution': 'демо',
      'center': {'lat': 55.758, 'lon': 37.62},
      'freshness': {
        'fresh_below_seconds': 15,
        'delayed_below_seconds': 45,
        'stale_below_seconds': 120,
        'ghost_until_seconds': 180,
      },
      'cities': [
        {
          'id': 'spb',
          'name': 'Санкт-Петербург',
          'kind': 'live',
          'center': {'lat': 59.93, 'lon': 30.33},
        },
        {
          'id': 'moscow',
          'name': 'Москва',
          'kind': 'demo',
          'center': {'lat': 55.758, 'lon': 37.62},
        },
      ],
    });
    expect(meta.cityId, 'moscow');
    expect(meta.cities.map((city) => city.id), ['spb', 'moscow']);
    expect(meta.policy.staleBelow, 120);
    expect(meta.attribution, 'демо');
    expect(meta.sourceName, isEmpty);
  });

  test('meta attribution comes from the data source fields', () {
    final meta = FeedMeta.fromJson({
      'data_source_name': 'Комитет по транспорту Санкт-Петербурга',
      'data_source_url': 'https://transport.orgp.spb.ru',
      'data_license': 'Open Government Data License',
      'data_attribution_text': 'Данные: Комитет по транспорту СПб',
      'attribution': 'старая подпись',
    });
    expect(meta.attribution, 'Данные: Комитет по транспорту СПб');
    expect(meta.sourceUrl, 'https://transport.orgp.spb.ru');
    expect(meta.sourceLicense, 'Open Government Data License');
  });

  test('an old meta payload still has a city list', () {
    final meta = FeedMeta.fromJson({'city': 'Санкт-Петербург'});
    expect(meta.cities, isNotEmpty);
  });

  test('vehicle snapshot carries the feed summary', () {
    final snapshot = VehicleSnapshot.fromJson({
      'server_time': '2026-11-27T12:00:00Z',
      'degraded': false,
      'vehicles': [
        {
          'id': 'spb-1',
          'route_id': 3,
          'route_short_name': '12',
          'headsign': 'Невский',
          'lat': 59.93,
          'lon': 30.33,
          'observed_at': '2026-11-27T11:59:50Z',
        },
      ],
      'feed': {
        'server_time': '2026-11-27T12:00:00Z',
        'vehicles_total': 10,
        'vehicles_online': 8,
        'age_mean_seconds': 12,
        'age_median_seconds': 9,
        'routes_total': 100,
        'routes_live': 40,
        'routes_live_percent': 40,
        'level': 'fresh',
      },
    });
    expect(snapshot.vehicles.single.routeShortName, '12');
    expect(snapshot.feed?['level'], 'fresh');
    final status = FeedStatus.fromJson(snapshot.feed!);
    expect(status.vehiclesOnline, 8);
    expect(status.routesLivePercent, 40);
  });

  test('schedule arrival is marked separately from a live eta', () {
    final fetched = DateTime.utc(2026, 11, 27, 12);
    final arrival = Arrival.fromJson({
      'route_id': 1,
      'route_short_name': '12',
      'eta_seconds': 300,
      'source': 'schedule',
      'message': 'по расписанию',
    }, fetchedAt: fetched);
    expect(arrival.source, 'schedule');
    expect(arrival.etaSeconds, 300);
  });
}
