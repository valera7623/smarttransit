import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../routes/transit_route.dart';
import '../../shared/transport.dart';
import 'map_filter.dart';

IconData _typeIcon(String type) {
  switch (type) {
    case 'tram':
      return Icons.tram;
    case 'trolley':
      return Icons.electrical_services;
    default:
      return Icons.directions_bus;
  }
}

class MapFilterBar extends StatelessWidget {
  const MapFilterBar({
    super.key,
    required this.types,
    required this.queryController,
    required this.suggestions,
    required this.routeLabel,
    required this.missingRoute,
    required this.onQuery,
    required this.onSubmit,
    required this.onPick,
    required this.onToggle,
    required this.onClearRoute,
    required this.onReset,
  });

  final Set<String> types;
  final TextEditingController queryController;
  final List<TransitRoute> suggestions;
  final String? routeLabel;
  final bool missingRoute;
  final ValueChanged<String> onQuery;
  final VoidCallback onSubmit;
  final ValueChanged<TransitRoute> onPick;
  final ValueChanged<String> onToggle;
  final VoidCallback onClearRoute;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Material(
      color: palette.card.withValues(alpha: 0.96),
      elevation: 2,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final entry in transportChoices.entries)
                  FilterChip(
                    label: Text(entry.value),
                    avatar: Icon(_typeIcon(entry.key), size: 16),
                    selected: types.contains(entry.key),
                    showCheckmark: true,
                    onSelected: (_) => onToggle(entry.key),
                  ),
                TextButton(onPressed: onReset, child: const Text('Все виды и маршруты')),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('route-query'),
              controller: queryController,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Номер маршрута',
                suffixIcon: IconButton(
                  tooltip: 'Найти маршрут',
                  onPressed: onSubmit,
                  icon: const Icon(Icons.search),
                ),
              ),
              onChanged: onQuery,
              onSubmitted: (_) => onSubmit(),
            ),
            if (suggestions.isNotEmpty)
              for (final route in suggestions)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${transportLabel(route.transportType)} ${route.shortName}'),
                  subtitle: route.longName.isEmpty ? null : Text(route.longName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => onPick(route),
                ),
            if (routeLabel != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: InputChip(
                  label: Text(routeLabel!),
                  deleteButtonTooltipMessage: 'Сбросить маршрут',
                  onDeleted: onClearRoute,
                ),
              ),
            if (missingRoute)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Маршрут не найден'),
              ),
          ],
        ),
      ),
    );
  }
}
