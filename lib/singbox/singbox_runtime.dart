import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/singbox/singbox_api.g.dart' as pigeon;
import 'package:meow_client/platform/windows/desktop_runtime_client.dart';
import 'package:meow_client/platform/windows/desktop_preferences.dart';
import 'package:meow_client/platform/windows/windows_runtime_adapter.dart';
import 'package:meow_client/platform/windows/method_channel_desktop_transport.dart';

// BasicMessageChannel/Pigeon reports a missing handler differently from a
// MethodChannel. Only explicitly optional operations use this fallback; a
// missing required command must still be reported to its caller.
bool _isUnavailableHost(Object error) =>
    error is MissingPluginException ||
    (error is PlatformException && error.code == 'channel-error');

@visibleForTesting
List<Map<String, dynamic>> normalizePigeonMapListForTest(Object? value) {
  return SingboxRuntime.instance._normalizeMapList(value);
}

class RuntimeFlags {
  const RuntimeFlags({
    this.wakeLockEnabled = false,
    this.networkHeartbeatEnabled = true,
    this.networkHeartbeatIntervalSeconds = 180,
    this.memoryLimitEnabled = false,
    this.goMemoryLimitBytes = 0,
  });

  final bool wakeLockEnabled;
  final bool networkHeartbeatEnabled;
  final int networkHeartbeatIntervalSeconds;
  final bool memoryLimitEnabled;
  final int goMemoryLimitBytes;
}

class AppVersionInfo {
  const AppVersionInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
  });

  final String packageName;
  final String versionName;
  final int versionCode;

  String get displayVersion {
    final normalized = versionName.trim();
    return normalized.isEmpty ? '0.3.3' : normalized;
  }

  int get updateBuildNumber => normalizeSplitApkVersionCode(versionCode);

  static int normalizeSplitApkVersionCode(int value) {
    if (value <= 0) return 0;
    final abiSplitBuildNumber = value % 1000;
    if (value >= 1000 && abiSplitBuildNumber > 0) {
      return abiSplitBuildNumber;
    }
    return value;
  }
}

class NetworkInterfaceSnapshot {
  const NetworkInterfaceSnapshot({
    required this.available,
    required this.interfaceName,
    required this.interfaceIndex,
    required this.generation,
    required this.reason,
    required this.updatedAtMillis,
  });

  static const unavailable = NetworkInterfaceSnapshot(
    available: false,
    interfaceName: '',
    interfaceIndex: -1,
    generation: 0,
    reason: 'unavailable',
    updatedAtMillis: 0,
  );

  final bool available;
  final String interfaceName;
  final int interfaceIndex;
  final int generation;
  final String reason;
  final int updatedAtMillis;

  bool get usable =>
      available && interfaceName.trim().isNotEmpty && interfaceIndex >= 0;
}

class SingboxRuntime {
  SingboxRuntime._()
    : _windowsOverride = false,
      _androidHostOverride = null,
      _windows = WindowsRuntimeAdapter(
        client: Platform.isWindows
            ? DesktopRuntimeClient(transport: MethodChannelDesktopTransport())
            : DesktopRuntimeClient.unavailable(),
        modes: () => DesktopModePreferences.defaults,
      );

  SingboxRuntime.windows({
    required DesktopRuntimeClient client,
    required DesktopModePreferences Function() modes,
  }) : _windowsOverride = true,
       _androidHostOverride = null,
       _windows = WindowsRuntimeAdapter(client: client, modes: modes);

  // Exercise the real Android facade against a mock BinaryMessenger on the
  // Flutter test host, without requiring an Android device or a second API.
  @visibleForTesting
  SingboxRuntime.androidForTesting(pigeon.SingboxHostApi hostApi)
    : _windowsOverride = false,
      _androidHostOverride = hostApi,
      _windows = WindowsRuntimeAdapter(
        client: DesktopRuntimeClient.unavailable(),
        modes: () => DesktopModePreferences.defaults,
      );

