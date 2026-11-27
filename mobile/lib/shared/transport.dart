import 'package:material_ui/material_ui.dart';

IconData transportIcon(String type) {
  switch (type) {
    case 'tram':
      return Icons.tram;
    case 'trolley':
      return Icons.directions_bus;
    default:
      return Icons.directions_bus;
  }
}

String transportLabel(String type) {
  switch (type) {
    case 'tram':
      return 'трамвай';
    case 'trolley':
      return 'троллейбус';
    default:
      return 'автобус';
  }
}
