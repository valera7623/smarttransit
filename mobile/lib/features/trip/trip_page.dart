import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/network/api_client.dart';
import '../../core/theme.dart';
import '../../shared/empty_hint.dart';
import '../favorites/favorites_controller.dart';
import '../stops/stop.dart';
import 'itinerary.dart';
import 'schedule_notice.dart';
import 'trip_controller.dart';
import 'trip_store.dart';

class TripPage extends StatefulWidget {
  const TripPage({super.key});

  @override
  State<TripPage> createState() => _TripPageState();
}

class _TripPageState extends State<TripPage> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  Stop? _fromStop;
  Stop? _toStop;
  List<Stop> _fromHits = const [];
  List<Stop> _toHits = const [];
  List<Itinerary> _plans = const [];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _search(String query, bool origin) async {
    if (query.trim().length < 2) return;
    try {
      final hits = await context.read<ApiClient>().searchStops(query.trim());
      if (!mounted) return;
      setState(() {
        if (origin) {
          _fromHits = hits;
        } else {
          _toHits = hits;
        }
      });
    } catch (_) {}
  }

  Future<void> _plan() async {
    final from = _fromStop;
    final to = _toStop;
    if (from == null || to == null) {
      setState(() => _error = 'Выберите остановки из списка');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final plans = await context.read<ApiClient>().planTrip(
        originLat: from.lat,
        originLon: from.lon,
        destLat: to.lat,
        destLon: to.lon,
        originStopId: from.id,
        destStopId: to.id,
      );
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _error = plans.isEmpty ? 'Пешком и на транспорте путь не нашёлся' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Не удалось построить поездку');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = context.watch<TripController>();
    return Scaffold(
      backgroundColor: context.transit.background,
      appBar: AppBar(
        title: const Text('Поездка', style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: context.transit.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (context.watch<ScheduleNotice>().visible)
            EmptyHint(
              icon: Icons.schedule,
              title: 'Расписание ещё грузится',
              body: '${context.watch<ScheduleNotice>().current.message} Поездку уже можно строить: где нет живого прогноза, время появится по расписанию.',
            ),
          if (_plans.isEmpty && !context.watch<ScheduleNotice>().visible)
            const EmptyHint(
              icon: Icons.alt_route,
              title: 'Маршрут ещё не построен',
              body: 'Выберите остановки «откуда» и «куда». Появятся варианты: быстрее, надёжнее и с меньшим числом пересадок.',
            ),
          if (trip.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(trip.error!, style: TextStyle(color: context.transit.warning)),
            ),
          if (trip.riding)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => trip.stop(), child: const Text('Завершить поездку')),
            ),
          if (trip.riding && trip.distanceM != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('До конца участка ${trip.distanceM!.round()} м', style: TextStyle(color: context.transit.muted)),
            ),
          if (trip.riding && trip.warning != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF3E2A12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                trip.warning!,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18),
              ),
            ),
          TextField(
            controller: _from,
            decoration: const InputDecoration(labelText: 'Откуда', filled: true),
            onChanged: (value) => _search(value, true),
          ),
          for (final stop in _fromHits.take(4))
            ListTile(
              dense: true,
              title: Text(stop.name),
              onTap: () => setState(() {
                _fromStop = stop;
                _from.text = stop.name;
                _fromHits = const [];
              }),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _to,
            decoration: const InputDecoration(labelText: 'Куда', filled: true),
            onChanged: (value) => _search(value, false),
          ),
          for (final stop in _toHits.take(4))
            ListTile(
              dense: true,
              title: Text(stop.name),
              onTap: () => setState(() {
                _toStop = stop;
                _to.text = stop.name;
                _toHits = const [];
              }),
            ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _plan, child: Text(_busy ? 'Считаем' : 'Построить')),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: context.transit.warning)),
            ),
          for (final plan in _plans)
            _PlanCard(plan: plan, origin: _fromStop, destination: _toStop),
          const SizedBox(height: 20),
          const _AlertSettings(),
        ],
      ),
    );
  }
}

