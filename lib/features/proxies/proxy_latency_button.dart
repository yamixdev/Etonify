import 'package:flutter/foundation.dart';
import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';

class ManualServerPing extends StatelessWidget {
  const ManualServerPing({
    super.key,
    required this.name,
    required this.state,
    required this.fallback,
    required this.onTest,
  });

  final String name;
  final ValueListenable<ProxyRuntimeVisualState?> state;
  final ProxyRuntimeVisualState fallback;
  final VoidCallback? onTest;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<ProxyRuntimeVisualState?>(
        valueListenable: state,
        builder: (context, value, _) {
          final l10n = AppLocalizations.of(context);
          final current = value ?? fallback;
          final delay = current.latency;
          final label = current.latencyChecking
              ? l10n.checkingLatencyShort
              : current.latencyUnavailable ||
                    current.latencyError?.isNotEmpty == true
              ? l10n.proxyUnavailable
              : delay == null || delay <= 0
              ? l10n.proxyLatencyNoResult
              : '${current.latencyFresh ? '' : '≈ '}$delay ms';
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 100),
            child: ProxyLatencyButton(
              label: '${l10n.urlTestTitle} · $name',
              onPressed: current.latencyChecking ? null : onTest,
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        },
      );
}

/// A separate gesture target: scrolling cancels the tap recognizer, and taps
/// never fall through to the surrounding server-selection row.
class ProxyLatencyButton extends StatelessWidget {
  const ProxyLatencyButton({
    super.key,
    required this.label,
    required this.child,
    this.onPressed,
  });
  final String label;
  final Widget child;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => GestureDetector(
    excludeFromSemantics: true,
    onTap: () {},
    child: Tooltip(
      message: label,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(72, 48),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: Colors.transparent,
          side: BorderSide.none,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: Semantics(label: label, child: child),
      ),
    ),
  );
}

@Preview(name: 'Latency action', size: Size(160, 80))
Widget proxyLatencyButtonPreview() => MaterialApp(
  home: Scaffold(
    body: Center(
      child: ProxyLatencyButton(
        label: 'Test latency',
        onPressed: () {},
        child: const Text('145 ms'),
      ),
    ),
  ),
);
