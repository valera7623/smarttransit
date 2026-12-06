import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/clock.dart';
import '../../core/freshness/freshness.dart';
import '../../core/network/api_client.dart';
import 'arrival_mode.dart';
import '../../core/theme.dart';
import '../../shared/empty_hint.dart';
import '../../shared/source_credit.dart';
import '../../shared/format.dart';
import '../../shared/transport.dart';
import '../favorites/favorites_controller.dart';
import '../stops/stop.dart';
import '../vehicles/realtime_controller.dart';
import 'freshness_badge.dart';

Future<void> showArrivals(BuildContext context, Stop stop) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ArrivalsSheet(stop: stop),
  );
}

class ArrivalsSheet extends StatefulWidget {
  const ArrivalsSheet({super.key, required this.stop});

  final Stop stop;

  @override
  State<ArrivalsSheet> createState() => _ArrivalsSheetState();
}

class _ArrivalsSheetState extends State<ArrivalsSheet> {
  late List<Arrival> _arrivals = widget.stop.arrivals;
  late DateTime _fetchedAt = widget.stop.fetchedAt;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final mode = context.read<ArrivalModeController>().mode;
      final arrivals = await context.read<ApiClient>().fetchArrivals(
        widget.stop.id,
        mode: mode == ArrivalMode.realtime ? 'realtime' : 'mixed',
      );
      if (!mounted) return;
      setState(() {
        _arrivals = arrivals;
        _fetchedAt = DateTime.now().toUtc();
        _error = null;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _arrivals.isEmpty ? error.message : '${error.message}. Показан последний прогноз';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _arrivals.isEmpty ? 'Прогноз недоступен' : 'Не удалось обновить прогноз. Показан последний ответ';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final favorites = context.watch<FavoritesController>();
    final clock = context.watch<AppClock>();
    final policy = context.watch<RealtimeController>().policy;
    final arrivalMode = context.watch<ArrivalModeController>();
    final starred = favorites.contains(widget.stop.id);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.9,
      builder: (context, controller) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: context.transit.card,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              Expanded(
                child: ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE1E5EB),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.stop.name,
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    tooltip: starred ? 'Убрать из избранного' : 'В избранное',
                    onPressed: () async {
                      final message = await context.read<FavoritesController>().toggle(
                        widget.stop,
                      );
                      if (message != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(message)),
                        );
                      }
                    },
                    icon: Icon(starred ? Icons.star : Icons.star_border, color: const Color(0xFFB86E00)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Только realtime'),
                    selected: arrivalMode.mode == ArrivalMode.realtime,
                    onSelected: (_) async {
                      await arrivalMode.setMode(ArrivalMode.realtime);
                      if (mounted) await _refresh();
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Realtime + расписание'),
                    selected: arrivalMode.mode == ArrivalMode.mixed,
                    onSelected: (_) async {
                      await arrivalMode.setMode(ArrivalMode.mixed);
                      if (mounted) await _refresh();
                    },
                  ),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFF8D6A2F))),
                ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              if (_arrivals.isEmpty && !_loading)
                const EmptyHint(
                  icon: Icons.schedule,
                  title: 'Прогноза пока нет',
                  body: 'Если фид молчит, время появится по расписанию, как только оно загрузится. Потяните экран вниз или обновите карту.',
                ),
              for (final arrival in _arrivals)
                _ArrivalTile(
                  arrival: arrival.copyFetched(_fetchedAt),
                  now: clock.now,
                  policy: policy,
                ),
            ],
          ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SourceCredit(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ArrivalTile extends StatelessWidget {
  const _ArrivalTile({
    required this.arrival,
    required this.now,
    required this.policy,
  });

  final Arrival arrival;
  final DateTime now;
  final FreshnessPolicy policy;

  @override
  Widget build(BuildContext context) {
    final age = arrival.observedAt == null ? null : ageSeconds(arrival.observedAt!, now);
    final freshness = age == null ? Freshness.lost : policy.classify(age);
    final timetable = arrival.source == 'schedule';
    final eta = liveEta(
      etaSeconds: arrival.etaSeconds,
      fetchedAt: arrival.fetchedAt,
      now: now,
      freshness: freshness,
      timetable: timetable,
    );
    final color = parseRouteColor(arrival.color);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(context.transit.ink.withValues(alpha: 0.06), context.transit.card),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _RouteBadge(label: arrival.routeShortName, color: color),
                  const SizedBox(width: 8),
                  Icon(transportIcon(arrival.transportType), size: 16, color: context.transit.muted),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      transportLabel(arrival.transportType),
                      style: TextStyle(color: context.transit.muted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatEta(eta),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(arrival.headsign, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (timetable)
                Text(
                  'по расписанию${arrival.observedAt == null ? '' : ' · ${formatClock(arrival.observedAt!)}'}',
                  style: TextStyle(color: context.transit.warning, fontWeight: FontWeight.w700),
                )
              else if (age != null)
                FreshnessBadge(freshness: freshness, age: age)
              else
                Text('Нет отметки времени', style: TextStyle(color: context.transit.muted)),
              if (!policy.isReliable(freshness) && arrival.uncertaintySeconds > 0 && eta != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    formatUncertainty(arrival.uncertaintySeconds),
                    style: TextStyle(color: context.transit.muted),
                  ),
                ),
              if (arrival.message != null && !(timetable && arrival.message == 'по расписанию'))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(arrival.message!, style: const TextStyle(color: Color(0xFF3E2A12))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RouteBadge extends StatelessWidget {
  const _RouteBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}

Color parseRouteColor(String hex) {
  var value = hex.replaceAll('#', '');
  if (value.length == 6) value = 'FF$value';
  return Color(int.parse(value, radix: 16));
}

extension on Arrival {
  Arrival copyFetched(DateTime fetchedAt) {
    return Arrival(
      routeId: routeId,
      routeShortName: routeShortName,
      headsign: headsign,
      transportType: transportType,
      color: color,
      vehicleId: vehicleId,
      etaSeconds: etaSeconds,
      uncertaintySeconds: uncertaintySeconds,
      observedAt: observedAt,
      dwelling: dwelling,
      message: message,
      fetchedAt: fetchedAt,
      source: source,
    );
  }
}
