import 'dart:async';

import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/singbox/singbox_api.g.dart' as pigeon;

class RuntimeStateEvent {
  const RuntimeStateEvent({
    required this.running,
    this.error,
    this.raw = const <String, dynamic>{},
  });

  final bool running;
  final String? error;
  final Map<String, dynamic> raw;

  bool get hasError => error != null && error!.isNotEmpty;

  /// Native clears `mode` on stop, so the stopped runtime's generation is the
  /// only reliable way to distinguish a probe stop from a VPN disconnect.
  bool isStoppedProbeRuntime(int probeGeneration) =>
      !running &&
      probeGeneration > 0 &&
      (raw['runtimeGeneration'] as num?)?.toInt() == probeGeneration;
}

class RuntimeGroupsEvent {
  const RuntimeGroupsEvent({
    required this.groups,
    required this.runtimeGeneration,
    this.networkGeneration = 0,
    this.incremental = false,
  });

  final List<dynamic> groups;
  final int runtimeGeneration;
  final int networkGeneration;
  final bool incremental;
}

class RuntimeUrlTestResult {
  const RuntimeUrlTestResult({
    required this.tag,
    required this.measuredAtMillis,
    required this.delay,
    required this.status,
    required this.error,
    required this.errorCode,
    required this.revision,
    required this.networkGeneration,
    required this.sessionId,
    this.logicalSessionId = '',
    this.physicalNetworkEpoch = 0,
  });

  final String tag;
  final int measuredAtMillis;
  final int delay;
  final String status;
  final String error;
  final String errorCode;
  final int revision;
  final int networkGeneration;
  final int sessionId;
  final String logicalSessionId;
  final int physicalNetworkEpoch;
}

class RuntimeUrlTestSession {
  const RuntimeUrlTestSession({
    required this.sessionId,
    required this.groupTag,
    required this.targetTag,
    required this.mode,
    required this.state,
    required this.terminalReason,
    required this.total,
    required this.completed,
    required this.available,
    required this.unavailable,
    required this.networkGeneration,
    this.logicalSessionId = '',
    this.physicalNetworkEpoch = 0,
  });

  final int sessionId;
  final String groupTag;
  final String targetTag;
  final String mode;
  final String state;
  final String terminalReason;
  final int total;
  final int completed;
  final int available;
  final int unavailable;
  final int networkGeneration;
  final String logicalSessionId;
  final int physicalNetworkEpoch;

  bool get terminal => state == 'completed' || state == 'cancelled';
}

class RuntimeUrlTestEvent {
  const RuntimeUrlTestEvent({
    required this.runtimeGeneration,
    this.result,
    this.session,
  });

  final int runtimeGeneration;
  final RuntimeUrlTestResult? result;
  final RuntimeUrlTestSession? session;
}

/// Holds results delivered before the core's authoritative `running` event.
/// An older session may still have events in the platform channel when the
/// next check starts, so only replay the matching session's results.
class PendingRuntimeUrlTestResults {
  final Map<int, Map<String, RuntimeUrlTestResult>> _bySession = {};

  void remember(RuntimeUrlTestResult result) {
    if (result.sessionId <= 0 || result.revision <= 0) return;
    final results = _bySession.putIfAbsent(result.sessionId, () => {});
    final previous = results[result.tag];
    if (previous == null || result.revision > previous.revision) {
      results[result.tag] = result;
    }
  }

  List<RuntimeUrlTestResult> takeForSession(int sessionId) {
    final results = _bySession[sessionId]?.values.toList() ?? [];
    _bySession.clear();
    results.sort((a, b) => a.revision.compareTo(b.revision));
    return results;
  }

  void clear() => _bySession.clear();
}

typedef RuntimeStateHandler = void Function(RuntimeStateEvent event);

/// A full snapshot replaces its predecessor; never queue thousands of rows
/// for every event received while the active profile is still hydrating.
class PendingRuntimeGroups {
  RuntimeGroupsEvent? _latest;
  Map<Object, Map<Object?, Object?>>? _pendingItems;
  bool _incrementalBase = false;