  final bool _windowsOverride;
  final pigeon.SingboxHostApi? _androidHostOverride;
  WindowsRuntimeAdapter _windows;
  bool get _isWindows =>
      _androidHostOverride == null && (_windowsOverride || Platform.isWindows);
  bool get _isAndroid => _androidHostOverride != null || Platform.isAndroid;
  DesktopRuntimeClient get windowsClient => _windows.client;
  bool _eventsAccessed = false;
  void bindWindowsRuntime({
    required DesktopRuntimeClient client,
    required DesktopModePreferences Function() modes,
  }) {
    if (!identical(client, _windows.client)) {
      if (_eventsAccessed) {
        throw StateError(
          'Bind Windows transport before subscribing to runtime events',
        );
      }
      _windows = WindowsRuntimeAdapter(client: client, modes: modes);
    } else {
      _windows.bindModes(modes);
    }
  }

  Future<void> _windowsVoid(String method, Map<String, Object?> payload) async {
    await _windows.invoke(method, payload);
  }

  static final SingboxRuntime instance = SingboxRuntime._();

  static final pigeon.SingboxHostApi _defaultHostApi = pigeon.SingboxHostApi();
  pigeon.SingboxHostApi get _hostApi => _androidHostOverride ?? _defaultHostApi;
  static const EventChannel _events = EventChannel(
    'meow_client/singbox_events',
  );

  /// Shared legacy native source used by Android's production facade.
  /// Platform-specific consumers can select this source independently from
  /// the current host's Windows runtime routing.
  static Stream<Map<String, dynamic>> get androidEvents => _androidEvents;
  static final Stream<Map<String, dynamic>> _androidEvents = _events
      .receiveBroadcastStream()
      .map((event) => Map<String, dynamic>.from(event as Map));

  // EventChannel installs one binary-message handler per channel name. All
  // consumers must share this broadcast stream: a separate stream per getter
  // call replaces that handler, and cancelling it disconnects other consumers.
  Stream<Map<String, dynamic>> get events {
    _eventsAccessed = true;
    return _runtimeEvents;
  }

  late final Stream<Map<String, dynamic>> _runtimeEvents = _isWindows
      ? _windows.events
      : androidEvents;

  Map<String, dynamic> _normalizeMap(Object? value) {
    if (value is! Map) {
      return const {};
    }
    return <String, dynamic>{
      for (final entry in value.entries)
        if (entry.key != null) entry.key.toString(): entry.value,
    };
  }

  List<Map<String, dynamic>> _normalizeMapList(Object? value) {
    if (value is! Iterable) {
      return const <Map<String, dynamic>>[];
    }
    return value
        .whereType<Map<dynamic, dynamic>>()
        .map(_normalizeMap)
        .toList(growable: false);
  }

  Future<bool> prepareVpn({required bool requiresVpn}) async {
    if (_isWindows) {
      if (!_windows.modes.tunEnabled) return true;
      if (!(await _windows.client.snapshot()).capabilities.tun) {
        throw UnsupportedError('Windows runtime does not support tun');
      }
      return true;
    }
    if (!_isAndroid) {
      return !requiresVpn;
    }
    return _hostApi.prepareVpn(requiresVpn);
  }

  Future<bool> vpnPermissionGranted() async {
    if (_isWindows) {
      return !_windows.modes.tunEnabled ||
          (await _windows.client.snapshot()).capabilities.tun;
    }
    if (!_isAndroid) {
      return true;
    }
    final value = _normalizeMap(await _hostApi.vpnPermissionStatus());
    return value['granted'] == true;
  }

