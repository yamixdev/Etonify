import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/formatting.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';

class UpdatePackageDetails extends StatelessWidget {
  const UpdatePackageDetails({super.key, required this.asset});

  final AppUpdateAsset asset;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (name, description) = switch (asset.androidAbi) {
      'arm64-v8a' => (l10n.updatesPackageArm64, l10n.updatesPackageArm64Help),
      'armeabi-v7a' => (l10n.updatesPackageArm32, l10n.updatesPackageArm32Help),
      'x86_64' => ('x86_64', l10n.updatesPackageX64Help),
      'universal' => (
        l10n.updatesUniversalApk,
        l10n.updatesPackageUniversalHelp,
      ),
      _ => (l10n.updatesPackageAndroid, l10n.updatesPackageAndroidHelp),
    };
    final label = Row(
      children: [
        Icon(Icons.memory_rounded, size: 19, color: colors.onSurfaceVariant),
        const SizedBox(width: 8),
        Flexible(child: Text(name, style: theme.textTheme.labelLarge)),
        IconButton(
          key: const ValueKey('update-package-help'),
          tooltip: l10n.updatesPackageHelp,
          icon: const Icon(Icons.help_outline_rounded, size: 20),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              icon: const Icon(Icons.memory_rounded),
              title: Text(name),
              content: Text(description),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.close),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final size = Text(
      asset.sizeBytes > 0
          ? formatBytes(asset.sizeBytes.toDouble())
          : l10n.updatesUnknownSize,
      textAlign: TextAlign.end,
      style: theme.textTheme.labelLarge?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth <
                235 * MediaQuery.textScalerOf(context).scale(1)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [label, size, const SizedBox(height: 6)],
              );
            }
            return Row(
              children: [
                Expanded(flex: 3, child: label),
                const SizedBox(width: 8),
                Expanded(child: size),
              ],
            );
          },
        ),
      ),
    );
  }
}
