import 'package:material_ui/material_ui.dart';

import '../../core/freshness/freshness.dart';
import '../../shared/format.dart';

Color freshnessColor(Freshness freshness) {
  switch (freshness) {
    case Freshness.fresh:
      return const Color(0xFF0E7A62);
    case Freshness.delayed:
      return const Color(0xFFB86E00);
    case Freshness.stale:
      return const Color(0xFF8D6A2F);
    case Freshness.lost:
      return const Color(0xFF8B93A1);
  }
}

String freshnessLabel(Freshness freshness) {
  switch (freshness) {
    case Freshness.fresh:
      return 'Свежие';
    case Freshness.delayed:
      return 'Задержка фида';
    case Freshness.stale:
      return 'Данные устарели';
    case Freshness.lost:
      return 'Нет сигнала';
  }
}

double freshnessOpacity(Freshness freshness) {
  switch (freshness) {
    case Freshness.fresh:
      return 1;
    case Freshness.delayed:
      return 0.92;
    case Freshness.stale:
      return 0.62;
    case Freshness.lost:
      return 0.38;
  }
}

class FreshnessBadge extends StatelessWidget {
  const FreshnessBadge({
    super.key,
    required this.freshness,
    required this.age,
  });

  final Freshness freshness;
  final double age;

  @override
  Widget build(BuildContext context) {
    final color = freshnessColor(freshness);
    final title = freshnessStatus(freshness, age);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          title,
          style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
        ),
        if (freshness != Freshness.fresh) ...[
          const SizedBox(width: 6),
          Text(
            formatAge(age),
            style: const TextStyle(color: Color(0xFF5E6A7D), fontSize: 12),
          ),
        ],
      ],
    );
  }
}
