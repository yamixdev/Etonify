import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/widgets/app_notice.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/features/settings/settings_backup_actions.dart';
import 'package:meow_client/l10n/app_localizations.dart';

void main() {
  for (final applied in [false, true]) {
    testWidgets('settings backup reports actual apply result: $applied', (
      tester,
    ) async {
      final store = MemoryAppSettingsStore();
      final state = await store.loadState();
      final bytes = utf8.encode(
        const EtonifyBackupService().buildSettingsExport(
          store: store,
          state: state,
          clientVersion: '0.5.3',
        ),
      );
      final previousPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _Picker(Uint8List.fromList(bytes));
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      var applyCalls = 0;
      Future<bool> apply(AppSettingsState _) async {
        applyCalls++;
        return applied;
      }

      final actions = SettingsBackupActions(
        store: store,
        settingsState: state,
        clientVersion: '0.5.3',
        loadSubscriptions: () async => [],
        onImportSettings: apply,
        onImportSubscriptions: (_) async {},
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    actions.run(context, SettingsBackupAction.importFile),
                child: const Text('Import'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(applyCalls, 1);
      expect(
        find.text('Import completed'),
        applied ? findsOneWidget : findsNothing,
      );
      final l10n = AppLocalizations.of(tester.element(find.text('Import')));
      expect(
        find.text(l10n.coreSettingsFailed),
        applied ? findsNothing : findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      AppNotice.dismiss();
    });
  }
}

class _Picker extends FilePickerPlatform {
  _Picker(this.bytes);
  final Uint8List bytes;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _MemoryFile(bytes);
}

base class _MemoryFile extends PlatformFile {
  _MemoryFile(this.bytes);
  final Uint8List bytes;
  @override
  String get name => 'backup.json';
  @override
  Uri get uri => Uri.parse('memory:///backup.json');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => bytes.length;
  @override
  Future<int?> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}
