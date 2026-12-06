import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/network/api_client.dart';
import '../../core/theme.dart';

/// Политика и согласие — разные экраны. Текст берётся с сервера, версия та же, что пишется в базу.
class LegalDocumentPage extends StatefulWidget {
  const LegalDocumentPage({super.key, required this.kind});

  final String kind;

  @override
  State<LegalDocumentPage> createState() => _LegalDocumentPageState();
}

class _LegalDocumentPageState extends State<LegalDocumentPage> {
  LegalDocument? _document;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final document = await context.read<ApiClient>().legalDocument(widget.kind);
      if (mounted) setState(() => _document = document);
    } on ApiException catch (exc) {
      if (mounted) setState(() => _error = exc.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Не удалось открыть документ');
    }
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    return Scaffold(
      backgroundColor: context.transit.background,
      appBar: AppBar(
        title: Text(document?.title ?? 'Документ', style: const TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: context.transit.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (document == null && _error == null) const LinearProgressIndicator(),
          if (_error != null) Text(_error!, style: const TextStyle(color: Color(0xFF8D6A2F))),
          if (document != null) ...[
            Text('Версия ${document.version}', style: TextStyle(color: context.transit.muted)),
            const SizedBox(height: 12),
            SelectableText(document.body),
          ],
        ],
      ),
    );
  }
}
