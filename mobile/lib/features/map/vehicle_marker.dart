import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/freshness/freshness.dart';
import '../../shared/format.dart';
import '../arrivals/freshness_badge.dart';
import '../vehicles/vehicle.dart';

Color parseHex(String hex) {
  var value = hex.replaceAll('#', '');
  if (value.length == 6) value = 'FF$value';
  return Color(int.parse(value, radix: 16));
}

class VehicleMarker extends StatelessWidget {
  const VehicleMarker({
    super.key,
    required this.vehicle,
    required this.freshness,
    required this.age,
    required this.selected,
  });

  final Vehicle vehicle;
  final Freshness freshness;
  final double age;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color = parseHex(vehicle.color);
    final lost = freshness == Freshness.lost;
    return Opacity(
      opacity: freshnessOpacity(freshness),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!lost)
            Transform.rotate(
              angle: vehicle.bearing * math.pi / 180,
              child: Icon(Icons.arrow_drop_up, size: 18, color: color),
            )
          else
            const Icon(Icons.gps_off, size: 14, color: Color(0xFF8B93A1)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: lost ? const Color(0xFFF4F5F7) : Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? color : freshnessColor(freshness),
                width: selected ? 2.5 : 1.5,
              ),
            ),
            child: Text(
              vehicle.routeShortName,
              style: TextStyle(
                color: lost ? const Color(0xFF5E6A7D) : color,
                fontWeight: FontWeight.w800,
                fontSize: 12,
              ),
            ),
          ),
          if (freshness != Freshness.fresh)
            Text(
              formatAge(age),
              style: const TextStyle(fontSize: 10, color: Color(0xFF5E6A7D)),
            ),
        ],
      ),
    );
  }
}