  Future<void> start({
    required String config,
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) {
    if (_isWindows) return _windowsVoid('start', {'config': config});
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.start(config, useVpn, expectedExternalStopRevision);
  }

  Future<void> startPrepared({
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) {
    if (_isWindows) return _windowsVoid('startPrepared', {});
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.startPrepared(useVpn, expectedExternalStopRevision);
  }

  Future<void> startProbe(String config) {
    if (_isWindows) return _windowsVoid('startProbe', {'config': config});
    if (!_isAndroid) return Future<void>.value();
    return _hostApi.startProbe(config);
  }

  Future<void> stopProbe() {
    if (_isWindows) return _windowsVoid('stopProbe', {});
    if (!_isAndroid) return Future<void>.value();
    return _hostApi.stopProbe();
  }

  Future<void> applyConfig({
    required String config,
    required bool useVpn,
    bool restartCore = false,
    int? expectedExternalStopRevision,
  }) {
    if (_isWindows) {
      return _windowsVoid('applyConfig', {
        'config': config,
        'restartCore': restartCore,
      });
    }
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.applyConfig(
      config,
      useVpn,
      restartCore,
      expectedExternalStopRevision,
    );
  }

  Future<void> applyPreparedConfig({
    required bool useVpn,
    bool restartCore = false,
    int? expectedExternalStopRevision,
  }) {
    if (_isWindows) {
      return _windowsVoid('applyPreparedConfig', {'restartCore': restartCore});
    }
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.applyPreparedConfig(
      useVpn,
      restartCore,
      expectedExternalStopRevision,
    );
  }

  Future<String?> getConfigPath() async {
    if (_isWindows) {
      return (await _windows.invoke('getConfigPath', {}))['path'] as String?;
    }
    if (!_isAndroid) {
      return null;
    }
    try {
      final value = await _hostApi.getConfigPath();
      final normalized = value.trim();
      return normalized.isEmpty ? null : normalized;
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return null;
    }
  }

  Future<RuntimeFlags> getRuntimeFlags() async {
    if (!_isAndroid) {
      return const RuntimeFlags();
    }
    try {
      final value = _normalizeMap(await _hostApi.getRuntimeFlags());
      return RuntimeFlags(
        wakeLockEnabled: value['wakeLockEnabled'] == true,
        networkHeartbeatEnabled: value['networkHeartbeatEnabled'] != false,
        networkHeartbeatIntervalSeconds:
            (value['networkHeartbeatIntervalSeconds'] as num?)?.toInt() ?? 180,
        memoryLimitEnabled: value['memoryLimitEnabled'] == true,
        goMemoryLimitBytes: (value['goMemoryLimitBytes'] as num?)?.toInt() ?? 0,
      );
    } on MissingPluginException {
      return const RuntimeFlags();
    }
  }

  Future<void> setRuntimeFlags({
    bool? wakeLockEnabled,
    bool? networkHeartbeatEnabled,
    int? networkHeartbeatIntervalSeconds,
    bool? memoryLimitEnabled,
  }) async {
    if (!_isAndroid) {
      return;
    }
    try {
      await _hostApi.setRuntimeFlags(
        pigeon.RuntimeFlagsMessage(
          wakeLockEnabled: wakeLockEnabled,
          networkHeartbeatEnabled: networkHeartbeatEnabled,
          networkHeartbeatIntervalSeconds: networkHeartbeatIntervalSeconds,
          memoryLimitEnabled: memoryLimitEnabled,
        ),
      );
    } on MissingPluginException {
      // Ignore on builds without the Android platform bridge.
    }
  }

  Future<void> reload() {
    if (_isWindows) return _windowsVoid('reload', {});
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.reload();
  }

  Future<void> setRuntimeUiForeground(bool foreground) async {
    if (!_isAndroid) {
      return;
    }
    try {
      await _hostApi.setRuntimeUiForeground(foreground);
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      // Keep non-Android and incomplete development hosts non-fatal.
    }
  }

  Future<bool> ensureNotificationPermission() async {
    if (!_isAndroid) {
      return true;
    }
    try {
      return await _hostApi.ensureNotificationPermission();
    } on MissingPluginException {
      return true;
    }
  }

  Future<void> updateVpnNotificationPresentation({
    required bool detailed,
    required String trafficDisplayMode,
    required int trafficRefreshSeconds,
    required String title,
    int? latencyMillis,
    required String groupTag,
    required String targetOutboundTag,
    required String priorityOutboundTag,
    required String excludeOutboundTag,
    required String url,
    required int timeoutMillis,
    required int concurrency,
    required int deadlineMillis,
    required String connectedText,
    required String checkingText,
    required String unavailableText,
    required String totalLabel,
    required String refreshLabel,
    required String stopLabel,
  }) async {
    if (!_isAndroid) {
      return;
    }
    final normalizedTrafficDisplayMode = switch (trafficDisplayMode) {
      pigeon.notificationTrafficModeTotal =>
        pigeon.notificationTrafficModeTotal,
      pigeon.notificationTrafficModeBoth => pigeon.notificationTrafficModeBoth,
      _ => pigeon.notificationTrafficModeSpeed,
    };
    try {
      await _hostApi.updateVpnNotificationPresentation(
        pigeon.VpnNotificationPresentationMessage(
          detailed: detailed,
          trafficDisplayMode: normalizedTrafficDisplayMode,
          trafficRefreshSeconds: trafficRefreshSeconds,
          title: title,
          latencyMillis: latencyMillis,
          groupTag: groupTag,
          targetOutboundTag: targetOutboundTag,
          priorityOutboundTag: priorityOutboundTag,
          excludeOutboundTag: excludeOutboundTag,
          url: url,
          timeoutMillis: timeoutMillis,
          concurrency: concurrency,
          deadlineMillis: deadlineMillis,
          connectedText: connectedText,
          checkingText: checkingText,
          unavailableText: unavailableText,
          totalLabel: totalLabel,
          refreshLabel: refreshLabel,
          stopLabel: stopLabel,
        ),
      );
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      // Keep non-Android and incomplete development hosts non-fatal.
    }
  }

  Future<void> stop({String reason = 'unspecified'}) {
    if (_isWindows) return _windowsVoid('stop', {'reason': reason});
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.stop(reason);
  }

  Future<void> selectOutbound({
    required String groupTag,
    required String outboundTag,
  }) {
    if (_isWindows) {
      return _windowsVoid('selectOutbound', {
        'groupTag': groupTag,
        'outboundTag': outboundTag,
      });
    }
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.selectOutbound(groupTag, outboundTag);
  }

  Future<void> setUrlTestExcludedOutbounds({
    required List<String> tags,
    required int runtimeGeneration,
  }) {
    if (!_isAndroid || _isWindows) {
      return Future.error(
        UnsupportedError('Live server exclusions require Android'),
      );
    }
    return _hostApi.setUrlTestExcludedOutbounds(tags, runtimeGeneration);
  }

  Future<void> urlTest({
    required String groupTag,
    String targetOutboundTag = '',
    String priorityOutboundTag = '',
    String excludeOutboundTag = '',
    String url = '',
    int timeoutMillis = 3000,
    int concurrency = 0,
    int deadlineMillis = 10000,
    bool force = true,
    String mode = 'background',
    List<String> includeOutboundTags = const <String>[],
    String logicalSessionId = '',
    int physicalNetworkEpoch = 0,
    int startupLeaseToken = 0,
  }) {
    if (_isWindows) {
      return _windowsVoid('urlTest', {
        'groupTag': groupTag,
        'targetOutboundTag': targetOutboundTag,
        'priorityOutboundTag': priorityOutboundTag,
        'excludeOutboundTag': excludeOutboundTag,
        'url': url,
        'timeoutMillis': timeoutMillis,
        'concurrency': concurrency,
        'deadlineMillis': deadlineMillis,
        'force': force,
        'mode': mode,
        'includeOutboundTags': includeOutboundTags,
        'logicalSessionId': logicalSessionId,
        'physicalNetworkEpoch': physicalNetworkEpoch,
        'startupLeaseToken': startupLeaseToken,
      });
    }
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.urlTest(
      pigeon.UrlTestRequestMessage(
        groupTag: groupTag,
        targetOutboundTag: targetOutboundTag,
        priorityOutboundTag: priorityOutboundTag,
        excludeOutboundTag: excludeOutboundTag,
        url: url,
        timeoutMillis: timeoutMillis,
        concurrency: concurrency,
        deadlineMillis: deadlineMillis,
        force: force,
        mode: mode,
        includeOutboundTags: includeOutboundTags,
        logicalSessionId: logicalSessionId,
        physicalNetworkEpoch: physicalNetworkEpoch,
        startupLeaseToken: startupLeaseToken,
      ),
    );
  }

  Future<void> cancelUrlTest({
    required String groupTag,
    String targetOutboundTag = '',
  }) {
    if (_isWindows) {
      return _windowsVoid('cancelUrlTest', {
        'groupTag': groupTag,
        'targetOutboundTag': targetOutboundTag,
      });
    }
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.cancelUrlTest(groupTag, targetOutboundTag);
  }

  Future<Map<String, dynamic>> prepareStartupUrlTest({
    required int runtimeGeneration,
    required List<String> coveredTags,
  }) async {
    if (_isWindows) {
      return _windows.invoke('prepareStartupUrlTest', {
        'runtimeGeneration': runtimeGeneration,
        'coveredTags': coveredTags,
      });
    }
    if (!_isAndroid) return const {};
    try {
      return _normalizeMap(
        await _hostApi.prepareStartupUrlTest(runtimeGeneration, coveredTags),
      );
    } on MissingPluginException {
      return const {};
    }
  }

  Future<Map<String, dynamic>> status() async {
    if (_isWindows) return _windows.invoke('status', {});
    if (!_isAndroid) {
      return const {};
    }
    try {
      return _normalizeMap(await _hostApi.status());
    } on MissingPluginException {
      return const {};
    }
  }

  Future<Map<String, dynamic>> querySelectedOutbounds() async {
    if (_isWindows) return const {};
    if (!_isAndroid) return const {};
    return _normalizeMap(await _hostApi.querySelectedOutbounds());
  }

  Future<Map<String, dynamic>> lookupOutboundExternalInfo({
    required String outboundTag,
  }) async {
    if (_isWindows) {
      return _windows.invoke('lookupOutboundExternalInfo', {
        'outboundTag': outboundTag.trim(),
      });
    }
    if (!_isAndroid) {
      return const {};
    }
    final normalizedTag = outboundTag.trim();
    if (normalizedTag.isEmpty) {
      return const {};
    }
    try {
      return _normalizeMap(
        await _hostApi.lookupOutboundExternalInfo(normalizedTag),
      );
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return const {};
    }
  }

  Future<Map<String, dynamic>> fetchUrlViaOutbound({
    required String outboundTag,
    required Uri uri,
    required Map<String, String> headers,
    required int maxBytes,
    required Duration timeout,
  }) async {
    if (_isWindows) {
      return _windows.invoke('fetchUrlViaOutbound', {
        'outboundTag': outboundTag.trim(),
        'url': uri.toString(),
        'headers': headers,
        'maxBytes': maxBytes,
        'timeoutMillis': timeout.inMilliseconds,
      });
    }
    if (!_isAndroid) {
      throw UnsupportedError(
        'Outbound HTTP fetch is only available on Android.',
      );
    }
    final normalizedTag = outboundTag.trim();
    final url = uri.toString().trim();
    if (normalizedTag.isEmpty || url.isEmpty) {
      return const <String, dynamic>{};
    }
    final raw = await _hostApi.fetchUrlViaOutbound(
      pigeon.OutboundFetchRequestMessage(
        outboundTag: normalizedTag,
        url: url,
        headers: headers.entries
            .map(
              (entry) =>
                  pigeon.HttpHeaderMessage(name: entry.key, value: entry.value),
            )
            .toList(growable: false),
        maxBytes: maxBytes,
        timeoutMillis: timeout.inMilliseconds,
      ),
    );
    return _normalizeMap(raw);
  }

  Future<NetworkInterfaceSnapshot> getNetworkInterfaceState() async {
    if (_isWindows) {
      final value = await _windows.invoke('getNetworkInterfaceState', {});
      return NetworkInterfaceSnapshot(
        available: value['available'] == true,
        interfaceName: value['interfaceName'] as String? ?? '',
        interfaceIndex: (value['interfaceIndex'] as num?)?.toInt() ?? -1,
        generation: (value['generation'] as num?)?.toInt() ?? 0,
        reason: value['reason'] as String? ?? 'unavailable',
        updatedAtMillis: (value['updatedAtMillis'] as num?)?.toInt() ?? 0,
      );
    }
    if (!_isAndroid) {
      return NetworkInterfaceSnapshot.unavailable;
    }
    try {
      final state = await _hostApi.getNetworkInterfaceState();
      return NetworkInterfaceSnapshot(
        available: state.available,
        interfaceName: state.interfaceName?.trim() ?? '',
        interfaceIndex: state.interfaceIndex,
        generation: state.generation,
        reason: state.reason?.trim() ?? 'host_api',
        updatedAtMillis: state.updatedAtMillis,
      );
    } on MissingPluginException {
      return NetworkInterfaceSnapshot.unavailable;
    }
  }

  Future<bool> hasAcceptedLogExportPrivacy() =>
      _hostApi.hasAcceptedLogExportPrivacy();

  Future<void> acceptLogExportPrivacy() => _hostApi.acceptLogExportPrivacy();

  Future<String?> exportLogs({
    required String content,
    required String suggestedName,
  }) => _hostApi.exportLogs(content, suggestedName);

  Future<bool> canInstallApks() async {
    if (!_isAndroid) {
      return false;
    }
    try {
      return await _hostApi.canInstallApks();
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return false;
    }
  }

  Future<void> openApkInstallSettings() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await _hostApi.openApkInstallSettings();
    } on MissingPluginException {
      // Ignore on non-Android bridge builds.
    }
  }

