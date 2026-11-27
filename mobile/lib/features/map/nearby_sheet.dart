import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/clock.dart';
import '../../core/freshness/freshness.dart';
import '../../core/theme.dart';
import '../../shared/empty_hint.dart';
import '../../shared/format.dart';
import '../arrivals/arrivals_sheet.dart';
import '../arrivals/freshness_badge.dart';
import '../favorites/favorites_controller.dart';
import '../stops/stop.dart';
import '../stops/stops_controller.dart';
import '../vehicles/realtime_controller.dart';

class NearbySheet extends StatelessWidget {
  const NearbySheet({super.key, required this.scrollController});

  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final stops = context.watch<StopsController>();
    final favorites = context.watch<FavoritesController>();
    final clock = context.watch<AppClock>();
    final policy = context.watch<RealtimeController>().policy;
    final count = stops.nearby.isEmpty ? 2 : stops.nearby.length + 1;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.transit.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [BoxShadow(color: Color(0x1A000000), blurRadius: 16, offset: Offset(0, -4))],
      ),
      child: RefreshIndicator(
        onRefresh: () async {
          await context.read<RealtimeController>().refreshNow();
          if (!context.mounted) return;
          await context.read<StopsController>().loadNearby(stops.center);
        },
        child: ListView.separated(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          itemCount: count,
          separatorBuilder: (_, index) => index == 0
              ? const SizedBox(height: 8)
              : Divider(height: 1, color: context.transit.ink.withValues(alpha: 0.12)),
          itemBuilder: (context, index) {
            if (index == 0) {
              return _Header(loading: stops.loading, error: stops.error);
            }
            if (stops.nearby.isEmpty) {
              if (stops.loading) return const SizedBox(height: 24);
              return const EmptyHint(
                icon: Icons.place_outlined,
                title: 'Остановок рядом нет',
                body: 'Сдвиньте карту или нажмите компас, чтобы вернуться к центру города. Потяните список вниз, чтобы запросить данные ещё раз.',
              );
            }
            final stop = stops.nearby[index - 1];
            return _StopRow(
              stop: stop,
              starred: favorites.contains(stop.id),
              now: clock.now,
              policy: policy,
            );
          },
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.loading, required this.error});

  final bool loading;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: context.transit.ink.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ),
        const Text('Остановки рядом', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text('Карта © OpenStreetMap', style: TextStyle(color: context.transit.muted, fontSize: 11)),
        if (context.watch<RealtimeController>().attribution.isNotEmpty)
          Text(
            context.watch<RealtimeController>().attribution,
            style: TextStyle(color: context.transit.muted, fontSize: 11),
          ),
        const SizedBox(height: 8),
        const Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            _LegendDot(freshness: Freshness.fresh),
            _LegendDot(freshness: Freshness.delayed),
            _LegendDot(freshness: Freshness.stale),
            _LegendDot(freshness: Freshness.lost),
          ],
        ),
        if (loading) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator(minHeight: 2)),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error!, style: TextStyle(color: context.transit.warning)),
          ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.freshness});

  final Freshness freshness;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: freshnessColor(freshness), shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(freshnessLabel(freshness), style: TextStyle(fontSize: 11, color: context.transit.muted)),
      ],
    );
  }
}

class _StopRow extends StatelessWidget {
  const _StopRow({
    required this.stop,
    required this.starred,
    required this.now,
    required this.policy,
  });

  final Stop stop;
  final bool starred;
  final DateTime now;
  final FreshnessPolicy policy;

  @override
  Widget build(BuildContext context) {
    final preview = stop.arrivals.isEmpty ? null : stop.arrivals.first;
    return InkWell(
      onTap: () => showArrivals(context, stop),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _StopSummary(stop: stop, preview: preview, now: now, policy: policy)),
            IconButton(
              tooltip: starred ? 'Убрать из избранного' : 'В избранное',
              onPressed: () async {
                final message = await context.read<FavoritesController>().toggle(stop);
                if (message != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                }
              },
              icon: Icon(starred ? Icons.star : Icons.star_border, color: const Color(0xFFB86E00)),
            ),
          ],
        ),
      ),
    );
  }
}

class _StopSummary extends StatelessWidget {
  const _StopSummary({
    required this.stop,
    required this.preview,
    required this.now,
    required this.policy,
  });

  final Stop stop;
  final Arrival? preview;
  final DateTime now;
  final FreshnessPolicy policy;

  @override
  Widget build(BuildContext context) {
    final distance = formatDistance(stop.distanceM);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(stop.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        if (distance.isNotEmpty)
          Text(distance, style: TextStyle(color: context.transit.muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (preview == null)
          Text('Нет прогноза', style: TextStyle(color: context.transit.muted))
        else
          _Preview(arrival: preview!, now: now, policy: policy),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.arrival, required this.now, required this.policy});

  final Arrival arrival;
  final DateTime now;
  final FreshnessPolicy policy;

  @override
  Widget build(BuildContext context) {
    final age = arrival.observedAt == null ? null : ageSeconds(arrival.observedAt!, now);
    final freshness = age == null ? Freshness.lost : policy.classify(age);
    final eta = liveEta(
      etaSeconds: arrival.etaSeconds,
      fetchedAt: arrival.fetchedAt,
      now: now,
      freshness: freshness,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${arrival.routeShortName} · ${formatEta(eta)}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (age != null) ...[
          const SizedBox(height: 4),
          FreshnessBadge(freshness: freshness, age: age),
        ] else if (arrival.message != null)
          Text(arrival.message!, style: TextStyle(color: context.transit.muted, fontSize: 12)),
      ],
    );
  }
}
