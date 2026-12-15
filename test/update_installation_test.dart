import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/features/settings/update_installation.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

class _Runtime extends Fake implements SingboxRuntime {
  bool allowed = false;
  final settingsClosed = Completer<void>();
  int checks = 0;
  int settings = 0;
  int launches = 0;
  VoidCallback? onPermissionCheck;

  @override
  Future<bool> canInstallApks() async {
    checks++;
    onPermissionCheck?.call();
    return allowed;
  }

  @override
  Future<void> openApkInstallSettings() {
    settings++;
    return settingsClosed.future;
  }

  @override
  Future<void> installDownloadedApk() async {
    launches++;
  }
}

void main() {
  late _Runtime runtime;
  late GlobalKey<NavigatorState> navigator;
  bool current = true;

  Future<void> setup(WidgetTester tester) async {
    runtime = _Runtime();
    navigator = GlobalKey<NavigatorState>();
    current = true;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: const Scaffold(),
      ),
    );
  }

  Future<void> install() => launchUpdateInstaller(
    context: navigator.currentState!.overlay!.context,
    service: AppUpdateService.instance,
    runtime: runtime,
    isCurrent: () => current,
  );

  Future<void> openSettings(WidgetTester tester) async {
    await tester.pumpAndSettle();
    expect(find.text('Permission required'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(runtime.settings, 1);
    expect(runtime.launches, 0);
  }

  testWidgets('locking the screen during a permission check defers launch', (
    tester,
  ) async {
    await setup(tester);
    runtime.allowed = true;
    runtime.onPermissionCheck = () => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final pending = install();
    await tester.pumpAndSettle();
    expect(runtime.checks, 1);
    expect(runtime.launches, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await pending;
    expect(runtime.launches, 1);
  });

  for (final resumeFirst in [true, false]) {
    testWidgets('grant continues once when resumeFirst=$resumeFirst', (
      tester,
    ) async {
      await setup(tester);
      final pending = Future.wait([install(), install()]);
      await openSettings(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      runtime.allowed = true;
      if (resumeFirst) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      runtime.settingsClosed.complete();
      await tester.pump();
      if (!resumeFirst) {
        expect(runtime.launches, 0);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpAndSettle();
      await pending;
      expect(runtime.checks, 2);
      expect(runtime.launches, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(runtime.launches, 1);
    });
  }

  testWidgets(
    'cancel does not open Android settings or keep a pending install',
    (tester) async {
      await setup(tester);
      final first = install();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await first;
      expect(runtime.settings, 0);
      expect(runtime.launches, 0);
      runtime.allowed = true;
      await install();
      expect(runtime.launches, 1);
    },
  );

  testWidgets(
    'return without permission leaves the downloaded APK available for retry',
    (tester) async {
      await setup(tester);
      final first = install();
      await openSettings(tester);
      runtime.settingsClosed.complete();
      await tester.pumpAndSettle();
      await first;
      expect(runtime.launches, 0);
      runtime.allowed = true;
      await install();
      expect(runtime.launches, 1);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a changed update is never opened by an earlier grant', (
    tester,
  ) async {
    await setup(tester);
    final pending = install();
    await openSettings(tester);
    current = false;
    runtime.allowed = true;
    runtime.settingsClosed.complete();
    await tester.pumpAndSettle();
    await pending;
    expect(runtime.launches, 0);
  });
}
