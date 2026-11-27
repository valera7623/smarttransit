/// Пороги совпадают с backend/app/core/freshness.py и переопределяются ответом /meta.
enum Freshness { fresh, delayed, stale, lost }

class FreshnessPolicy {
  const FreshnessPolicy({
    this.freshBelow = 15,
    this.delayedBelow = 45,
    this.staleBelow = 120,
    this.ghostUntil = 180,
  });

  final int freshBelow;
  final int delayedBelow;
  final int staleBelow;
  final int ghostUntil;

  factory FreshnessPolicy.fromJson(Map<String, dynamic> json) {
    return FreshnessPolicy(
      freshBelow: (json['fresh_below_seconds'] as num).toInt(),
      delayedBelow: (json['delayed_below_seconds'] as num).toInt(),
      staleBelow: (json['stale_below_seconds'] as num).toInt(),
      ghostUntil: (json['ghost_until_seconds'] as num).toInt(),
    );
  }

  Freshness classify(double ageSeconds) {
    final age = ageSeconds < 0 ? 0.0 : ageSeconds;
    if (age < freshBelow) return Freshness.fresh;
    if (age < delayedBelow) return Freshness.delayed;
    if (age < staleBelow) return Freshness.stale;
    return Freshness.lost;
  }

  bool isReliable(Freshness freshness) {
    return freshness == Freshness.fresh || freshness == Freshness.delayed;
  }
}

double ageSeconds(DateTime observedAt, DateTime now) {
  final delta = now.difference(observedAt).inMilliseconds / 1000;
  return delta < 0 ? 0 : delta;
}
