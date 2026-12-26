import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/data/local/app_settings_store.dart';

void main() {
  const service = EtonifyBackupService();
  test(
    'settings envelope preserves foreign namespaces without local storage secrets',
    () {
      final store = MemoryAppSettingsStore();
      final state = store.mapState({
        'android': {
          'unknown': ['future'],
        },
        'windows': {
          'future': {'flag': true},
        },
        'storage.key': 'local-secret',
        'dataRoot': 'local-root',
      });
      final content = service.buildSettingsExport(
        store: store,
        state: state,
        clientVersion: '0.3.9',
      );
      final restored = service.parseSettingsExport(
        bytes: utf8.encode(content),
        currentClientVersion: '0.3.9',
      );
      expect(restored.settings['android'], {
        'unknown': ['future'],
      });
      expect((restored.settings['windows'] as Map)['future'], {'flag': true});
      expect(content, isNot(contains('local-secret')));
      expect(content, isNot(contains('local-root')));
    },
  );

  Subscription sampleSubscription() {
    return const Subscription(
      id: 'sub-1',
      name: 'Demo',
      url: 'https://example.com/sub',
      selectedProxyTag: 'node-1',
      rawContent: 'vless://secret@example.com',
    );
  }

  test('encrypted profile decrypts only with the correct password', () {
    final content = service.buildProfileExport(
      subscriptions: [sampleSubscription()],
      clientVersion: '0.2.0',
      encryption: EtonifyProfileEncryption.encrypted,
      password: 'correct-password',
    );

    expect(
      () => service.parseProfileExport(
        bytes: utf8.encode(content),
        currentClientVersion: '0.2.0',
        password: 'wrong-password',
      ),
      throwsA(isA<EtonifyBackupException>()),
    );

    final parsed = service.parseProfileExport(
      bytes: utf8.encode(content),
      currentClientVersion: '0.2.0',
      password: 'correct-password',
    );

    expect(parsed.encryption, EtonifyProfileEncryption.encrypted);
    expect(parsed.subscriptions.single.id, 'sub-1');
    expect(
      parsed.subscriptions.single.rawContent,
      'vless://secret@example.com',
    );
  });

  test('plain profile imports with plaintext warning metadata', () {
    final content = service.buildProfileExport(
      subscriptions: [sampleSubscription()],
      clientVersion: '0.2.0',
      encryption: EtonifyProfileEncryption.plain,
    );

    final parsed = service.parseProfileExport(
      bytes: utf8.encode(content),
      currentClientVersion: '0.2.0',
    );

    expect(parsed.encryption, EtonifyProfileEncryption.plain);
    expect(parsed.warning.compatibility, ExportCompatibilityStatus.compatible);
    expect(parsed.subscriptions.single.selectedProxyTag, 'node-1');
  });

  test('normalizes version prefix and build metadata in exports', () {
    final content = service.buildProfileExport(
      subscriptions: [sampleSubscription()],
      clientVersion: 'v0.3.1+20',
      encryption: EtonifyProfileEncryption.plain,
    );

    final envelope = jsonDecode(content) as Map<String, dynamic>;
    expect(envelope['createdByVersion'], '0.3.1');
  });

  test('large backup keeps profiles and their servers separate', () async {
    final first = sampleSubscription().copyWith(
      name: 'First profile',
      rawContent: ''.padRight(9 * 1024 * 1024, 'a'),
      outbounds: const [
        Outbound(
          tag: 'first-1',
          name: 'First one',
          config: {'type': 'vless', 'server': 'first.example'},
        ),
        Outbound(
          tag: 'first-2',
          name: 'First two',
          config: {'type': 'vless', 'server': 'second.example'},
        ),
      ],
    );
    final second = sampleSubscription().copyWith(
      id: 'sub-2',
      url: 'https://example.com/sub-2',
      name: 'Second profile',
      selectedProxyTag: 'second-1',
      rawContent: 'vless://second',
      outbounds: const [
        Outbound(
          tag: 'second-1',
          name: 'Second one',
          config: {'type': 'vless', 'server': 'third.example'},
        ),
      ],
    );

    final bytes = await service.buildProfileExportBytesInBackground(
      subscriptions: [first, second],
      clientVersion: '0.2.2',
      encryption: EtonifyProfileEncryption.plain,
    );
    expect(bytes.length, greaterThan(8 * 1024 * 1024));
    expect(
      service.detectProfileEncryption(bytes),
      EtonifyProfileEncryption.plain,
    );

    final parsed = await service.parseProfileExportInBackground(
      bytes: bytes,
      currentClientVersion: '0.2.2',
    );

    expect(parsed.subscriptions.map((item) => item.name), [
      'First profile',
      'Second profile',
    ]);
    expect(parsed.subscriptions[0].outbounds.map((item) => item.tag), [
      'first-1',
      'first-2',
    ]);
    expect(parsed.subscriptions[1].outbounds.map((item) => item.tag), [
      'second-1',
    ]);
  });

  const limit = EtonifyBackupService.maxImportBytes;

  test(
    'refuses oversized UTF-8 plain profile before producing a file',
    () async {
      final oversized = sampleSubscription().copyWith(
        // UTF-16 length is below the limit, but UTF-8 length is above it.
        rawContent: ''.padRight(limit ~/ 2, 'é'),
      );
      await expectLater(
        service.buildProfileExportBytesInBackground(
          subscriptions: [oversized],
          clientVersion: '0.5.3',
          encryption: EtonifyProfileEncryption.plain,
        ),
        throwsA(isA<EtonifyBackupException>()),
      );
    },
  );

  test(
    'refuses encrypted profile whose base64 envelope exceeds import limit',
    () {
      final oversized = sampleSubscription().copyWith(
        rawContent: ''.padRight(limit * 3 ~/ 4, 'a'),
      );
      expect(() {
        service.buildProfileExport(
          subscriptions: [oversized],
          clientVersion: '0.5.3',
          encryption: EtonifyProfileEncryption.encrypted,
          password: 'correct-password',
        );
      }, throwsA(isA<EtonifyBackupException>()));
    },
  );

  test('refuses oversized settings export before producing a file', () {
    final store = MemoryAppSettingsStore();
    final state = store.mapState({
      'android': {'future': ''.padRight(limit, 'a')},
    });
    expect(() {
      service.buildSettingsExport(
        store: store,
        state: state,
        clientVersion: '0.5.3',
      );
    }, throwsA(isA<EtonifyBackupException>()));
  });

  test('detects encrypted profile before the expensive full decode', () async {
    final bytes = await service.buildProfileExportBytesInBackground(
      subscriptions: [sampleSubscription()],
      clientVersion: '0.3.1',
      encryption: EtonifyProfileEncryption.encrypted,
      password: 'correct-password',
    );

    expect(
      service.detectProfileEncryption(bytes),
      EtonifyProfileEncryption.encrypted,
    );
    expect(service.detectProfileEncryption(utf8.encode('{}')), isNull);
  });

  test('rejects backups that require a newer minimum client version', () {
    final content = service.buildProfileExport(
      subscriptions: [sampleSubscription()],
      clientVersion: '0.3.0',
      encryption: EtonifyProfileEncryption.plain,
    );
    final map = jsonDecode(content) as Map<String, dynamic>;
    map['minClientVersion'] = '0.3.0';

    final parsed = service.parseProfileExport(
      bytes: utf8.encode(jsonEncode(map)),
      currentClientVersion: '0.2.0',
    );

    expect(parsed.warning.compatibility, ExportCompatibilityStatus.unsupported);
  });

  test('rejects unknown top-level sections', () {
    final content = service.buildProfileExport(
      subscriptions: [sampleSubscription()],
      clientVersion: '0.2.0',
      encryption: EtonifyProfileEncryption.plain,
    );
    final map = jsonDecode(content) as Map<String, dynamic>;
    map['unexpected'] = true;

    expect(
      () => service.parseProfileExport(
        bytes: utf8.encode(jsonEncode(map)),
        currentClientVersion: '0.2.0',
      ),
      throwsA(isA<EtonifyBackupException>()),
    );
  });
}