/// Геолокация в фоне нужна, чтобы предупреждение пришло на заблокированном экране.
Future<void> _startTrip(BuildContext context, Itinerary plan) async {
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Предупреждать на заблокированном экране?'),
      content: const Text(
        'Пока идёт поездка, SmartTransit будет знать, где вы находитесь, даже если приложение свёрнуто. '
        'Это нужно только чтобы сказать, когда выходить. Поездку можно завершить из уведомления.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Не сейчас')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Разрешить')),
      ],
    ),
  );
  if (agreed != true || !context.mounted) return;
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Без геолокации режим «Я в пути» не предупредит об остановке')),
      );
    }
    return;
  }
  final background = await Permission.locationAlways.request();
  final notifications = await Permission.notification.request();
  if (!context.mounted) return;
  if (!notifications.isGranted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Без уведомлений предупреждение не придёт на заблокированный экран')),
    );
  }
  if (!background.isGranted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Фоновое местоположение не выдано. Предупреждение сработает, пока экран открыт.')),
    );
  }
  final error = await context.read<TripController>().follow(plan);
  if (error != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }
}

class _AlertSettings extends StatefulWidget {
  const _AlertSettings();

  @override
  State<_AlertSettings> createState() => _AlertSettingsState();
}

class _AlertSettingsState extends State<_AlertSettings> {
  TripSettings _settings = const TripSettings();

  @override
  void initState() {
    super.initState();
    TripSettings.load().then((value) {
      if (mounted) setState(() => _settings = value);
    });
  }

  Future<void> _save(TripSettings next) async {
    setState(() => _settings = next);
    await next.save();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Предупреждения', style: TextStyle(fontWeight: FontWeight.w800)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Звук'),
          value: _settings.sound,
          onChanged: (value) => _save(TripSettings(sound: value, vibration: _settings.vibration)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Вибрация'),
          value: _settings.vibration,
          onChanged: (value) => _save(TripSettings(sound: _settings.sound, vibration: value)),
        ),
      ],
    );
  }
}

IconData _legIcon(TripLeg leg) {
  if (leg.mode != 'walk') return Icons.directions_transit;
  if (leg.approximate) return Icons.show_chart;
  return Icons.directions_walk;
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.origin, required this.destination});

  final Itinerary plan;
  final Stop? origin;
  final Stop? destination;

  @override
  Widget build(BuildContext context) {
    final minutes = (plan.durationSeconds / 60).round();
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${plan.label.isEmpty ? 'Вариант' : plan.label} · $minutes мин · пересадок ${plan.transfers}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            Text(
              'Надёжность ${plan.reliability}% · пешком ${(plan.walkSeconds / 60).round()} мин',
              style: TextStyle(color: context.transit.muted),
            ),
            if (plan.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(plan.note, style: TextStyle(color: context.transit.warning)),
              ),
            for (final leg in plan.legs)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _legIcon(leg),
                      size: 16,
                      color: leg.mode == 'walk' && leg.approximate ? context.transit.warning : context.transit.muted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(legCaption(leg), style: TextStyle(color: context.transit.muted)),
                    ),
                  ],
                ),
              ),
            if (plan.legs.any((leg) => leg.mode == 'walk' && leg.approximate))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.more_horiz, size: 16, color: context.transit.warning),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Пунктир на карте — пеший путь по прямой. Сервис маршрутов не ответил, расстояние примерное.',
                        style: TextStyle(color: context.transit.warning, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 4,
                children: [
                  if (origin != null && destination != null)
                    TextButton(
                      onPressed: () async {
                        final message = await context.read<FavoritesController>().toggleTrip(
                          originStopId: origin!.id,
                          destStopId: destination!.id,
                          originName: origin!.name,
                          destName: destination!.name,
                        );
                        if (message != null && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                        }
                      },
                      child: Text(
                        context.watch<FavoritesController>().containsTrip(origin!.id, destination!.id)
                            ? 'Поездка сохранена'
                            : 'Сохранить поездку',
                      ),
                    ),
                  for (final leg in plan.legs)
                    if (leg.mode == 'ride' && leg.routeId != null)
                      TextButton(
                        onPressed: () async {
                          final message = await context.read<FavoritesController>().toggleRoute(
                            routeId: leg.routeId!,
                            shortName: leg.routeShortName ?? '${leg.routeId}',
                            longName: leg.toStopName ?? leg.instruction,
                            transportType: leg.transportType ?? 'bus',
                            color: leg.color ?? '#152033',
                          );
                          if (message != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                          }
                        },
                        child: Text(
                          context.watch<FavoritesController>().containsRoute(leg.routeId!)
                              ? 'Маршрут ${leg.routeShortName} сохранён'
                              : 'Сохранить ${leg.routeShortName ?? 'маршрут'}',
                        ),
                      ),
                  TextButton(
                    onPressed: () => _startTrip(context, plan),
                    child: const Text('Я в пути'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
