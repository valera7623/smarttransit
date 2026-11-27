import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/features/trip/trip_alerts.dart';

/// Дымовой сценарий без сети и карты: пороги «Я в пути» и свежесть.
/// Полный прогон на устройстве: `flutter test integration_test/smoke_test.dart`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('on the way alerts match the locked distances', (tester) async {
    expect(TripAlerts.levelFor(500), AlertLevel.none);
    expect(TripAlerts.levelFor(450), AlertLevel.soon);
    expect(TripAlerts.levelFor(160), AlertLevel.alight);
    expect(TripAlerts.message(AlertLevel.alight, 'Невский'), contains('Выходите'));
    const policy = FreshnessPolicy();
    expect(policy.classify(10), Freshness.fresh);
    expect(policy.classify(130), Freshness.lost);
  });
}
