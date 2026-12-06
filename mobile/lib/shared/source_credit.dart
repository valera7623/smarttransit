import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import '../features/vehicles/realtime_controller.dart';

/// Строка источника GTFS. Текст приходит с /meta, не собирается на клиенте.
class SourceCredit extends StatelessWidget {
  const SourceCredit({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final realtime = context.watch<RealtimeController>();
    final text = realtime.attribution.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final url = realtime.sourceUrl.trim();
    final style = TextStyle(
      color: context.transit.ink,
      fontSize: compact ? 11 : 12,
      decoration: url.isEmpty ? null : TextDecoration.underline,
    );
    final line = Text(text, style: style, maxLines: compact ? 1 : 3);
    if (url.isEmpty) {
      return compact ? _chip(context, line) : line;
    }
    final button = TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: context.transit.ink,
      ),
      onPressed: () => openSourceUrl(url),
      child: line,
    );
    return compact ? _chip(context, button) : button;
  }

  Widget _chip(BuildContext context, Widget child) {
    return Material(
      color: context.transit.card.withValues(alpha: 0.94),
      elevation: 1,
      borderRadius: BorderRadius.circular(8),
      child: child,
    );
  }
}

Future<void> openSourceUrl(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
