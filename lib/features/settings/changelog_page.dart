import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/data/update/app_changelog_service.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';
import 'package:meow_client/widgets/release_notes_card.dart';

class ChangelogPage extends StatefulWidget {
  const ChangelogPage({
    super.key,
    required this.currentVersion,
    this.initialInfo,
    this.changelog,
    this.onCheckUpdates,
    this.onOpenUpdates,
  });

  final String currentVersion;
  final AppUpdateInfo? initialInfo;
  final AppChangelogService? changelog;
  final Future<AppUpdateCheckResult> Function()? onCheckUpdates;
  final VoidCallback? onOpenUpdates;

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  String? _bundledNotes;
  String _installedNotes = '';
  String _latestNotes = '';
  AppUpdateCheckResult? _result;
  bool _checking = false;
  bool _refreshingNotes = false;
  bool _checkFailed = false;
  Animation<double>? _routeAnimation;
  bool _contentReady = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialInfo == null) unawaited(_loadBundledNotes());
    unawaited(_loadCachedNotes());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (identical(animation, _routeAnimation)) return;
    _routeAnimation?.removeStatusListener(_handleRouteAnimation);
    _routeAnimation = animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      _contentReady = true;
    } else {
      animation.addStatusListener(_handleRouteAnimation);
    }
  }

  void _handleRouteAnimation(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted || _contentReady) {
      return;
    }
    _routeAnimation?.removeStatusListener(_handleRouteAnimation);
    setState(() => _contentReady = true);
  }

  Future<void> _loadBundledNotes() async {
    var notes = '';
    try {
      notes = AppChangelogService.installedReleaseNotes(
        await rootBundle.loadString('CHANGELOG.md'),
        widget.currentVersion,
      );
    } on FlutterError {
      // The empty state still shows the installed version.
    }
    if (mounted) setState(() => _bundledNotes = notes);
  }

  Future<void> _loadCachedNotes() async {
    final service = widget.changelog;
    if (service == null) return;
    final info = widget.initialInfo;
    final notes = await service.cachedNotes(
      info?.displayVersion ?? widget.currentVersion,
    );
    if (!mounted || _checking || _result != null) return;
    setState(() {
      if (info == null) {
        _installedNotes = notes;
      } else {
        _latestNotes = notes;
      }
    });
  }

  Future<void> _checkForUpdates() async {
    final check = widget.onCheckUpdates;
    if (_checking || _refreshingNotes || check == null) return;
    setState(() {
      _checking = true;
      _checkFailed = false;
    });
    try {
      final result = await check();
      if (!mounted) return;
      final service = widget.changelog;
      final info = result.info;
      final refresh =
          service != null && result.status != AppUpdateStatus.downloading;
      setState(() {
        if (_result?.info?.displayVersion != info?.displayVersion) {
          _latestNotes = '';
        }
        _result = result;
        _checkFailed =
            result.error != null || result.status == AppUpdateStatus.error;
        _checking = false;
        _refreshingNotes = refresh;
      });
      if (!refresh) return;
      await service.refresh(
        channel: info?.channel.name,
        releaseTag: info?.tagName,
      );
      final installed = await service.cachedNotes(widget.currentVersion);
      final latest = info == null
          ? null
          : await service.cachedNotes(info.displayVersion);
      if (!mounted) return;
      setState(() {
        _installedNotes = installed;
        _latestNotes = latest ?? '';
      });
    } catch (_) {
      if (mounted) setState(() => _checkFailed = true);
    } finally {
      if (mounted) {
        setState(() {
          _checking = false;
          _refreshingNotes = false;
        });
      }
    }
  }

  String? _checkStatus(AppLocalizations l10n) {
    if (_checking) return l10n.updatesChecking;
    if (_checkFailed) return l10n.updatesErrorTitle;
    return switch (_result?.status) {
      AppUpdateStatus.upToDate => l10n.updatesUpToDateTitle,
      AppUpdateStatus.currentVersionNewer =>
        l10n.updatesCurrentVersionNewerTitle,
      AppUpdateStatus.noReleaseAvailable => l10n.updatesNoChannelReleaseTitle,
      AppUpdateStatus.updateAvailable => l10n.updatesAvailableTitle,
      AppUpdateStatus.downloading => l10n.updatesDownloadingTitle,
      AppUpdateStatus.downloaded => l10n.updatesDownloadedTitle,
      AppUpdateStatus.unsupportedAndroid => l10n.updatesUnsupportedAndroidTitle,
      _ => null,
    };
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_handleRouteAnimation);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final initial = widget.initialInfo;
    final latest = switch (_result?.status) {
      AppUpdateStatus.updateAvailable ||
      AppUpdateStatus.downloading ||
      AppUpdateStatus.downloaded ||
      AppUpdateStatus.unsupportedAndroid => _result?.info,
      _ => null,
    };
    final status = _checkStatus(l10n);
    final body = initial != null
        ? (_latestNotes.isEmpty ? initial.body : _latestNotes)
        : (_installedNotes.isEmpty ? _bundledNotes : _installedNotes);
    return ProgressiveBlurScaffold(
      appBar: AppBar(title: Text(l10n.updatesReleaseNotesTitle)),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          progressiveHeaderTopPadding(context, 8),
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          if (widget.onCheckUpdates != null) ...[
            FilledButton.tonalIcon(
              onPressed: _checking || _refreshingNotes
                  ? null
                  : _checkForUpdates,
              icon: _checking || _refreshingNotes
                  ? const AppLoadingIndicator(size: 18)
                  : const Icon(Icons.refresh_rounded),
              label: Text(l10n.changelogCheckUpdates),
            ),
            if (status != null) ...[
              const Gap(6),
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
            if (latest != null) ...[
              const Gap(10),
              _ChangelogVersionHeader(
                title: l10n.updatesLatestVersion,
                version: latest.displayVersion,
              ),
              if (widget.onOpenUpdates case final openUpdates?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: openUpdates,
                    icon: const Icon(Icons.system_update_alt_rounded),
                    label: Text(l10n.changelogOpenUpdates),
                  ),
                ),
              if (_contentReady)
                ReleaseNotesCard(
                  body: _latestNotes.isEmpty ? latest.body : _latestNotes,
                  showHeading: false,
                  limitBody: false,
                  allowImages: true,
                ),
            ],
            const Gap(12),
          ],
          _ChangelogVersionHeader(
            title: initial == null
                ? l10n.updatesCurrentVersion
                : l10n.updatesLatestVersion,
            version: initial?.displayVersion ?? widget.currentVersion,
          ),
          const Gap(10),
          if (_contentReady && body != null)
            ReleaseNotesCard(
              body: body,
              showHeading: false,
              limitBody: false,
              allowImages: true,
            )
          else
            const _ChangelogLoadingCard(),
        ],
      ),
    );
  }
}

class _ChangelogVersionHeader extends StatelessWidget {
  const _ChangelogVersionHeader({required this.title, required this.version});

  final String title;
  final String version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.secondaryContainer,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.article_outlined, color: colors.onSecondaryContainer),
            const Gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                  Text(
                    version,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChangelogLoadingCard extends StatelessWidget {
  const _ChangelogLoadingCard();

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: 104,
    child: Center(child: AppLoadingIndicator(contained: true)),
  );
}
