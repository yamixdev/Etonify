import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/formatting.dart';
import 'package:meow_client/features/home/home_presentation.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/server_connection_info.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';
import 'package:meow_client/widgets/ip_refresh_dots.dart';

class ActiveProxyDelayIndicator extends StatelessWidget {
  const ActiveProxyDelayIndicator({
    super.key,
    required this.connected,
    required this.proxy,
    this.networkUnavailable = false,
    required this.onRefresh,
  });

  final bool connected;
  final AppProxySummary? proxy;
  final bool networkUnavailable;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final latency = proxy?.latency;
    final latencyFresh = proxy?.latencyFresh == true;
    final latencyChecking = proxy?.latencyChecking == true;
    final latencyUnavailable = proxy?.latencyUnavailable == true;
    final latencyUnknown = !latencyUnavailable && latency == null;
    final showCheckingIndicator = latencyChecking && !networkUnavailable;
    final hidden = !connected || proxy == null;
    final color = networkUnavailable
        ? theme.colorScheme.onSurfaceVariant
        : latencyChecking
        ? theme.colorScheme.primary
        : latencyUnavailable
        ? theme.colorScheme.onSurfaceVariant
        : !latencyFresh || latency == null
        ? theme.colorScheme.onSurfaceVariant
        : latency < 350
        ? theme.colorScheme.primary
        : latency < 900
        ? theme.colorScheme.tertiary
        : theme.colorScheme.error;
    final valueText = networkUnavailable
        ? '—'
        : latencyChecking
        ? l10n.checkingLatencyShort
        : latencyUnavailable
        ? '—'
        : latency != null
        ? '$latency'
        : '—';
    final icon = networkUnavailable
        ? Icons.wifi_off_rounded
        : latencyUnavailable
        ? FluentIcons.wifi_warning_24_regular
        : !latencyFresh || latencyUnknown
        ? FluentIcons.history_24_regular
        : FluentIcons.wifi_1_24_regular;
    final unitText =
        networkUnavailable ||
            latencyChecking ||
            latencyUnavailable ||
            latency == null
        ? ''
        : l10n.millisecondsUnit;
    final tooltip = latencyChecking
        ? l10n.checkingLatency
        : l10n.refreshLatency;

    final textStyle = theme.textTheme.titleMedium?.copyWith(color: color);
    final label = TextSpan(
      style: textStyle,
      children: [
        TextSpan(
          text: valueText,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        TextSpan(text: unitText),
      ],
    );
    final measure = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    double labelWidth(TextSpan text) {
      measure.text = text;
      measure.layout();
      return measure.width.ceilToDouble();
    }

    const iconSize = 24.0;
    const labelGap = 8.0;
    const horizontalPadding = 10.0;
    final hitWidth =
        iconSize +
        labelGap +
        2 * horizontalPadding +
        math.max(
          labelWidth(label),
          labelWidth(
            TextSpan(
              text: l10n.checkingLatencyShort,
              style: textStyle?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        );
    measure.dispose();

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final status = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: iconSize,
          child: Center(
            child: showCheckingIndicator && !hidden
                ? AppLoadingIndicator.compact(color: color)
                : Icon(icon, size: iconSize, color: color),
          ),
        ),
        const Gap(labelGap),
        Flexible(
          child: Text.rich(
            label,
            strutStyle: textStyle == null
                ? null
                : StrutStyle.fromTextStyle(textStyle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    final content = Tooltip(
      message: tooltip,
      child: Semantics(
        button: !hidden,
        label: tooltip,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            splashFactory: NoSplash.splashFactory,
            highlightColor: color.withValues(alpha: .08),
            onTap: hidden ? null : onRefresh,
            child: SizedBox(
              width: hitWidth,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: horizontalPadding,
                  ),
                  child: reduceMotion || hidden
                      ? status
                      : TweenAnimationBuilder<double>(
                          key: ValueKey((showCheckingIndicator, icon)),
                          tween: Tween(begin: .82, end: 1),
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeOutCubic,
                          builder: (context, opacity, child) =>
                              Opacity(opacity: opacity, child: child),
                          child: status,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return IgnorePointer(
      ignoring: hidden,
      child: ExcludeSemantics(
        excluding: hidden,
        child: AnimatedOpacity(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          opacity: hidden ? 0 : 1,
          child: Transform.translate(
            offset: const Offset(-2, 0),
            child: content,
          ),
        ),
      ),
    );
  }
}

class ActiveProxyFooter extends StatelessWidget {
  const ActiveProxyFooter({
    super.key,
    required this.connected,
    required this.proxy,
    required this.hideIp,
    required this.hapticEnabled,
    required this.speedBytesPerSecond,
    required this.trafficBytes,
    required this.unknownText,
    this.connectionInfo = const ServerConnectionInfo(),
    this.onRefreshIp,
  });

  final bool connected;
  final AppProxySummary proxy;
  final bool hideIp;
  final bool hapticEnabled;
  final double speedBytesPerSecond;
  final double trafficBytes;
  final String unknownText;
  final ServerConnectionInfo connectionInfo;
  final VoidCallback? onRefreshIp;

  String get _displayIp {
    if (!connected) return '—';
    final ip = proxy.ip;
    if (ip.isEmpty) return unknownText;
    return networkAddressText(ip, hidden: hideIp);
  }

  void _refreshIp() {
    if (!connected || onRefreshIp == null) return;
    if (hapticEnabled) {
      HapticFeedback.lightImpact();
    }
    onRefreshIp?.call();
  }

  Widget _ipDisplay(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    if (connected && proxy.ipChecking && proxy.ip.trim().isEmpty) {
      return IpRefreshDots(
        key: const ValueKey('ip-refresh-checking'),
        color: color,
      );
    }
    return Text(
      _displayIp,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(color: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = homeProxyTitle(
      proxy,
      AppLocalizations.of(context),
      connectionInfo,
    );
    final speedText = formatSpeed(connected ? speedBytesPerSecond : 0);
    final trafficText = formatBytes(connected ? trafficBytes : 0);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: IgnorePointer(
        ignoring: !connected,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          opacity: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 74),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CountryFlagBadge(countryCode: proxy.countryCode, size: 40),
                  const Gap(12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRect(
                          child: AnimatedSize(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.centerLeft,
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeOutCubic,
                              layoutBuilder: (currentChild, previousChildren) {
                                return Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    ...previousChildren,
                                    ?currentChild,
                                  ],
                                );
                              },
                              transitionBuilder: (child, animation) {
                                return FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, 0.12),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                );
                              },
                              child: Text(
                                title,
                                key: ValueKey(title),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const Gap(6),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: connected ? _refreshIp : null,
                          child: SizedBox(
                            height: 24,
                            width: double.infinity,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _ipDisplay(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Gap(12),
                  SizedBox(
                    width: 118,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _FooterStatLine(
                          icon: FluentIcons.arrow_download_20_regular,
                          text: speedText,
                        ),
                        const Gap(8),
                        _FooterStatLine(
                          icon: FluentIcons
                              .arrow_bidirectional_up_down_20_regular,
                          text: trafficText,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterStatLine extends StatelessWidget {
  const _FooterStatLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const Gap(6),
        Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
      ],
    );
  }
}
