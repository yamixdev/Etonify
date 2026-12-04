import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/features/legal/legal_consent_page.dart';
import 'package:meow_client/features/settings/settings_ui.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';

const _guideRelease = '0.5.0';

enum _GuideTopic {
  importProfile,
  xrayGroups,
  trafficRules,
  geoResources,
  network,
  checks,
  dns,
  backup,
}

class SettingsDocumentationPage extends StatelessWidget {
  const SettingsDocumentationPage({super.key}) : _topic = null;
  const SettingsDocumentationPage.importGuide({super.key})
    : _topic = _GuideTopic.importProfile;
  const SettingsDocumentationPage._article(this._topic);

  final _GuideTopic? _topic;

  void _openDocument(BuildContext context, {required bool privacy}) {
    final l10n = AppLocalizations.of(context);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LegalDocumentPage(
          title: privacy ? l10n.legalPrivacyTitle : l10n.legalTermsTitle,
          body: privacy ? l10n.legalPrivacyBody : l10n.legalTermsBody,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final topic = _topic;
    return ProgressiveBlurScaffold(
      appBar: AppBar(title: Text(l10n.documentationPageTitle)),
      body: topic == null
          ? _buildIndex(context, l10n)
          : _buildArticle(context, l10n, topic),
    );
  }

  Widget _buildIndex(BuildContext context, AppLocalizations l10n) {
    Widget topicTile(_GuideTopic topic) {
      final article = _articleFor(l10n, topic);
      return _GuideTile(
        icon: article.icon,
        title: article.title,
        subtitle: article.summary,
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => SettingsDocumentationPage._article(topic),
          ),
        ),
      );
    }

