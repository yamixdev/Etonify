import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/widgets/app_notice.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

/// Android can deliver the settings result before Flutter resumes. Also
/// defer a completed automatic download while the screen is locked.
Future<bool> _waitForForeground() async {
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) return true;
  if (state == AppLifecycleState.detached) return false;
  final ready = Completer<bool>();
  final listener = AppLifecycleListener(
    onStateChange: (next) {
      if (ready.isCompleted) return;
      if (next == AppLifecycleState.resumed) ready.complete(true);
      if (next == AppLifecycleState.detached) ready.complete(false);
    },
  );
  try {
    return await ready.future;
  } finally {
    listener.dispose();
  }
}

/// Both entry points share one permission prompt and one installer launch.
/// A later resume alone must never trigger a cancelled installation.
Future<void> launchUpdateInstaller({
  required BuildContext context,
  required AppUpdateService service,
  required SingboxRuntime runtime,
  required bool Function() isCurrent,
}) {
  final revision = service.installerCacheRevision.value;
  bool valid() =>
      context.mounted &&
      isCurrent() &&
      service.installerCacheRevision.value == revision;

  return service.launchInstaller(() async {
    if (!await _waitForForeground() || !valid()) return;
    final allowed = await runtime.canInstallApks();
    // The activity can lose focus while a platform call is in flight.
    if (!await _waitForForeground() || !context.mounted || !valid()) return;
    if (!allowed) {
      final l10n = AppLocalizations.of(context);
      final open = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          icon: const Icon(Icons.install_mobile_rounded),
          title: Text(l10n.updatesInstallPermissionTitle),
          content: Text(l10n.updatesInstallPermissionMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.updatesInstallPermissionOpen),
            ),
          ],
        ),
      );
      if (open != true || !await _waitForForeground() || !valid()) return;
      await runtime.openApkInstallSettings();
      if (!await _waitForForeground() || !valid()) return;
      final granted = await runtime.canInstallApks();
      if (!await _waitForForeground() || !context.mounted || !valid()) return;
      if (!granted) {
        AppNotice.show(
          context,
          l10n.updatesInstallPermissionHint,
          tone: AppNoticeTone.warning,
        );
        return;
      }
    }
    await runtime.installDownloadedApk();
  });
}
