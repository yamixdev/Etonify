import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/providers/vpn_runtime_state_provider.dart';
import 'package:meow_client/core/widgets/app_notice.dart';
import 'package:meow_client/data/network/speed_test_service.dart';
import 'package:meow_client/features/settings/settings_ui.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/models/server_connection_info.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';

class SettingsSpeedTestPage extends ConsumerStatefulWidget {
  const SettingsSpeedTestPage({
    super.key,
    required this.connection,
    this.service = const SpeedTestService(),
  });

  final ValueListenable<ServerConnectionInfo> connection;
  final SpeedTestService service;

  @override
  ConsumerState<SettingsSpeedTestPage> createState() => _SpeedTestPageState();
}

class _SpeedTestPageState extends ConsumerState<SettingsSpeedTestPage> {
  StreamSubscription<SpeedTestSample>? _subscription;
  SpeedTestSample? _sample;
  String? _resultProxyName;
  ServerConnectionInfo? _testConnection;
  List<SpeedTestRecord> _history = [];
  var _historyBusy = true;
  var _failed = false;
  var _interrupted = false;
  late final AppLifecycleListener _lifecycle;

  bool get _running => _testConnection != null;

  @override
  void initState() {
    super.initState();
    widget.connection.addListener(_connectionChanged);
    _lifecycle = AppLifecycleListener(onPause: _interrupt, onHide: _interrupt);
    unawaited(_loadHistory());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.connection.removeListener(_connectionChanged);
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final records = await widget.service.loadHistory();
      if (mounted) setState(() => _history = records);
    } catch (_) {
      if (mounted) _showHistoryError();
    } finally {
      if (mounted) setState(() => _historyBusy = false);
    }
  }

  void _start() {
    final connection = widget.connection.value;
    if (_running || _historyBusy || !connection.connected) return;
    setState(() {
      _testConnection = connection;
      _sample = null;
      _resultProxyName = null;
      _failed = false;
      _interrupted = false;
    });
    _subscription = widget.service.measure().listen(
      (sample) {
        if (!_running) return;
        if (sample.phase == SpeedTestPhase.done) {
          if (!sample.complete) {
            _finish(failed: true);
            return;
          }
          final record = SpeedTestRecord(
            DateTime.now(),
            connection.name,
            sample,
          );
          _finish(result: sample);
          unawaited(_saveHistory([record, ..._history].take(50).toList()));
        } else {
          setState(() => _sample = sample);
        }
      },
      onError: (Object error) {
        if (error is PlatformException &&
            error.code == 'speed_test_cancelled') {
          _interrupt();
        } else {
          _finish(failed: true);
        }
      },
      onDone: () => _finish(failed: true),
    );
  }

  void _finish({
    SpeedTestSample? result,
    bool failed = false,
    bool interrupted = false,
  }) {
    if (!mounted || !_running) return;
    final subscription = _subscription;
    _subscription = null;
    setState(() {
      _resultProxyName = result == null ? null : _testConnection?.name;
      _testConnection = null;
      _sample = result;
      _failed = failed;
      _interrupted = interrupted;
    });
    unawaited(subscription?.cancel());
  }

  void _connectionChanged() {
    final startingConnection = _testConnection;
    if (startingConnection == null) return;
    final current = widget.connection.value;
    if (!current.connected || startingConnection.key != current.key) {
      _interrupt();
    }
  }

  void _interrupt() => _finish(interrupted: true);

  void _showHistoryError() => AppNotice.show(
    context,
    AppLocalizations.of(context).speedTestHistoryError,
    tone: AppNoticeTone.error,
  );

  Future<void> _saveHistory(List<SpeedTestRecord> records) async {
    setState(() => _historyBusy = true);
    try {
      await widget.service.saveHistory(records);
      if (mounted) setState(() => _history = records);
    } catch (_) {
      if (mounted) _showHistoryError();
    } finally {
      if (mounted) setState(() => _historyBusy = false);
    }
  }

  Future<void> _clearHistory() async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.speedTestClearHistory),
        content: Text(l10n.speedTestClearHistoryMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.speedTestClear),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true && !_running && !_historyBusy) {
      await _saveHistory([]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final connected = ref.watch(
      vpnRuntimeStateProvider.select((state) => state.connected),
    );
    ref.listen(vpnRuntimeStateProvider, (previous, next) {
      if (!next.connected ||
          previous?.networkGeneration != next.networkGeneration) {
        _interrupt();
      }
    });
    final sample = _sample;
    final format = NumberFormat.decimalPatternDigits(
      locale: l10n.localeName,
      decimalDigits: 1,
    );
    String speed(int? value) =>
        value == null ? '—' : format.format(value / 1e6);
    String ping(int? value) => value?.toString() ?? '—';
    final status = switch (sample?.phase) {
      SpeedTestPhase.latency => l10n.speedTestMeasuringLatency,
      SpeedTestPhase.download => l10n.speedTestDownload,
      SpeedTestPhase.upload => l10n.speedTestUpload,
      SpeedTestPhase.done => l10n.speedTestDownload,
      null => _running ? l10n.speedTestPreparing : l10n.speedTestReady,
    };
    final value = switch (sample?.phase) {
      SpeedTestPhase.latency => ping(sample?.ping),
      SpeedTestPhase.upload => speed(sample?.upload),
      SpeedTestPhase.download || SpeedTestPhase.done => speed(sample?.download),
      null => '—',
    };
    final unit = sample?.phase == SpeedTestPhase.latency
        ? l10n.speedTestMs
        : l10n.speedTestMbps;
    final notice = _failed
        ? l10n.speedTestFailed
        : _interrupted
        ? l10n.speedTestInterrupted
        : !connected
        ? l10n.speedTestConnectVpn
        : null;

    return ProgressiveBlurScaffold(
      appBar: AppBar(
        title: Text(l10n.speedTestTitle),
        actions: [
          if (_history.isNotEmpty && !_running)
            IconButton(
              onPressed: _historyBusy ? null : _clearHistory,
              tooltip: l10n.speedTestClearHistory,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          progressiveHeaderTopPadding(context, 16),
          16,
          appBottomSafePadding(context, 24),
        ),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(32),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<ServerConnectionInfo>(
                  valueListenable: widget.connection,
                  builder: (context, connection, _) {
                    final name =
                        _resultProxyName ??
                        (connection.connected ? connection.name : '');
                    return Text(
                      name.isEmpty ? l10n.speedTestViaVpn : name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    );
                  },
                ),
                const SizedBox(height: 12),
                _SpeedGauge(
                  sample: sample,
                  running: _running,
                  status: status,
                  value: value,
                  unit: unit,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _running
                      ? () => _finish()
                      : connected && !_historyBusy
                      ? _start
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  icon: Icon(
                    _running ? Icons.stop_rounded : Icons.speed_rounded,
                  ),
                  label: Text(
                    _running
                        ? l10n.speedTestStop
                        : sample?.complete == true
                        ? l10n.speedTestAgain
                        : l10n.speedTestStart,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.speedTestDataUse,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final width = constraints.maxWidth;
              final columns = width >= 320 * scale
                  ? 3
                  : width >= 240 * scale
                  ? 2
                  : 1;
              final tileWidth = (width - (columns - 1) * 4) / columns;
              final metrics = [
                (
                  Icons.monitor_heart_outlined,
                  l10n.speedTestPing,
                  ping(sample?.ping),
                  l10n.speedTestMs,
                  SpeedTestPhase.latency,
                ),
                (
                  Icons.arrow_downward_rounded,
                  l10n.speedTestDownload,
                  speed(sample?.download),
                  l10n.speedTestMbps,
                  SpeedTestPhase.download,
                ),
                (
                  Icons.arrow_upward_rounded,
                  l10n.speedTestUpload,
                  speed(sample?.upload),
                  l10n.speedTestMbps,
                  SpeedTestPhase.upload,
                ),
              ];
              return Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final (icon, label, value, unit, phase) in metrics)
                    SizedBox(
                      width: tileWidth,
                      child: _MetricTile(
                        icon: icon,
                        label: label,
                        value: value,
                        unit: unit,
                        active: _running && sample?.phase == phase,
                      ),
                    ),
                ],
              );
            },
          ),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Text(
                notice,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: _failed ? colors.error : colors.onSurfaceVariant,
                ),
              ),
            ),
          if (_history.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
              child: Text(
                l10n.speedTestHistory,
                style: theme.textTheme.titleMedium,
              ),
            ),
            SettingsTileGroup(
              children: [
                for (final record in _history)
                  ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: Text(
                      record.proxyName.isEmpty
                          ? l10n.speedTestViaVpn
                          : record.proxyName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        DateFormat.yMMMd(
                          l10n.localeName,
                        ).add_jm().format(record.at.toLocal()),
                        '↓ ${speed(record.sample.download)}  ↑ ${speed(record.sample.upload)} ${l10n.speedTestMbps}',
                        '${l10n.speedTestPing} ${ping(record.sample.ping)} ${l10n.speedTestMs}',
                        if (record.sample.downloadRpm != null &&
                            record.sample.uploadRpm != null)
                          l10n.speedTestResponsiveness(
                            record.sample.downloadRpm!,
                            record.sample.uploadRpm!,
                          ),
                      ].join('\n'),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SpeedGauge extends StatelessWidget {
  const _SpeedGauge({
    required this.sample,
    required this.running,
    required this.status,
    required this.value,
    required this.unit,
  });

  final SpeedTestSample? sample;
  final bool running;
  final String status;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final uploading = sample?.phase == SpeedTestPhase.upload;
    final rate = uploading ? sample?.upload : sample?.download;
    final fraction = (math.log(1 + (rate ?? 0) / 1e6) / math.log(1001)).clamp(
      0.0,
      1.0,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 216),
        child: AspectRatio(
          aspectRatio: 1,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: ExcludeSemantics(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: fraction),
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    builder: (context, progress, _) =>
                        CircularProgressIndicator(
                          value: running && rate == null && !reduceMotion
                              ? null
                              : progress,
                          color: uploading ? colors.tertiary : colors.primary,
                          backgroundColor: colors.surfaceContainerHighest,
                          strokeWidth: 8,
                          strokeCap: StrokeCap.round,
                        ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge,
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          value,
                          style: theme.textTheme.displayMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Text(unit, maxLines: 1, style: theme.textTheme.labelMedium),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.active,
  });

  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = active ? colors.onSecondaryContainer : colors.onSurface;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: active ? colors.secondaryContainer : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: foreground),
            const SizedBox(height: 6),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(color: foreground),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              unit,
              style: theme.textTheme.labelSmall?.copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
  }
}
