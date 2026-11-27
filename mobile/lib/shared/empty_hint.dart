import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Пустое место с пояснением и, если есть, одним следующим шагом.
class EmptyHint extends StatelessWidget {
  const EmptyHint({
    super.key,
    required this.title,
    required this.body,
    this.icon = Icons.info_outline,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String body;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.transit;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: palette.muted),
          const SizedBox(height: 8),
          Text(title, style: TextStyle(color: palette.ink, fontWeight: FontWeight.w800, fontSize: 18, height: 1.25)),
          const SizedBox(height: 6),
          Text(body, style: TextStyle(color: palette.muted, fontSize: 16, height: 1.4)),
          if (actionLabel != null && onAction != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ),
        ],
      ),
    );
  }
}
