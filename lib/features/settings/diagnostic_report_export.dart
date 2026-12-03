import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:meow_client/features/legal/legal_consent_page.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

Future<String?> exportDiagnosticReport(
  BuildContext context, {
  required FutureOr<String> Function() readContent,
  required String suggestedName,
}) async {
  final runtime = SingboxRuntime.instance;
  final accepted = await runtime.hasAcceptedLogExportPrivacy();
  if (!context.mounted) return null;
  if (!accepted) {
    final consent = await showDialog<bool>(
      context: context,
      builder: (context) => const _LogExportPrivacyDialog(),
    );
    if (consent != true || !context.mounted) return null;
    await runtime.acceptLogExportPrivacy();
  }
  if (!context.mounted) return null;
  final content = await readContent();
  if (!context.mounted || content.trim().isEmpty) return null;
  return runtime.exportLogs(content: content, suggestedName: suggestedName);
}

class _LogExportPrivacyDialog extends StatelessWidget {
  const _LogExportPrivacyDialog();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      icon: Icon(Icons.privacy_tip_outlined, color: theme.colorScheme.primary),
      title: Text(l10n.logsExportPrivacyTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.logsExportDescription),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => LegalDocumentPage(
                  title: l10n.legalPrivacyTitle,
                  body: l10n.legalPrivacyBody,
                ),
              ),
            ),
            child: Text(l10n.legalPrivacyTitle),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.logsExportPrivacyDecline),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.logsExportPrivacyAccept),
        ),
      ],
    );
  }
}