  Future<void> installDownloadedApk() async {
    if (!_isAndroid) {
      return;
    }
    // Native code deliberately selects the sole APK from private files/updates.
    // The package installer never receives a path controlled by Flutter.
    await _hostApi.installDownloadedApk();
  }

  Future<Map<String, dynamic>> inspectDownloadedApk(String path) async {
    if (!_isAndroid) {
      return const <String, dynamic>{'valid': true};
    }
    final normalizedPath = path.trim();
    if (normalizedPath.isEmpty) {
      throw ArgumentError.value(path, 'path', 'APK path is empty');
    }
    final inspection = await _hostApi.inspectDownloadedApk(normalizedPath);
    return <String, dynamic>{
      'valid': inspection.valid,
      'packageName': inspection.packageName,
      'installedPackageName': inspection.installedPackageName,
      'versionName': inspection.versionName,
      'versionCode': inspection.versionCode,
      'minSdk': inspection.minSdk,
      'targetSdk': inspection.targetSdk,
      'deviceSdk': inspection.deviceSdk,
      'signingCertificateSha256': inspection.signingCertificateSha256,
      'installedCertificateSha256': inspection.installedCertificateSha256,
    };
  }

  Future<Map<String, dynamic>> fetchUrlOnUnderlyingNetwork({
    required Uri uri,
    required Map<String, String> headers,
    required int maxBytes,
    required Duration timeout,
  }) async {
    if (!_isAndroid) {
      throw UnsupportedError(
        'Underlying-network HTTP is only available on Android.',
      );
    }
    final response = await _hostApi.fetchUrlOnUnderlyingNetwork(
      pigeon.UnderlyingNetworkFetchRequestMessage(
        url: uri.toString(),
        headers: headers.entries
            .map(
              (entry) =>
                  pigeon.HttpHeaderMessage(name: entry.key, value: entry.value),
            )
            .toList(growable: false),
        maxBytes: maxBytes,
        timeoutMillis: timeout.inMilliseconds,
      ),
    );
    return <String, dynamic>{
      'statusCode': response.statusCode,
      'body': response.body,
      'headers': <String, String>{
        for (final header in response.headers)
          if (header != null && header.name.trim().isNotEmpty)
            header.name.toLowerCase(): header.value,
      },
      'finalUrl': response.finalUrl,
      'network': response.network,
    };
  }

