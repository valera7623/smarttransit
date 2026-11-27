import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/clock.dart';
import '../core/freshness/freshness.dart';
import '../core/theme.dart';
import 'format.dart';
import '../features/arrivals/freshness_badge.dart';
import '../features/trip/schedule_notice.dart';
import '../features/vehicles/realtime_controller.dart';

class ConnectionBanner extends StatelessWidget {
  const ConnectionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final link = context.watch<RealtimeController>();
    final clock = context.watch<AppClock>();
    final glance = _glance(link, clock.now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatusPill(color: glance.color, label: glance.title),
        const SizedBox(height: 8),
        _Detail(text: glance.detail, warning: glance.warning),
        if (context.watch<ScheduleNotice>().visible)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Detail(text: context.watch<ScheduleNotice>().current.message, warning: true),
          ),
      ],
    );
  }

  _Glance _glance(RealtimeController link, DateTime now) {
    final ages = [for (final vehicle in link.vehicles) ageSeconds(vehicle.observedAt, now)];
    final median = _median(ages);
    final level = median == null ? Freshness.lost : link.policy.classify(median);
    final online = ages.where((age) => link.policy.isReliable(link.policy.classify(age))).length;
    final liveRoutes = <int>{
      for (final vehicle in link.vehicles)
        if (link.policy.isReliable(link.policy.classify(ageSeconds(vehicle.observedAt, now)))) vehicle.routeId,
    };
    final routesTotal = link.feed?.routesTotal ?? 0;
    final percent = routesTotal == 0 ? null : (100 * liveRoutes.length / routesTotal).round();
    final coverage = percent == null
        ? '${liveRoutes.length} ${plural(liveRoutes.length, 'маршрут', 'маршрута', 'маршрутов')} с живыми данными'
        : '$percent% маршрутов';
    final summary = '$online ${plural(online, 'машина', 'машины', 'машин')} в сети · $coverage';

    if (link.link == LinkStatus.offline) {
      final saved = link.lastSnapshotAt;
      final tail = saved == null ? 'сохранённых координат нет' : 'последние данные на ${formatClock(saved)}';
      return _Glance(
        color: freshnessColor(Freshness.lost),
        title: 'Нет сети',
        detail: 'Нет сети. Показаны $tail. $summary',
        warning: true,
      );
    }
    final degradedText = link.degradedMessage ?? link.feed?.message;
    if (link.degraded && degradedText != null) {
      final lost = online == 0 || degradedText.contains('недоступен');
      return _Glance(
        color: freshnessColor(Freshness.lost),
        title: lost ? 'Фид недоступен' : 'Фид задерживается',
        detail: '$degradedText. $summary',
        warning: true,
      );
    }
    final title = median == null ? 'Нет сигнала' : freshnessStatus(level, median);
    final extra = link.feed?.notice ?? (link.degraded ? link.degradedMessage : null);
    return _Glance(
      color: freshnessColor(level),
      title: title,
      detail: extra == null ? summary : '$extra. $summary',
      warning: level != Freshness.fresh || extra != null,
    );
  }

  double? _median(List<double> values) {
    if (values.isEmpty) return null;
    final ordered = [...values]..sort();
    final mid = ordered.length ~/ 2;
    if (ordered.length.isOdd) return ordered[mid];
    return (ordered[mid - 1] + ordered[mid]) / 2;
  }
}

class _Glance {
  const _Glance({required this.color, required this.title, required this.detail, required this.warning});

  final Color color;
  final String title;
  final String detail;
  final bool warning;
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.transit.card.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 4)),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.text, required this.warning});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: warning ? context.transit.warningBackground : context.transit.card.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          text,
          style: TextStyle(
            color: warning ? context.transit.warning : context.transit.ink,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
      ),
    );
  }
}