  void remember(RuntimeGroupsEvent event) {
    if (event.runtimeGeneration <= 0) return;
    final latest = _latest;
    if (latest != null) {
      if (event.runtimeGeneration < latest.runtimeGeneration) return;
      if (event.runtimeGeneration == latest.runtimeGeneration &&
          event.networkGeneration > 0 &&
          latest.networkGeneration > event.networkGeneration) {
        return;
      }
      if (event.incremental &&
          event.runtimeGeneration == latest.runtimeGeneration &&
          event.networkGeneration == latest.networkGeneration) {
        if (_pendingItems == null) {
          _pendingItems = {};
          _incrementalBase = latest.incremental;
          _rememberMeasurements(latest);
        }
        _rememberMeasurements(event);
      } else {
        _pendingItems = null;
      }
    }
    _latest = event;
  }

  void _rememberMeasurements(RuntimeGroupsEvent event) {
    final items = _pendingItems!;
    for (final group in event.groups.whereType<Map<Object?, Object?>>()) {
      final groupItems = group['items'];
      if (groupItems is! List<Object?>) continue;
      for (final item in groupItems.whereType<Map<Object?, Object?>>()) {
        final tag = item['tag'];
        if (tag == null) continue;
        final previousTime = items[tag]?['time'] as num? ?? 0;
        final time = item['time'] as num? ?? 0;
        // A group can switch to a leaf with no result and clear its alias
        // without a measurement timestamp. Keep that update in stream order.
        if (time >= previousTime ||
            (time <= 0 && item['status'] == 'cleared')) {
          items[tag] = item;
        }
      }
    }
  }

  RuntimeGroupsEvent? take(int generation, {int networkGeneration = 0}) {
    final latest = _latest;
    if (latest == null) return null;
    if (latest.runtimeGeneration != generation) {
      clear();
      return null;
    }
    if (networkGeneration > 0 &&
        latest.networkGeneration > 0 &&
        latest.networkGeneration != networkGeneration) {
      if (latest.networkGeneration > networkGeneration) {
        // The native snapshot arrived before its matching network event.
        // Retain it until Dart observes that generation.
        return null;
      }
      // A snapshot from the previous interface must never restore stale
      // latency or selection state after a Wi-Fi/cellular handover.
      clear();
      return null;
    }
    final items = _pendingItems;
    clear();
    if (items == null || latest.groups.isEmpty) return latest;
    return RuntimeGroupsEvent(
      groups: [
        for (var index = 0; index < latest.groups.length; index++)
          if (latest.groups[index] case final Map<Object?, Object?> group)
            {
              ...group,
              'items': index == 0 ? items.values.toList() : const <Object>[],
            },
      ],
      runtimeGeneration: latest.runtimeGeneration,
      networkGeneration: latest.networkGeneration,
      incremental: _incrementalBase,
    );
  }

  void clear() {
    _latest = null;
    _pendingItems = null;
  }
}

typedef RuntimeRawEventHandler = void Function(Map<String, dynamic> event);
typedef RuntimeGroupsHandler = void Function(RuntimeGroupsEvent event);
typedef RuntimeUrlTestHandler = void Function(RuntimeUrlTestEvent event);
typedef RuntimeLogFilter = bool Function(String level);
typedef RuntimeLogIssueHandler = void Function(String reason, String message);

class RuntimeEventController {
  RuntimeEventController({
    required Stream<Map<String, dynamic>> events,
    required RuntimeStateHandler onState,
    required RuntimeRawEventHandler onStatus,
    required RuntimeRawEventHandler onNetwork,
    required RuntimeGroupsHandler onGroups,
    RuntimeUrlTestHandler? onUrlTest,
    required RuntimeLogFilter shouldRecordLog,
    RuntimeLogIssueHandler? onRuntimeLogIssue,
    int Function()? getRuntimeGeneration,
    DateTime Function()? now,
  }) : _events = events,
       _onState = onState,
       _onStatus = onStatus,
       _onNetwork = onNetwork,
       _onGroups = onGroups,
       _onUrlTest = onUrlTest,
       _shouldRecordLog = shouldRecordLog,
       _onRuntimeLogIssue = onRuntimeLogIssue,
       _getRuntimeGeneration = getRuntimeGeneration,
       _now = now ?? DateTime.now;