  Future<Map<String, dynamic>> downloadUrlOnUnderlyingNetwork({
    required Uri uri,
    required Map<String, String> headers,
    required String destinationPath,
    required int maxBytes,
    required Duration responseStartTimeout,
    required Duration idleTimeout,
  }) async {
    if (!_isAndroid) {
      throw UnsupportedError(
        'Underlying-network downloads are only available on Android.',
      );
    }
    final normalizedDestination = destinationPath.trim();
    if (normalizedDestination.isEmpty) {
      throw ArgumentError.value(
        destinationPath,
        'destinationPath',
        'Destination path is empty',
      );
    }
    final response = await _hostApi.downloadUrlOnUnderlyingNetwork(
      pigeon.UnderlyingNetworkDownloadRequestMessage(
        url: uri.toString(),
        headers: headers.entries
            .map(
              (entry) =>
                  pigeon.HttpHeaderMessage(name: entry.key, value: entry.value),
            )
            .toList(growable: false),
        destinationPath: normalizedDestination,
        maxBytes: maxBytes,
        responseStartTimeoutMillis: responseStartTimeout.inMilliseconds,
        idleTimeoutMillis: idleTimeout.inMilliseconds,
      ),
    );
    return <String, dynamic>{
      'statusCode': response.statusCode,
      'downloadedBytes': response.downloadedBytes,
      'headers': <String, String>{
        for (final header in response.headers)
          if (header != null && header.name.trim().isNotEmpty)
            header.name.toLowerCase(): header.value,
      },
      'finalUrl': response.finalUrl,
      'network': response.network,
    };
  }

