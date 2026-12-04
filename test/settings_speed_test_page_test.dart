import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/providers/vpn_runtime_state_provider.dart';
import 'package:meow_client/app/runtime_connection_controller.dart';
import 'package:meow_client/core/platform/android_files_dir.dart';
import 'package:meow_client/data/network/speed_test_service.dart';
import 'package:meow_client/features/settings/settings_speed_test_page.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/models/server_connection_info.dart';

const _result = SpeedTestSample(
  phase: SpeedTestPhase.done,
  download: 30_000_000,
  upload: 10_000_000,
  ping: 38,
  downloadRpm: 120,
  uploadRpm: 100,
);

class _SpeedTestService extends SpeedTestService {
  late final events = StreamController<SpeedTestSample>.broadcast(
    onCancel: () => cancellations++,
  );
  int cancellations = 0;
  int starts = 0;
  List<SpeedTestRecord> records = [];

  Future<void> dispose() => events.close();

  @override
  Stream<SpeedTestSample> measure() {
    starts++;
    return events.stream;
  }

  @override
  Future<List<SpeedTestRecord>> loadHistory() async => records;

  @override
  Future<void> saveHistory(List<SpeedTestRecord> records) async {
    this.records = records;
  }
}

Future<ProviderContainer> _openPage(
  WidgetTester tester,
  _SpeedTestService service, {
  bool connected = true,
  double textScale = 1,
}) async {
  final container = ProviderContainer();
  final connection = ValueNotifier(
    ServerConnectionInfo(
      key: 'synthetic',
      name: 'Test proxy',
      connected: connected,
    ),
  );
  addTearDown(container.dispose);
  addTearDown(connection.dispose);
  addTearDown(service.dispose);
  if (connected) {
    container
        .read(vpnRuntimeStateProvider.notifier)
        .transitionTo(AppConnectionPhase.connected, retryScheduled: false);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: SettingsSpeedTestPage(connection: connection, service: service),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  test(
    'keeps a measured zero millisecond latency, but not a missing value',
    () {
      expect(SpeedTestSample.fromMap({'phase': 2, 'ping': 0}).ping, 0);
      expect(SpeedTestSample.fromMap({'phase': 0}).ping, isNull);
      expect(SpeedTestSample.fromMap({'phase': 2, 'ping': -1}).ping, isNull);
    },
  );

  testWidgets('keeps the start disabled with the VPN off', (tester) async {
    final service = _SpeedTestService();
    await _openPage(tester, service, connected: false);
    final start = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Start test'),
    );
    expect(start.onPressed, isNull);
    expect(find.text('Connect the VPN to start a speed test.'), findsOneWidget);
    expect(service.starts, 0);
  });

  testWidgets('records a completed measurement and clears history by request', (
    tester,
  ) async {
    final service = _SpeedTestService();
    await _openPage(tester, service);
    await tester.tap(find.text('Start test'));
    await tester.pump();
    expect(find.text('Stop test'), findsOneWidget);
    service.events.add(_result);
    await tester.pumpAndSettle();
    expect(service.starts, 1);
    expect(service.cancellations, 1);
    expect(service.records.single.sample.download, 30_000_000);
    expect(service.records.single.proxyName, 'Test proxy');
    expect(find.text('Test again'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear test history?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear history'));
    await tester.pumpAndSettle();
    expect(service.records, isEmpty);
  });

  testWidgets(
    'cancels on network change and fits large text on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = _SpeedTestService();
      final container = await _openPage(tester, service, textScale: 2);
      final start = find.text('Start test');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pump();
      container
          .read(vpnRuntimeStateProvider.notifier)
          .updateNetwork(generation: 2, usable: true);
      await tester.pumpAndSettle();
      expect(service.cancellations, 1);
      expect(service.records, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  test('bounds local history and can replace it with an empty list', () async {
    final dir = await Directory.systemTemp.createTemp('speed-history-');
    AndroidFilesDir.setMockPathForTesting(dir.path);
    addTearDown(() async {
      AndroidFilesDir.setMockPathForTesting(null);
      await dir.delete(recursive: true);
    });
    const service = SpeedTestService();
    expect(await service.loadHistory(), isEmpty);
    final first = service.saveHistory(
      List.generate(
        60,
        (index) =>
            SpeedTestRecord(DateTime.utc(2026, 12, 4), 'Proxy $index', _result),
      ),
    );
    final read = service.loadHistory();
    await first;
    expect(await read, hasLength(50));
    await service.saveHistory([]);
    expect(await service.loadHistory(), isEmpty);
  });
}
