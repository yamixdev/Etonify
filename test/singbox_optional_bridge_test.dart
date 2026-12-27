import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/singbox/singbox_api.g.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final runtime = SingboxRuntime.androidForTesting(
    SingboxHostApi(binaryMessenger: messenger),
  );
  BasicMessageChannel<Object?> channel(String method) =>
      BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.meow_client.SingboxHostApi.$method',
        SingboxHostApi.pigeonChannelCodec,
      );
  void reply(String method, List<Object?>? value) {
    final wire = channel(method);
    messenger.setMockDecodedMessageHandler<Object?>(wire, (_) async => value);
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(wire, null),
    );
  }

  test('optional Android UI calls tolerate an absent Pigeon handler', () async {
    reply('setQuickSettingsTileLabel', null);
    reply('setRuntimeUiForeground', null);
    reply('updateVpnNotificationPresentation', null);
    await runtime.setQuickSettingsTileLabel('server');
    await runtime.setRuntimeUiForeground(true);
    await runtime.updateVpnNotificationPresentation(
      detailed: true,
      trafficDisplayMode: 'speed',
      trafficRefreshSeconds: 1,
      title: 'server',
      groupTag: 'select',
      targetOutboundTag: 'server',
      priorityOutboundTag: '',
      excludeOutboundTag: '',
      url: 'https://example.test',
      timeoutMillis: 1000,
      concurrency: 1,
      deadlineMillis: 1000,
      connectedText: 'Connected',
      checkingText: 'Checking',
      unavailableText: 'Unavailable',
      totalLabel: 'Total',
      refreshLabel: 'Refresh',
      stopLabel: 'Stop',
    );
  });

  test('optional reads use safe unavailable fallbacks', () async {
    for (final method in [
      'getConfigPath',
      'lookupOutboundExternalInfo',
      'getPlatformDeviceInfo',
      'getCoreVersion',
      'getPerformanceSnapshot',
      'getRuntimeMeasurement',
      'getRuntimeMeasurementReport',
      'getHappCrypt5Support',
      'canInstallApks',
    ]) {
      reply(method, null);
    }
    expect(await runtime.getConfigPath(), isNull);
    expect(
      await runtime.lookupOutboundExternalInfo(outboundTag: 'server'),
      isEmpty,
    );
    expect(await runtime.getPlatformDeviceInfo(), isEmpty);
    expect(await runtime.getCoreVersion(), isNull);
    expect(await runtime.getPerformanceSnapshot(), isEmpty);
    expect(await runtime.getRuntimeMeasurement(), isEmpty);
    expect(await runtime.getRuntimeMeasurementReport(), isEmpty);
    expect((await runtime.getHappCrypt5Support())['supported'], isFalse);
    expect(await runtime.canInstallApks(), isFalse);
  });

  test(
    'optional calls still expose explicit native errors and malformed replies',
    () async {
      reply('setQuickSettingsTileLabel', ['write_failed', 'failure', null]);
      reply('getPerformanceSnapshot', [null]);
      await expectLater(
        runtime.setQuickSettingsTileLabel('server'),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'write_failed',
          ),
        ),
      );
      await expectLater(
        runtime.getPerformanceSnapshot(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'null-error'),
        ),
      );
    },
  );

  test(
    'a missing channel cannot pretend a required runtime or permission command succeeded',
    () async {
      for (final method in [
        'startPrepared',
        'stop',
        'status',
        'prepareVpn',
        'ensureNotificationPermission',
        'setRuntimeFlags',
        'getNetworkInterfaceState',
        'checkConfig',
      ]) {
        reply(method, null);
      }
      final missing = throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'channel-error'),
      );
      await expectLater(runtime.startPrepared(useVpn: true), missing);
      await expectLater(runtime.stop(), missing);
      await expectLater(runtime.status(), missing);
      await expectLater(runtime.prepareVpn(requiresVpn: true), missing);
      await expectLater(runtime.ensureNotificationPermission(), missing);
      await expectLater(
        runtime.setRuntimeFlags(memoryLimitEnabled: true),
        missing,
      );
      await expectLater(runtime.getNetworkInterfaceState(), missing);
      await expectLater(runtime.checkConfig('{}'), missing);
    },
  );
}