  Future<void> cancelUnderlyingNetworkDownload(String destinationPath) =>
      _hostApi.cancelUnderlyingNetworkDownload(destinationPath);

  Future<List<String>> resolveHostOnUnderlyingNetwork({
    required String host,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!_isAndroid) {
      throw UnsupportedError(
        'Underlying-network DNS is only available on Android.',
      );
    }
    final normalizedHost = host.trim();
    if (normalizedHost.isEmpty) {
      throw ArgumentError.value(host, 'host', 'Host is empty');
    }
    final addresses = await _hostApi
        .resolveHostOnUnderlyingNetwork(normalizedHost)
        .timeout(timeout);
    return addresses
        .whereType<String>()
        .map((address) => address.trim())
        .where((address) => address.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  Future<String> getAndroidId() async {
    if (!_isAndroid) {
      return '';
    }
    try {
      return await _hostApi.getAndroidId();
    } on MissingPluginException {
      return '';
    }
  }

  Future<Map<String, dynamic>> getSubscriptionRequestDeviceInfo() async {
    if (!_isAndroid) {
      return const {};
    }
    try {
      return _normalizeMap(await _hostApi.getSubscriptionRequestDeviceInfo());
    } on MissingPluginException {
      return const {};
    }
  }

  Future<Map<String, dynamic>> getPlatformDeviceInfo() async {
    if (!_isAndroid) {
      return const {};
    }
    try {
      return _normalizeMap(await _hostApi.getPlatformDeviceInfo());
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return const {};
    }
  }

  Future<AppVersionInfo> getAppVersionInfo() async {
    if (!_isAndroid) {
      return const AppVersionInfo(
        packageName: '',
        versionName: '0.2.3',
        versionCode: 0,
      );
    }
    try {
      final value = _normalizeMap(await _hostApi.getAppVersionInfo());
      return AppVersionInfo(
        packageName: value['packageName']?.toString().trim() ?? '',
        versionName: value['versionName']?.toString().trim() ?? '',
        versionCode: int.tryParse(value['versionCode']?.toString() ?? '') ?? 0,
      );
    } on MissingPluginException {
      return const AppVersionInfo(
        packageName: '',
        versionName: '0.2.3',
        versionCode: 0,
      );
    }
  }

  Future<String?> getCoreVersion() async {
    if (_isWindows) return (await _windows.client.snapshot()).coreVersion;
    if (!_isAndroid) {
      return null;
    }
    try {
      final value = await _hostApi.getCoreVersion();
      final normalized = value.trim();
      return normalized.isEmpty ? null : normalized;
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return null;
    }
  }

  Future<LibboxCapabilities> getCoreCapabilities() async {
    if (_isWindows) {
      try {
        final value = await _windows.invoke('getCoreCapabilities', {});
        return LibboxCapabilities.parseStrict(jsonEncode(value));
      } on Object {
        return LibboxCapabilities.incompatible;
      }
    }
    if (!_isAndroid) {
      return LibboxCapabilities.bundledLegacy;
    }
    try {
      final value = await _hostApi.getCoreCapabilities().timeout(
        const Duration(seconds: 5),
      );
      return LibboxCapabilities.parseStrict(value);
    } on TimeoutException {
      return LibboxCapabilities.incompatible;
    } on MissingPluginException {
      return LibboxCapabilities.incompatible;
    } on PlatformException {
      return LibboxCapabilities.incompatible;
    }
  }

  Future<void> checkConfig(String config) {
    if (_isWindows) return _windowsVoid('checkConfig', {'config': config});
    if (!_isAndroid) {
      return Future<void>.value();
    }
    return _hostApi.checkConfig(config);
  }

  Future<Map<String, dynamic>> getPerformanceSnapshot() async {
    if (!_isAndroid) {
      return const {};
    }
    try {
      return _normalizeMap(await _hostApi.getPerformanceSnapshot());
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return const {};
    }
  }

  Future<void> startRuntimeMeasurement({required int durationSeconds}) async {
    if (!_isAndroid) return;
    final normalizedDuration = durationSeconds.clamp(15, 3600).toInt();
    try {
      await _hostApi.startRuntimeMeasurement(normalizedDuration);
    } on MissingPluginException {
      // The diagnostics panel is unavailable on older Android bridges.
    }
  }

  Future<void> stopRuntimeMeasurement() async {
    if (!_isAndroid) return;
    try {
      await _hostApi.stopRuntimeMeasurement();
    } on MissingPluginException {
      // The diagnostics panel is unavailable on older Android bridges.
    }
  }

  Future<Map<String, dynamic>> getRuntimeMeasurement() async {
    if (!_isAndroid) return const {};
    try {
      return _normalizeMap(await _hostApi.getRuntimeMeasurement());
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return const {};
    }
  }

  Future<String> getRuntimeMeasurementReport() async {
    if (!_isAndroid) return '';
    try {
      final value = await _hostApi.getRuntimeMeasurementReport();
      return value.trim();
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return '';
    }
  }

  Future<Map<String, dynamic>> getHappCrypt5Support() async {
    if (!_isAndroid) {
      return const {
        'supported': false,
        'detail': 'This platform is not supported.',
      };
    }
    try {
      return _normalizeMap(await _hostApi.getHappCrypt5Support());
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      return const {
        'supported': false,
        'detail': 'Android bridge is unavailable.',
      };
    }
  }

  Future<List<Map<String, dynamic>>> getInstalledApps() async {
    if (!_isAndroid) {
      return const <Map<String, dynamic>>[];
    }
    try {
      final apps = await _hostApi.getInstalledApps();
      return apps
          .whereType<pigeon.InstalledAppMessage>()
          .map(
            (app) => <String, dynamic>{
              'packageName': app.packageName,
              'label': app.label,
              'system': app.system,
              'launchable': app.launchable,
            },
          )
          .toList(growable: false);
    } on MissingPluginException {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<Uint8List?> getInstalledAppIcon(
    String packageName, {
    int sizePx = 48,
  }) async {
    if (!_isAndroid || packageName.trim().isEmpty) {
      return null;
    }
    try {
      return await _hostApi.getInstalledAppIcon(
        packageName.trim(),
        sizePx.clamp(24, 96).toInt(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> setQuickSettingsTileLabel(String? label) async {
    if (!_isAndroid) {
      return;
    }
    try {
      final normalizedLabel = label?.trim() ?? '';
      await _hostApi.setQuickSettingsTileLabel(normalizedLabel);
    } on Object catch (error) {
      if (!_isUnavailableHost(error)) rethrow;
      // Ignore on builds without the Android platform bridge.
    }
  }
}
