import 'package:material_ui/material_ui.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';

Future<String?> showBackupPasswordDialog(
  BuildContext context, {
  required String title,
}) async {
  var password = '';
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: TextField(
        onChanged: (value) => password = value,
        autofocus: true,
        obscureText: true,
        decoration: InputDecoration(
          hintText: AppLocalizations.of(dialogContext).backupPasswordHint,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(
            MaterialLocalizations.of(dialogContext).cancelButtonLabel,
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(password),
          child: Text(AppLocalizations.of(dialogContext).continueAction),
        ),
      ],
    ),
  );
  final trimmed = result?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}