    return _GuideList(
      items: [
        () => topicTile(_GuideTopic.importProfile),
        () => _GuideHeading(l10n.documentationReleaseTitle(_guideRelease)),
        () => topicTile(_GuideTopic.xrayGroups),
        () => topicTile(_GuideTopic.trafficRules),
        () => topicTile(_GuideTopic.geoResources),
        () => _GuideHeading(l10n.documentationGroupConnection),
        () => topicTile(_GuideTopic.network),
        () => topicTile(_GuideTopic.checks),
        () => topicTile(_GuideTopic.dns),
        () => topicTile(_GuideTopic.backup),
        () => _GuideHeading(l10n.documentationGroupDocuments),
        () => _GuideTile(
          icon: Icons.description_outlined,
          title: l10n.legalTermsTitle,
          onTap: () => _openDocument(context, privacy: false),
        ),
        () => _GuideTile(
          icon: Icons.privacy_tip_outlined,
          title: l10n.legalPrivacyTitle,
          onTap: () => _openDocument(context, privacy: true),
        ),
      ],
    );
  }

  Widget _buildArticle(
    BuildContext context,
    AppLocalizations l10n,
    _GuideTopic topic,
  ) {
    final article = _articleFor(l10n, topic);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _GuideList(
      items: [
        () => Card.filled(
          color: colors.primaryContainer,
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(article.icon, color: colors.onPrimaryContainer),
                const Gap(12),
                Semantics(
                  header: true,
                  child: Text(
                    article.title,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
                if (article.versionNote case final note?) ...[
                  const Gap(6),
                  Text(
                    note,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (topic == _GuideTopic.importProfile) () => _ImportFlow(l10n: l10n),
        for (final (title, body) in article.sections)
          () => Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 4, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                const Gap(6),
                Text(body, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
      ],
    );
  }
}

class _GuideList extends StatelessWidget {
  const _GuideList({required this.items});
  final List<Widget Function()> items;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView.separated(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            appBottomSafePadding(context, 24),
          ),
          itemCount: items.length,
          separatorBuilder: (_, _) => const Gap(10),
          itemBuilder: (_, index) => items[index](),
        ),
      ),
    );
  }
}

class _GuideHeading extends StatelessWidget {
  const _GuideHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 14, 4, 0),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class _GuideTile extends StatelessWidget {
  const _GuideTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = this.subtitle;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              SettingsLeadingIcon(
                icon: icon,
                color: theme.colorScheme.primary,
                size: 36,
              ),
              const Gap(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    if (subtitle != null) ...[
                      const Gap(4),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Gap(8),
              const ExcludeSemantics(
                child: Icon(Icons.chevron_right_rounded, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportFlow extends StatelessWidget {
  const _ImportFlow({required this.l10n});
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final steps = [
      (Icons.link_rounded, l10n.documentationFlowInput),
      (Icons.folder_open_rounded, l10n.documentationFlowProfile),
      (Icons.dns_outlined, l10n.documentationFlowProxies),
    ];
    return Card.filled(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontal =
                constraints.maxWidth >=
                MediaQuery.textScalerOf(context).scale(350);
            Widget step(int index) {
              final (icon, label) = steps[index];
              final symbol = ExcludeSemantics(
                child: Icon(icon, size: 21, color: colors.primary),
              );
              final text = Text(
                label,
                style: theme.textTheme.labelLarge,
                textAlign: horizontal ? TextAlign.center : TextAlign.start,
              );
              return horizontal
                  ? Column(children: [symbol, const Gap(6), text])
                  : Row(
                      children: [
                        symbol,
                        const Gap(12),
                        Expanded(child: text),
                      ],
                    );
            }

            return Flex(
              direction: horizontal ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: horizontal
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < steps.length; index++) ...[
                  if (index > 0) ...[
                    if (horizontal)
                      const ExcludeSemantics(
                        child: Icon(Icons.chevron_right_rounded, size: 20),
                      )
                    else
                      const Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: 2,
                          top: 2,
                          bottom: 2,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: ExcludeSemantics(
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                  ],
                  if (horizontal) Expanded(child: step(index)) else step(index),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _GuideArticle {
  const _GuideArticle(
    this.icon,
    this.title,
    this.summary,
    this.sections, {
    this.versionNote,
  });
  final IconData icon;
  final String title;
  final String summary;
  final List<(String, String)> sections;
  final String? versionNote;
}

_GuideArticle _articleFor(AppLocalizations l, _GuideTopic topic) =>
    switch (topic) {
      _GuideTopic.importProfile => _GuideArticle(
        Icons.add_link_rounded,
        l.documentationImportTitle,
        l.documentationImportSummary,
        [
          (l.documentationImportLinkTitle, l.documentationImportLinkBody),
          (l.documentationImportFileTitle, l.documentationImportFileBody),
          (l.documentationImportAuthTitle, l.documentationImportAuthBody),
        ],
      ),
      _GuideTopic.xrayGroups => _GuideArticle(
        Icons.account_tree_rounded,
        l.documentationXrayTitle,
        l.documentationXraySummary,
        [
          (l.documentationXrayGroupsTitle, l.documentationXrayGroupsBody),
          (l.documentationXrayFallbackTitle, l.documentationXrayFallbackBody),
        ],
        versionNote: l.documentationUpdatedInVersion(_guideRelease),
      ),
      _GuideTopic.trafficRules => _GuideArticle(
        Icons.alt_route_rounded,
        l.documentationTrafficRulesTitle,
        l.documentationTrafficRulesSummary,
        [
          (
            l.documentationTrafficRulesEditTitle,
            l.documentationTrafficRulesEditBody,
          ),
          (
            l.documentationTrafficRulesCheckTitle,
            l.documentationTrafficRulesCheckBody,
          ),
        ],
        versionNote: l.documentationUpdatedInVersion(_guideRelease),
      ),
      _GuideTopic.geoResources => _GuideArticle(
        Icons.public_rounded,
        l.documentationRuleFilesTitle,
        l.documentationRuleFilesSummary,
        [
          (l.documentationRuleFilesUpdateTitle, l.documentationRuleFilesBody),
          (l.documentationAdBlockTitle, l.documentationAdBlockBody),
        ],
        versionNote: l.documentationUpdatedInVersion(_guideRelease),
      ),
      _GuideTopic.network => _GuideArticle(
        Icons.wifi_rounded,
        l.networkServersTitle,
        l.documentationNetworkSummary,
        [
          (l.documentationNetworkPickTitle, l.documentationNetworkPickBody),
          (l.documentationNetworkWifiTitle, l.documentationNetworkWifiBody),
        ],
        versionNote: l.documentationWifiSinceVersion('0.4.0'),
      ),
      _GuideTopic.checks => _GuideArticle(
        Icons.speed_rounded,
        l.documentationChecksTitle,
        l.documentationChecksSummary,
        [
          (l.documentationChecksResultTitle, l.documentationChecksResultBody),
          (l.documentationDiagnosticsTitle, l.documentationDiagnosticsBody),
        ],
      ),
      _GuideTopic.dns => _GuideArticle(
        Icons.dns_outlined,
        l.documentationDnsTitle,
        l.documentationDnsSummary,
        [
          (l.documentationRoutingTitle, l.documentationRoutingBody),
          (l.documentationFakeIpTitle, l.documentationFakeIpBody),
        ],
      ),
      _GuideTopic.backup => _GuideArticle(
        Icons.lock_outline_rounded,
        l.documentationBackupTitle,
        l.documentationBackupSummary,
        [
          (l.documentationBackupCopyTitle, l.documentationBackupBody),
          (l.documentationUpdatesTitle, l.documentationUpdatesBody),
        ],
      ),
    };
