import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/shared/format.dart';

void main() {
  const policy = FreshnessPolicy();

  test('freshness thresholds match the backend', () {
    expect(policy.classify(14.9), Freshness.fresh);
    expect(policy.classify(15), Freshness.delayed);
    expect(policy.classify(44.9), Freshness.delayed);
    expect(policy.classify(45), Freshness.stale);
    expect(policy.classify(119.9), Freshness.stale);
    expect(policy.classify(120), Freshness.lost);
  });

  test('status text names the feed state', () {
    expect(freshnessStatus(Freshness.fresh, 8), 'Данные 8 сек назад');
    expect(freshnessStatus(Freshness.delayed, 30), 'Задержка фида');
    expect(freshnessStatus(Freshness.stale, 80), 'Данные устарели');
    expect(freshnessStatus(Freshness.lost, 200), 'Нет сигнала');
  });
}