  static final RegExp _interfaceDialFailurePattern = RegExp(
    r'\bdial\s+(?:ccmni|wlan|rmnet|swlan|eth|usb|ap)\w*\s*\(\d+\).*?\b(?:network is unreachable|no route to host)\b',
    caseSensitive: false,
  );

  final Stream<Map<String, dynamic>> _events;
  final RuntimeStateHandler _onState;
  final RuntimeRawEventHandler _onStatus;
  final RuntimeRawEventHandler _onNetwork;
  final RuntimeGroupsHandler _onGroups;
  final RuntimeUrlTestHandler? _onUrlTest;
  final RuntimeLogFilter _shouldRecordLog;
  final RuntimeLogIssueHandler? _onRuntimeLogIssue;
  final int Function()? _getRuntimeGeneration;
  final DateTime Function() _now;

  StreamSubscription<Map<String, dynamic>>? _subscription;

  void start() {
    _subscription?.cancel();
    _subscription = _events.listen(dispatch);
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  void dispatch(Map<String, dynamic> event) {
    final type = event['type'] as String? ?? '';
    switch (type) {
      case pigeon.runtimeEventState:
        _onState(
          RuntimeStateEvent(
            running: event['running'] == true,
            error: event['error']?.toString(),
            raw: event,
          ),
        );
        break;
      case pigeon.runtimeEventStatus:
        _onStatus(event);
        break;
      case pigeon.runtimeEventNetwork:
        _onNetwork(event);
        break;
      case pigeon.runtimeEventGroups:
        _onGroups(
          RuntimeGroupsEvent(
            groups: (event['groups'] as List?) ?? const [],
            runtimeGeneration:
                (event['runtimeGeneration'] as num?)?.toInt() ?? 0,
            networkGeneration:
                (event['networkGeneration'] as num?)?.toInt() ?? 0,
            incremental: event['incremental'] == true,
          ),
        );
        break;
      case pigeon.runtimeEventUrlTest:
        _dispatchUrlTest(event);
        break;
      case pigeon.runtimeEventNativeLog:
        _recordNativeLog(event);
        break;
      case pigeon.runtimeEventLogs:
        _recordLogBatch(event);
        break;
      case pigeon.runtimeEventLogLevel:
        break;
      default:
        break;
    }
  }

  void _dispatchUrlTest(Map<String, dynamic> event) {
    final resultMap = event['result'];
    final sessionMap = event['session'];
    RuntimeUrlTestResult? result;
    RuntimeUrlTestSession? session;
    if (resultMap is Map) {
      result = RuntimeUrlTestResult(
        tag: resultMap['tag']?.toString() ?? '',
        measuredAtMillis: (resultMap['measuredAtMillis'] as num?)?.toInt() ?? 0,
        delay: (resultMap['delay'] as num?)?.toInt() ?? 0,
        status: resultMap['status']?.toString() ?? '',
        error: resultMap['error']?.toString() ?? '',
        errorCode: resultMap['errorCode']?.toString() ?? '',
        revision: (resultMap['revision'] as num?)?.toInt() ?? 0,
        networkGeneration:
            (resultMap['networkGeneration'] as num?)?.toInt() ?? 0,
        sessionId: (resultMap['sessionId'] as num?)?.toInt() ?? 0,
        logicalSessionId: resultMap['logicalSessionId']?.toString() ?? '',
        physicalNetworkEpoch:
            (resultMap['physicalNetworkEpoch'] as num?)?.toInt() ?? 0,
      );
    }
    if (sessionMap is Map) {
      session = RuntimeUrlTestSession(
        sessionId: (sessionMap['sessionId'] as num?)?.toInt() ?? 0,
        groupTag: sessionMap['groupTag']?.toString() ?? '',
        targetTag: sessionMap['targetTag']?.toString() ?? '',
        mode: sessionMap['mode']?.toString() ?? '',
        state: sessionMap['state']?.toString() ?? '',
        terminalReason: sessionMap['terminalReason']?.toString() ?? '',
        total: (sessionMap['total'] as num?)?.toInt() ?? 0,
        completed: (sessionMap['completed'] as num?)?.toInt() ?? 0,
        available: (sessionMap['available'] as num?)?.toInt() ?? 0,
        unavailable: (sessionMap['unavailable'] as num?)?.toInt() ?? 0,
        networkGeneration:
            (sessionMap['networkGeneration'] as num?)?.toInt() ?? 0,
        logicalSessionId: sessionMap['logicalSessionId']?.toString() ?? '',
        physicalNetworkEpoch:
            (sessionMap['physicalNetworkEpoch'] as num?)?.toInt() ?? 0,
      );
    }
    if (result == null && session == null) return;
    _onUrlTest?.call(
      RuntimeUrlTestEvent(
        runtimeGeneration: (event['runtimeGeneration'] as num?)?.toInt() ?? 0,
        result: result,
        session: session,
      ),
    );
  }

  void _recordNativeLog(Map<String, dynamic> event) {
    final level = (event['level']?.toString() ?? 'info').toLowerCase();
    final message = event['message']?.toString() ?? '';
    if (message.isEmpty) {
      return;
    }
    _emitRuntimeLogIssueIfNeeded(message);
    final normalizedLevel = _normalizeNativeLevel(level);
    final effectiveLevel = AppLogStore.inferLevel(message) ?? normalizedLevel;
    if (!_shouldRecordLog(effectiveLevel)) {
      return;
    }
    AppLogStore.ingest(
      'sing-box',
      message,
      fallbackLevel: effectiveLevel,
      trustFallbackLevel: true,
    );
  }

  void _recordLogBatch(Map<String, dynamic> event) {
    final logs = (event['logs'] as List?) ?? const [];
    final historicalReplay = event['historicalReplay'] == true;
    final generation = (event['runtimeGeneration'] as num?)?.toInt();
    final currentGeneration = _getRuntimeGeneration?.call();
    final staleRuntime =
        event['staleRuntime'] == true ||
        (generation != null &&
            currentGeneration != null &&
            generation != currentGeneration);
    final batch = <AppLogEntry>[];
    for (final entry in logs) {
      if (entry is! Map) {
        continue;
      }
      final map = Map<String, dynamic>.from(entry);
      final level = (map['level'] as num?)?.toInt();
      final message = map['message']?.toString() ?? '';
      if (message.isEmpty) {
        continue;
      }
      // Initial native replay is useful to the journal but cannot describe a
      // current interface fault. Unmarked/live batches still drive recovery.
      if (!historicalReplay && !staleRuntime) {
        _emitRuntimeLogIssueIfNeeded(message);
      }
      final effectiveLevel =
          _batchLogLevel(level) ?? AppLogStore.inferLevel(message) ?? 'info';
      if (!_shouldRecordLog(effectiveLevel)) {
        continue;
      }
      batch.add(
        AppLogEntry(
          timestamp: _now(),
          level: effectiveLevel,
          title: 'sing-box',
          message: AppLogStore.normalizeMessage(message),
        ),
      );
    }
    AppLogStore.appendBatch(batch);
  }

  void _emitRuntimeLogIssueIfNeeded(String message) {
    final reason = _runtimeLogIssueReason(message);
    if (reason == null) {
      return;
    }
    _onRuntimeLogIssue?.call(reason, message);
  }

  String? _runtimeLogIssueReason(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('no available network interface')) {
      return 'core_no_available_interface';
    }
    if (lower.contains('no usable network interface') ||
        lower.contains('error=no_interface')) {
      return 'core_no_usable_interface';
    }
    if (_interfaceDialFailurePattern.hasMatch(message)) {
      return 'core_interface_dial_failure';
    }
    return null;
  }

  String _normalizeNativeLevel(String level) {
    return switch (level) {
      'warn' => 'warning',
      _ => level,
    };
  }

  String? _batchLogLevel(int? level) {
    // libbox forwards the core's wire enum, ordered from panic to trace.
    return switch (level) {
      0 => 'panic',
      1 => 'fatal',
      2 => 'error',
      3 => 'warning',
      4 => 'info',
      5 => 'debug',
      6 => 'trace',
      _ => null,
    };
  }
}
