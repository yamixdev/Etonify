import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/app.dart';
import 'package:meow_client/app/app_root_shell.dart';
import 'package:meow_client/app/providers/vpn_runtime_state_provider.dart';
import 'package:meow_client/app/providers/app_dependency_providers.dart';
import 'package:meow_client/app/providers/app_settings_commands_provider.dart';
import 'package:meow_client/app/providers/app_settings_provider.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/platform/windows/desktop_preferences.dart';
import 'package:meow_client/platform/windows/desktop_runtime_client.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

// Substitute only the asynchronous native package enumeration. The real root,
// settings commands, memory-pressure observer and Riverpod container are used.
class _AppsRuntime extends SingboxRuntime {
  _AppsRuntime()
    : super.windows(
        client: DesktopRuntimeClient.unavailable(),
        modes: () => DesktopModePreferences.defaults,
      );

  final requests = <Completer<List<Map<String, dynamic>>>>[];

  @override
  Future<List<Map<String, dynamic>>> getInstalledApps() {
    final request = Completer<List<Map<String, dynamic>>>();
    requests.add(request);
    return request.future;
  }
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _AppsRuntime runtime,
) async {
  final container = ProviderContainer(
    overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
  );
  addTearDown(container.dispose);
  final store = MemoryAppSettingsStore();
  await store.saveState(
    (await store.loadState()).copyWith(
      onboardingCompleted: true,
      acceptedLegalVersion: '0.2.1',
      autoCheckNoticeAcknowledged: true,
    ),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MeowClient(store: store),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  for (final oldFails in [false, true]) {
    testWidgets(
      'outdated installed-app request (${oldFails ? 'error' : 'success'}) cannot clear its replacement',
      (tester) async {
        final runtime = _AppsRuntime();
        final container = await _mount(tester, runtime);
        final commands = container.read(appSettingsCommandsProvider);
        final first = commands.preloadInstalledApps();
        tester.binding.handleMemoryPressure();
        final second = commands.preloadInstalledApps();
        expect(runtime.requests, hasLength(2));
        if (oldFails) {
          final expected = expectLater(first, throwsStateError);
          runtime.requests[0].completeError(StateError('superseded'));
          await expected;
        } else {
          runtime.requests[0].complete([
            {'packageName': 'old'},
          ]);
          await first;
        }
        expect(container.read(installedAppsCacheProvider), isEmpty);
        final concurrent = commands.preloadInstalledApps();
        expect(runtime.requests, hasLength(2));
        final fresh = [
          {'packageName': 'fresh'},
        ];
        runtime.requests[1].complete(fresh);
        expect(await second, fresh);
        expect(await concurrent, fresh);
        expect(container.read(installedAppsCacheProvider), fresh);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'a pending package enumeration finishes safely after the app is unmounted',
    (tester) async {
      final runtime = _AppsRuntime();
      final container = await _mount(tester, runtime);
      final pending = container
          .read(appSettingsCommandsProvider)
          .preloadInstalledApps();
      await tester.pumpWidget(const SizedBox.shrink());
      final items = [
        {'packageName': 'late'},
      ];
      runtime.requests.single.complete(items);
      expect(await pending, items);
      expect(container.read(installedAppsCacheProvider), isEmpty);
    },
  );
  testWidgets(
    'network generation alone does not rebuild the shell; usability still does',
    (tester) async {
      final container = await _mount(tester, _AppsRuntime());
      final vpn = container.read(vpnRuntimeStateProvider.notifier);
      vpn.updateNetwork(generation: 1, usable: true);
      await tester.pump();
      final shell = tester.widget<AppRootShell>(find.byType(AppRootShell));
      for (var generation = 2; generation <= 12; generation++) {
        vpn.updateNetwork(generation: generation, usable: true);
        await tester.pump();
        expect(
          tester.widget<AppRootShell>(find.byType(AppRootShell)),
          same(shell),
        );
      }
      expect(container.read(vpnRuntimeStateProvider).networkGeneration, 12);
      vpn.updateNetwork(generation: 13, usable: false);
      await tester.pump();
      expect(
        tester.widget<AppRootShell>(find.byType(AppRootShell)),
        isNot(same(shell)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'reapplying unchanged DNS preference does not rebuild the shell',
    (tester) async {
      final container = await _mount(tester, _AppsRuntime());
      final settings = container.read(appSettingsProvider);
      final commands = container.read(appSettingsCommandsProvider);
      final shell = tester.widget<AppRootShell>(find.byType(AppRootShell));
      commands.setDnsSecureOnly(settings.controller.dnsSecureOnly);
      await tester.pump();
      expect(container.read(appSettingsProvider).revision, settings.revision);
      expect(
        tester.widget<AppRootShell>(find.byType(AppRootShell)),
        same(shell),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
