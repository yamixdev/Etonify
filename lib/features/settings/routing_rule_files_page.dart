import 'dart:async';

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/formatting.dart';
import 'package:meow_client/core/network/remote_download_error_message.dart';
import 'package:meow_client/core/widgets/app_notice.dart';
import 'package:meow_client/data/routing/russia_route_data_service.dart';
import 'package:meow_client/features/settings/settings_ui.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shows the on-device sing-box rule-set files separately from preset choice.
///
/// Rule selection stays lightweight: this screen owns preparing and refreshing
/// the bundled `.srs` files, while [TrafficRulesPage] only applies one preset.
class RoutingRuleFilesPage extends StatefulWidget {
  const RoutingRuleFilesPage({
    super.key,
    required this.currentStatus,
    required this.onRefresh,
    this.onPrepare,
    this.onCheck,
    this.loadFiles,
    this.activity,
  });

  final RussiaRouteDataStatus currentStatus;
  final Future<RussiaRouteDataStatus> Function() onRefresh;
  final Future<RussiaRouteDataStatus> Function()? onPrepare;
  final Future<RussiaRouteUpdateCheck> Function()? onCheck;
  final Future<List<RussiaRouteDataFile>> Function()? loadFiles;
  final RussiaRouteUpdateActivity? activity;

  @override
  State<RoutingRuleFilesPage> createState() => _RoutingRuleFilesPageState();
}

class _RoutingRuleFilesPageState extends State<RoutingRuleFilesPage> {
  static final Uri _sourceUri = Uri.parse(
    '${RussiaRouteDataService.sourceRepositoryUrl}/releases',
  );

  late RussiaRouteDataStatus _status;
  List<RussiaRouteDataFile> _files = const <RussiaRouteDataFile>[];
  RussiaRouteUpdateProgress? _progress;
  DateTime? _operationStartedAt;
  Timer? _etaTicker;
  bool _busy = false;
  bool _refreshingHere = false;
  int _filesGeneration = 0;
  RussiaRouteUpdateActivity get _activity =>
      widget.activity ?? RussiaRouteDataService.instance;

