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

  test('only a fresh or delayed reading is reliable, and a future timestamp is not negative', () {
    expect(policy.isReliable(Freshness.fresh), isTrue);
    expect(policy.isReliable(Freshness.delayed), isTrue);
    expect(policy.isReliable(Freshness.stale), isFalse);
    expect(policy.isReliable(Freshness.lost), isFalse);
    final now = DateTime.utc(2026, 11, 28);
    expect(ageSeconds(now.add(const Duration(seconds: 5)), now), 0);
    expect(ageSeconds(now.subtract(const Duration(seconds: 10)), now), 10);
  });

  test('meta can tighten the thresholds', () {
    final custom = FreshnessPolicy.fromJson({
      'fresh_below_seconds': 5,
      'delayed_below_seconds': 10,
      'stale_below_seconds': 20,
      'ghost_until_seconds': 30,
    });
    expect(custom.classify(6), Freshness.delayed);
    expect(custom.ghostUntil, 30);
  });

  test('a lost live eta is hidden, a timetable eta stays', () {
    final fetched = DateTime.utc(2026, 11, 28);
    expect(
      liveEta(etaSeconds: 90, fetchedAt: fetched, now: fetched, freshness: Freshness.lost),
      isNull,
    );
    expect(
      liveEta(
        etaSeconds: 90,
        fetchedAt: fetched,
        now: fetched,
        freshness: Freshness.lost,
        timetable: true,
      ),
      90,
    );
  });

  test('status text names the feed state', () {
    expect(freshnessStatus(Freshness.fresh, 8), 'Данные 8 сек назад');
    expect(freshnessStatus(Freshness.delayed, 30), 'Задержка фида');
    expect(freshnessStatus(Freshness.stale, 80), 'Данные устарели');
    expect(freshnessStatus(Freshness.lost, 200), 'Нет сигнала');
  });
}
