import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/freshness/freshness.dart';
import '../../shared/format.dart';
import '../arrivals/freshness_badge.dart';
import '../vehicles/vehicle.dart';

/// Квадрат маркера. Центр совпадает с координатой машины.
const vehicleMarkerWidth = 76.0;
const vehicleMarkerHeight = 88.0;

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
      child: SizedBox(
        width: vehicleMarkerWidth,
        height: vehicleMarkerHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            VehicleHeadingBadge(
              label: vehicle.routeShortName,
              transportType: vehicle.transportType,
              color: lost ? const Color(0xFF5E6A7D) : color,
              ring: lost
                  ? const Color(0xFF8B93A1)
                  : (selected ? color : freshnessColor(freshness)),
              bearingDegrees: vehicle.bearing,
              showHeading: !lost,
              selected: selected,
              lost: lost,
            ),
            if (freshness != Freshness.fresh)
              Align(
                alignment: Alignment.bottomCenter,
                child: Text(
                  formatAge(age),
                  style: const TextStyle(fontSize: 10, color: Color(0xFF5E6A7D), height: 1),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Кружок номера и треугольный нос по курсу. Номер не вращается.
class VehicleHeadingBadge extends StatelessWidget {
  const VehicleHeadingBadge({
    super.key,
    required this.label,
    required this.transportType,
    required this.color,
    required this.ring,
    required this.bearingDegrees,
    required this.showHeading,
    required this.selected,
    required this.lost,
  });

  final String label;
  final String transportType;
  final Color color;
  final Color ring;
  final double bearingDegrees;
  final bool showHeading;
  final bool selected;
  final bool lost;

  double get _diameter {
    if (label.length <= 2) return 32;
    if (label.length == 3) return 36;
    return 42;
  }

  @override
  Widget build(BuildContext context) {
    final diameter = _diameter;
    final tram = transportType == 'tram';
    final trolley = transportType == 'trolley';
    final outer = trolley ? diameter + 6 : diameter;
    return SizedBox(
      key: ValueKey('marker-$transportType'),
      width: 64,
      height: 64,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (showHeading)
            Transform.rotate(
              angle: bearingDegrees * math.pi / 180,
              child: CustomPaint(
                size: const Size(64, 64),
                painter: VehicleHeadingPainter(color: color, radius: outer / 2),
              ),
            ),
          if (lost)
            const Align(
              alignment: Alignment(0, -0.95),
              child: Icon(Icons.gps_off, size: 12, color: Color(0xFF8B93A1)),
            ),
          Container(
            width: outer,
            height: outer,
            alignment: Alignment.center,
            decoration: trolley
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: color, width: 1.5),
                  )
                : null,
            child: Container(
            width: diameter,
            height: diameter,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: lost ? const Color(0xFFF4F5F7) : Colors.white,
              shape: tram ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: tram ? BorderRadius.circular(8) : null,
              border: Border.all(color: ring, width: selected ? 2.5 : 1.5),
              boxShadow: const [
                BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1)),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
          ),
        ],
      ),
    );
  }
}

/// Нос смотрит вверх. Снаружи его поворачивают на курс: 0° север, по часовой.
class VehicleHeadingPainter extends CustomPainter {
  const VehicleHeadingPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final tipY = center.dy - radius - 10;
    final baseY = center.dy - radius + 3;
    const half = 6.5;

    Path triangle(double grow) {
      return Path()
        ..moveTo(center.dx, tipY - grow)
        ..lineTo(center.dx - half - grow, baseY)
        ..lineTo(center.dx + half + grow, baseY)
        ..close();
    }

    canvas.drawPath(triangle(1.8), Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawPath(triangle(0), Paint()..color = color);
  }

  @override
  bool shouldRepaint(VehicleHeadingPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.radius != radius;
  }
}