  @override
  void initState() {
    super.initState();
    _status = widget.currentStatus;
    final service = _activity;
    _busy = service.isUpdating;
    _progress = service.progress.value;
    service.progress.addListener(_handleProgress);
    unawaited(_loadFiles());
    if (!_status.available && !_busy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_refresh(initialPreparation: true));
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant RoutingRuleFilesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activity, widget.activity)) {
      (oldWidget.activity ?? RussiaRouteDataService.instance).progress
          .removeListener(_handleProgress);
      _activity.progress.addListener(_handleProgress);
      _handleProgress();
    }
    if (!_busy && !identical(oldWidget.currentStatus, widget.currentStatus)) {
      _status = widget.currentStatus;
      unawaited(_loadFiles());
    }
  }

  @override
  void dispose() {
    _etaTicker?.cancel();
    _activity.progress.removeListener(_handleProgress);
    super.dispose();
  }

  void _handleProgress() {
    if (!mounted) return;
    final service = _activity;
    final wasBusy = _busy;
    setState(() {
      final progress = service.progress.value;
      if (progress != null || !_refreshingHere) _progress = progress;
      _busy = _refreshingHere || service.isUpdating;
      if (wasBusy && !_busy) {
        _status = widget.currentStatus;
      }
    });
    if (wasBusy && !_busy) {
      unawaited(_loadFiles());
    }
  }

  Future<void> _loadFiles() async {
    final generation = ++_filesGeneration;
    final load =
        widget.loadFiles ?? RussiaRouteDataService.instance.listInstalledFiles;
    final files = await load();
    if (!mounted || generation != _filesGeneration) return;
    setState(() => _files = files);
  }

  Future<void> _openSource() async {
    final opened = await launchUrl(
      _sourceUri,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      AppNotice.show(
        context,
        AppLocalizations.of(context).routingRuleFilesOpenSourceFailed,
        tone: AppNoticeTone.error,
      );
    }
  }

  Future<void> _refresh({
    bool initialPreparation = false,
    bool checkOnly = false,
  }) async {
    if (_busy) return;
    _operationStartedAt = DateTime.now();
    _etaTicker?.cancel();
    if (!checkOnly) {
      _etaTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && (_progress?.totalBytes ?? 0) > 0) {
          setState(() {});
        }
      });
    }
    setState(() {
      _refreshingHere = true;
      _busy = true;
      _progress = const RussiaRouteUpdateProgress(
        stage: RussiaRouteUpdateStage.checking,
      );
    });
    try {
      final prepare = widget.onPrepare;
      final status = checkOnly
          ? (await (widget.onCheck ??
                    RussiaRouteDataService.instance.checkForUpdate)())
                .status
          : initialPreparation && prepare != null
          ? await prepare()
          : await widget.onRefresh();
      if (!mounted) return;
      setState(() => _status = status);
      if (!checkOnly) await _loadFiles();
      if (mounted &&
          !checkOnly &&
          !initialPreparation &&
          status.bundles.values.any((bundle) => bundle.updateFailed)) {
        AppNotice.show(
          context,
          AppLocalizations.of(context).routingRuleFilesPartialUpdate,
          tone: AppNoticeTone.warning,
        );
      }
    } catch (error) {
      if (mounted && !initialPreparation) {
        AppNotice.show(
          context,
          remoteDownloadErrorMessage(AppLocalizations.of(context), error) ??
              AppLocalizations.of(context).trafficRulesPrepareFailed,
          tone: AppNoticeTone.error,
        );
      }
    } finally {
      _etaTicker?.cancel();
      _etaTicker = null;
      if (mounted) {
        setState(() {
          _refreshingHere = false;
          _busy = _activity.isUpdating;
          _progress = _activity.progress.value;
          _operationStartedAt = null;
        });
      }
    }
  }

  String _progressText(AppLocalizations l10n) {
    final progress = _progress;
    if (progress == null) return l10n.russiaRoutesPreparingHint;
    final isRetrying = progress.isRetryingWithoutVpn;
    if (progress.totalBytes > 0) {
      final text = l10n.russiaRoutesDownloadProgress(
        formatRuleSetBytes(progress.completedBytes),
        formatRuleSetBytes(progress.totalBytes),
      );
      return isRetrying
          ? '${l10n.remoteDownloadRetryWithoutVpn} • $text'
          : text;
    }
    if (progress.totalItems > 0) {
      final text = l10n.russiaRoutesItemsProgress(
        progress.completedItems,
        progress.totalItems,
      );
      return isRetrying
          ? '${l10n.remoteDownloadRetryWithoutVpn} • $text'
          : text;
    }
    if (progress.completedItems > 0) {
      final text = l10n.russiaRoutesItemsProcessed(progress.completedItems);
      return isRetrying
          ? '${l10n.remoteDownloadRetryWithoutVpn} • $text'
          : text;
    }
    if (isRetrying ||
        progress.stage == RussiaRouteUpdateStage.retryingWithoutVpn) {
      return l10n.remoteDownloadRetryWithoutVpnHint;
    }
    return l10n.russiaRoutesPreparingHint;
  }

  String? _etaText(AppLocalizations l10n) {
    final progress = _progress;
    final startedAt = _operationStartedAt;
    if (progress == null || startedAt == null || progress.totalBytes <= 0) {
      return null;
    }
    final completed = progress.completedBytes;
    final remaining = progress.totalBytes - completed;
    final elapsed = DateTime.now().difference(startedAt);
    if (completed <= 0 || remaining <= 0 || elapsed.inSeconds < 2) {
      return null;
    }
    final bytesPerSecond = completed / elapsed.inMilliseconds * 1000;
    if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return null;
    final seconds = (remaining / bytesPerSecond).ceil();
    if (seconds <= 0) return null;
    return l10n.routingRuleFilesEta(_shortDuration(l10n, seconds));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final totalSizeBytes = _files.fold<int>(
      0,
      (total, file) => total + file.sizeBytes,
    );
    final bundleCount = RussiaRouteBundle.values.length;
    final availableBundles = RussiaRouteBundle.values
        .where((bundle) => _status.bundleStatus(bundle).available)
        .length;
    final stage = _progress?.stage;

    return ProgressiveBlurScaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(l10n.routingRuleFilesTitle),
        ),
      ),
      body: Theme(
        data: settingsTileTheme(context),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            settingsScreenPadding.left,
            progressiveHeaderTopPadding(context, settingsScreenPadding.top),
            settingsScreenPadding.right,
            appBottomSafePadding(context, settingsScreenPadding.bottom),
          ),
          children: [
            SettingsTileGroup(
              dividerIndent: 64,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  leading: SettingsLeadingIcon(
                    icon: Icons.folder_copy_rounded,
                    color: cs.primary,
                  ),
                  title: Text(
                    _busy
                        ? _stageLabel(
                            l10n,
                            stage == RussiaRouteUpdateStage.complete &&
                                    _refreshingHere
                                ? RussiaRouteUpdateStage.activating
                                : stage,
                          )
                        : availableBundles == bundleCount
                        ? l10n.routingRuleFilesReadyTitle
                        : l10n.routingRuleFilesBundleCount(
                            availableBundles,
                            bundleCount,
                          ),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _busy
                              ? _progressText(l10n)
                              : availableBundles == bundleCount
                              ? l10n.routingRuleFilesReadySubtitle
                              : l10n.routingRuleFilesMissingBundlesHint,
                        ),
                        if (_busy) ...[
                          const Gap(10),
                          AppLinearProgressIndicator(
                            value: _progress?.fraction,
                          ),
                          if (_etaText(l10n) case final eta?) ...[
                            const Gap(6),
                            Text(
                              eta,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : _refresh,
                        icon: _busy
                            ? const AppLoadingIndicator.compact()
                            : const Icon(Icons.download_rounded),
                        label: Text(l10n.routingRuleFilesUpdateAction),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _refresh(checkOnly: true),
                        child: Text(l10n.routingRuleFilesCheckAction),
                      ),
                    ],
                  ),
                ),
                _RouteMetadataTile(
                  icon: Icons.source_rounded,
                  label: l10n.routingRuleFilesSourceTitle,
                  value: l10n.russiaRoutesLiveSource,
                  trailingIcon: Icons.open_in_new_rounded,
                  onTap: _openSource,
                  link: true,
                ),
                _RouteMetadataTile(
                  icon: Icons.event_rounded,
                  label: l10n.routingRuleFilesVersionTitle,
                  value: _status.available
                      ? _formatRouteVersion(_status.versionTag)
                      : '—',
                ),
                _RouteMetadataTile(
                  icon: Icons.new_releases_outlined,
                  label: l10n.routingRuleFilesLatestVersionTitle,
                  value: switch (_status.latestReleaseTag) {
                    final tag? =>
                      parseRussiaRouteVersionTimestamp(tag) == null &&
                              _status.latestReleasePublishedAt != null
                          ? MaterialLocalizations.of(context).formatMediumDate(
                              _status.latestReleasePublishedAt!.toLocal(),
                            )
                          : _formatRouteVersion(tag),
                    null => '—',
                  },
                ),
                _RouteMetadataTile(
                  icon: Icons.inventory_2_outlined,
                  label: l10n.routingRuleFilesCountTitle,
                  value: '${_files.length}',
                ),
                _RouteMetadataTile(
                  icon: Icons.data_usage_rounded,
                  label: l10n.routingRuleFilesTotalSizeTitle,
                  value: formatRuleSetBytes(totalSizeBytes),
                ),
              ],
            ),
            const Gap(settingsIslandGap),
            SettingsTileGroup(
              children: [
                for (final bundle in RussiaRouteBundle.values)
                  _bundleTile(context, bundle),
              ],
            ),
            const Gap(settingsSectionGap),
            if (_files.isEmpty)
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.folder_off_rounded),
                  title: Text(l10n.routingRuleFilesEmptyTitle),
                  subtitle: Text(l10n.routingRuleFilesEmptySubtitle),
                ),
              )
            else
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  title: Text(l10n.routingRuleFilesListTitle),
                  children: [
                    for (final file in _files) _RoutingRuleFileTile(file: file),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bundleTile(BuildContext context, RussiaRouteBundle bundle) {
    final l10n = AppLocalizations.of(context);
    final status = _status.bundleStatus(bundle);
    final title = switch (bundle) {
      RussiaRouteBundle.runetFreedom => 'RunetFreedom',
      RussiaRouteBundle.curatedDirect => l10n.trafficRuleBundleCurated,
      RussiaRouteBundle.ai => l10n.trafficRuleBundleAi,
      RussiaRouteBundle.social => l10n.trafficRuleBundleSocial,
    };
    final detail = switch (status) {
      RussiaRouteBundleStatus(available: true, updateFailed: true) =>
        l10n.trafficRuleDataSavedCopy,
      RussiaRouteBundleStatus(available: false) =>
        l10n.trafficRuleDataUnavailable,
      RussiaRouteBundleStatus(updatedAt: final date?) =>
        MaterialLocalizations.of(context).formatMediumDate(date),
      _ => l10n.trafficRuleDataReady,
    };
    return ListTile(title: Text(title), subtitle: Text(detail));
  }
}

