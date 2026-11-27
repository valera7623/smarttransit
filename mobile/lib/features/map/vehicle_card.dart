import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/freshness/freshness.dart';
import '../../core/theme.dart';
import '../../shared/transport.dart';
import '../arrivals/freshness_badge.dart';
import '../favorites/favorites_controller.dart';
import '../vehicles/vehicle.dart';
import 'vehicle_marker.dart';

class VehicleCard extends StatelessWidget {
  const VehicleCard({
    super.key,
    required this.vehicle,
    required this.freshness,
    required this.age,
    required this.onClose,
  });

  final Vehicle vehicle;
  final Freshness freshness;
  final double age;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final color = parseHex(vehicle.color);
    final saved = context.watch<FavoritesController>().containsRoute(vehicle.routeId);
    final speed = (vehicle.speedMps * 3.6).round();
    final next = vehicle.nextStopName;
    return Material(
      color: context.transit.card,
      elevation: 3,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
                  child: Text(
                    vehicle.routeShortName,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(transportIcon(vehicle.transportType), size: 16),
                const SizedBox(width: 4),
                Expanded(child: Text(transportLabel(vehicle.transportType), overflow: TextOverflow.ellipsis)),
                IconButton(
                  tooltip: saved ? 'Убрать маршрут из избранного' : 'Сохранить маршрут',
                  onPressed: () async {
                    final message = await context.read<FavoritesController>().toggleRoute(
                      routeId: vehicle.routeId,
                      shortName: vehicle.routeShortName,
                      longName: vehicle.headsign,
                      transportType: vehicle.transportType,
                      color: vehicle.color,
                    );
                    if (message != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                    }
                  },
                  icon: Icon(saved ? Icons.star : Icons.star_border, color: const Color(0xFFB86E00)),
                ),
                IconButton(tooltip: 'Закрыть', onPressed: onClose, icon: const Icon(Icons.close)),
              ],
            ),
            Text('до ${vehicle.headsign}', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (next != null)
              Text(
                vehicle.dwelling ? 'Стоит: $next' : 'Далее: $next',
                style: TextStyle(color: context.transit.muted),
              ),
            if (speed > 0) Text('$speed км/ч', style: TextStyle(color: context.transit.muted)),
            const SizedBox(height: 6),
            FreshnessBadge(freshness: freshness, age: age),
            if (vehicle.telemetryGap && freshness != Freshness.fresh)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Демонстрация обрыва телеметрии',
                  style: TextStyle(color: context.transit.warning, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
