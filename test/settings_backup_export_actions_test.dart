import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/features/settings/settings_backup_export_actions.dart';
import 'package:meow_client/features/settings/settings_backup_import_actions.dart';
import 'package:meow_client/l10n/app_localizations.dart';

void main() {
  for (final (mode, extension, filename) in const [
    (null, 'json', 'etonify.etonify-settings.json'),
    (
      EtonifyProfileEncryption.plain,
      'etonify-profile',
      'etonify-profile-plain.etonify-profile',
    ),
    (
      EtonifyProfileEncryption.encrypted,
      'etonify-profile',
      'etonify-profile.etonify-profile',
    ),
  ]) {
    testWidgets('backup export offers $filename', (tester) async {
      final store = MemoryAppSettingsStore();
      final picker = _ExportPicker();
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previous);
      final actions = SettingsBackupExportActions(
        store: store,
        settingsState: await store.loadState(),
        clientVersion: '0.5.3',
        loadSubscriptions: () async => [],
      );
      final context = await _pumpApp(tester);
      // Start the isolate on the real clock, then drive the dialog before
      // waiting for the export to finish.
      late Future<void> export;
      await tester.runAsync(() async {
        export = switch (mode) {
          null => actions.exportSettings(context),
          EtonifyProfileEncryption.plain => actions.exportPlainProfile(context),
          EtonifyProfileEncryption.encrypted => actions.exportEncryptedProfile(
            context,
          ),
        };
      });
      await tester.pumpAndSettle();
      if (mode != null) {
        if (mode == EtonifyProfileEncryption.encrypted) {
          await tester.enterText(find.byType(TextField), 'test-password');
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.text(AppLocalizations.of(context).continueAction),
        );
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() => export.timeout(const Duration(seconds: 15)));
      await tester.pumpAndSettle();
      expect(picker.fileName, filename);
      expect(picker.darwin?.saveExtensions, [extension]);
      expect(picker.windows?.saveExtensions, [extension]);
      expect(picker.linux?.saveExtensions, [extension]);
      final envelope =
          jsonDecode(utf8.decode(picker.bytes!)) as Map<String, dynamic>;
      expect(
        envelope['magic'],
        mode == null
            ? EtonifyBackupService.settingsMagic
            : EtonifyBackupService.profileMagic,
      );
      expect(envelope['encryption'], mode?.name);
    });
  }

  testWidgets('cancelling the password prompt leaves subscriptions untouched', (
    tester,
  ) async {
    final context = await _pumpApp(tester);
    final result = SettingsBackupImportActions.importProfileBytes(
      context,
      utf8.encode('{"encryption":"encrypted"}'),
      clientVersion: '0.5.3',
      onImportSubscriptions: (_) async => fail('Unexpected import'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test-password');
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(MaterialLocalizations.of(context).cancelButtonLabel),
    );
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(find.byType(TextField), findsNothing);
  });
}

Future<BuildContext> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(
    const MaterialApp(
      locale: Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: Scaffold(),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

class _ExportPicker extends FilePickerPlatform {
  String? fileName;
  Uint8List? bytes;
  DarwinOptions? darwin;
  WindowsOptions? windows;
  LinuxOptions? linux;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.fileName = fileName;
    this.bytes = bytes;
    darwin = darwinOptions;
    windows = windowsOptions;
    linux = linuxOptions;
    return null;
  }
}