class _RouteMetadataTile extends StatelessWidget {
  const _RouteMetadataTile({
    required this.icon,
    required this.label,
    required this.value,
    this.trailingIcon,
    this.onTap,
    this.link = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final IconData? trailingIcon;
  final VoidCallback? onTap;
  final bool link;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final stacked =
        MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(14) > 22;
    final valueRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            value,
            maxLines: stacked ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            textAlign: stacked ? TextAlign.start : TextAlign.end,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: onTap == null ? cs.onSurface : cs.primary,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (trailingIcon case final icon?) ...[
          const Gap(6),
          Icon(icon, size: 18, color: cs.primary),
        ],
      ],
    );
    return Semantics(
      link: link,
      button: onTap != null && !link,
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        onTap: onTap,
        leading: SettingsLeadingIcon(
          icon: icon,
          color: cs.primary,
          size: 36,
          iconSize: 18,
        ),
        title: Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: stacked ? valueRow : null,
        trailing: stacked
            ? null
            : ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .48,
                ),
                child: valueRow,
              ),
      ),
    );
  }
}

class _RoutingRuleFileTile extends StatelessWidget {
  const _RoutingRuleFileTile({required this.file});

  final RussiaRouteDataFile file;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: SettingsLeadingIcon(
        icon: file.isGeoIp ? Icons.public_rounded : Icons.language_rounded,
        color: file.isGeoIp ? cs.primary : cs.secondary,
        size: 36,
        iconSize: 18,
      ),
      title: Text(
        file.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: Text(
        formatRuleSetBytes(file.sizeBytes),
        style: theme.textTheme.labelLarge?.copyWith(
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

String _stageLabel(
  AppLocalizations l10n,
  RussiaRouteUpdateStage? stage,
) => switch (stage) {
  RussiaRouteUpdateStage.checking => l10n.russiaRoutesStageChecking,
  RussiaRouteUpdateStage.retryingWithoutVpn =>
    l10n.remoteDownloadRetryWithoutVpn,
  RussiaRouteUpdateStage.downloadingPackage =>
    l10n.russiaRoutesStageDownloading,
  RussiaRouteUpdateStage.verifyingPackage => l10n.russiaRoutesStageVerifying,
  RussiaRouteUpdateStage.extractingPackage => l10n.russiaRoutesStageExtracting,
  RussiaRouteUpdateStage.downloadingCategories =>
    l10n.russiaRoutesStageCategories,
  RussiaRouteUpdateStage.compiling => l10n.russiaRoutesStageCompiling,
  RussiaRouteUpdateStage.activating => l10n.russiaRoutesStageActivating,
  RussiaRouteUpdateStage.complete => l10n.russiaRoutesStageComplete,
  null => l10n.russiaRoutesPreparingStatus,
};

String _shortDuration(AppLocalizations l10n, int seconds) {
  if (seconds >= 60) {
    return l10n.routingRuleFilesMinutesShort((seconds / 60).ceil());
  }
  return l10n.routingRuleFilesSecondsShort(seconds);
}

String _formatRouteVersion(String value) {
  final timestamp = parseRussiaRouteVersionTimestamp(value);
  if (timestamp == null) return value.replaceFirst('bundled-', '');
  final month = timestamp.month.toString().padLeft(2, '0');
  final day = timestamp.day.toString().padLeft(2, '0');
  final hour = timestamp.hour.toString().padLeft(2, '0');
  final minute = timestamp.minute.toString().padLeft(2, '0');
  return '$day.$month.${timestamp.year} $hour:$minute';
}
