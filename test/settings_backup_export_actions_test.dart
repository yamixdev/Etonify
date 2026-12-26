import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/features/settings/settings_backup_export_actions.dart';
import 'package:meow_client/l10n/app_localizations.dart';

void main() {
  for (final (profile, extension, filename) in const [
    (false, 'json', 'etonify.etonify-settings.json'),
    (true, 'etonify-profile', 'etonify-profile-plain.etonify-profile'),
  ]) {
    testWidgets('backup export offers the $extension extension', (
      tester,
    ) async {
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
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => profile
                    ? actions.exportPlainProfile(context)
                    : actions.exportSettings(context),
                child: const Text('Export'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      if (profile) {
        final l10n = AppLocalizations.of(tester.element(find.text('Export')));
        await tester.tap(find.text(l10n.continueAction));
        for (var i = 0; i < 250 && picker.fileName == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
      }
      expect(picker.fileName, filename);
      expect(picker.darwin?.saveExtensions, [extension]);
      expect(picker.windows?.saveExtensions, [extension]);
      expect(picker.linux?.saveExtensions, [extension]);
      expect(
        jsonDecode(utf8.decode(picker.bytes!)),
        isA<Map<String, dynamic>>(),
      );
    });
  }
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
