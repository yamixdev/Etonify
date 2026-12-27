import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:meow_client/data/local/payload_box_opener.dart';
import 'package:meow_client/data/local/secure_hive_storage.dart';

void main() {
  late Directory directory;
  late _CountingCipher cipher;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('payload-open-');
    Hive.init(directory.path);
    cipher = _CountingCipher();
  });
  tearDown(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test(
    'opening decrypts only current frames, not old large revisions',
    () async {
      var box = await Hive.openBox<dynamic>(
        'payload',
        encryptionCipher: cipher,
        compactionStrategy: (_, _) => false,
      );
      final content = 'private-proxy-credential-' * 8192;
      for (var revision = 0; revision < 8; revision++) {
        await box.put('large', '$revision:$content');
      }
      await box.put('other', 'other-profile');
      await box.put('removed', 'deleted-profile');
      await box.delete('removed');
      await box.close();
      final file = File('${directory.path}/payload.hive');
      final originalSize = await file.length();

      cipher.decryptions = 0;
      final watch = Stopwatch()..start();
      box = await Hive.openBox<dynamic>(
        'payload',
        encryptionCipher: cipher,
        compactionStrategy: (_, _) => false,
      );
      final eagerDecryptions = cipher.decryptions;
      final eagerMs = watch.elapsedMilliseconds;
      await box.close();

      cipher.decryptions = 0;
      watch.reset();
      final lazyBox = await openPayloadBox(name: 'payload', cipher: cipher);
      final optimizedMs = watch.elapsedMilliseconds;
      // Diagnostic only: machine speed must not make this regression test flaky.
      // ignore: avoid_print
      print('payload open: eager=${eagerMs}ms lazy=${optimizedMs}ms');
      expect(eagerDecryptions, 10);
      expect(cipher.decryptions, 0);
      expect(await lazyBox.get('large'), '7:$content');
      expect(cipher.decryptions, 1);
      expect(await lazyBox.get('other'), 'other-profile');
      expect(cipher.decryptions, 2);
      expect(lazyBox.containsKey('removed'), isFalse);
      await lazyBox.compact();
      expect(await file.length(), lessThan(originalSize ~/ 4));
      expect(
        String.fromCharCodes(await file.readAsBytes()),
        isNot(contains('private-proxy-credential')),
      );
      expect(
        await openPayloadBox(name: 'payload', cipher: cipher),
        same(lazyBox),
      );
    },
  );

  test('large repeated writes compact below the count threshold', () async {
    final oldPolicyBox = await Hive.openLazyBox<dynamic>(
      'old-policy',
      compactionStrategy: shouldCompactPayloadBox,
    );
    final large = Uint8List(1024 * 1024);
    Future<void> writeFixture(LazyBox<dynamic> box) async {
      for (var i = 0; i < 30; i++) {
        await box.put('small-$i', i);
      }
      await box.put('large', large);
      for (var i = 0; i < 15; i++) {
        large[0] = i;
        await box.put('large', large);
      }
    }

    await writeFixture(oldPolicyBox);
    final oldLength = await File(oldPolicyBox.path!).length();
    expect(oldLength, greaterThan(15 * large.length));
    await oldPolicyBox.close();
    final box = await openPayloadBox(
      name: 'byte-budget',
      cipher: null,
      compactionIdleDelay: const Duration(milliseconds: 100),
    );
    await writeFixture(box);
    final file = File(box.path!);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (await file.length() > 2 * large.length &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await file.length(), lessThan(2 * large.length));
    // ignore: avoid_print
    print(
      'compaction physical bytes: count=$oldLength budget=${await file.length()}',
    );
    expect((await box.get('large') as List<int>)[0], 14);
    expect(await box.get('small-29'), 29);
    await box.flush();
    await box.close();
    final reopened = await openPayloadBox(name: 'byte-budget', cipher: null);
    expect((await reopened.get('large') as List<int>)[0], 14);
  });

  test('closing a box cancels delayed compaction', () async {
    final box = await openPayloadBox(
      name: 'closed',
      cipher: null,
      compactionByteBudget: 16,
      compactionIdleDelay: const Duration(milliseconds: 150),
    );
    for (var i = 0; i < 10; i++) {
      await box.put('small-$i', i);
    }
    await box.put('large', 'a' * 1024);
    await box.put('large', 'b' * 1024);
    final path = box.path!;
    await box.flush();
    await box.close();
    final reopened = await Hive.openLazyBox<dynamic>('closed');
    final before = await File(path).length();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await File(path).length(), before);
    expect(await reopened.get('large'), 'b' * 1024);
  });

  test(
    'a previously bloated box compacts after idle even without a new write',
    () async {
      final old = await Hive.openLazyBox<dynamic>(
        'old-bytes',
        compactionStrategy: (_, _) => false,
      );
      final bytes = Uint8List(128 * 1024);
      for (var i = 0; i < 10; i++) {
        bytes[0] = i;
        await old.put('payload', bytes);
      }
      final file = File(old.path!);
      expect(await file.length(), greaterThan(1024 * 1024));
      await old.close();
      final box = await openPayloadBox(
        name: 'old-bytes',
        cipher: null,
        compactionByteBudget: 512 * 1024,
        compactionIdleDelay: const Duration(milliseconds: 50),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (await file.length() > 2 * bytes.length &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await file.length(), lessThan(2 * bytes.length));
      expect((await box.get('payload') as List<int>)[0], 9);
    },
  );

  test('small changes do not force compaction below the budget', () async {
    final box = await openPayloadBox(
      name: 'small-change',
      cipher: null,
      compactionByteBudget: 1024 * 1024,
      compactionIdleDelay: const Duration(milliseconds: 50),
    );
    for (var i = 0; i < 30; i++) {
      await box.put('small-$i', i);
    }
    await box.put('small-0', 100);
    await box.put('small-0', 101);
    final file = File(box.path!);
    final before = await file.length();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(await file.length(), before);
    expect(await box.get('small-0'), 101);
  });

  test(
    'concurrent writes remain durable across deferred compaction and reopen',
    () async {
      final box = await openPayloadBox(
        name: 'concurrent-budget',
        cipher: null,
        compactionByteBudget: 32 * 1024,
        compactionIdleDelay: Duration.zero,
      );
      for (var index = 0; index < 30; index++) {
        await box.put('small-$index', index);
      }
      await Future.wait([
        for (var writer = 0; writer < 4; writer++)
          () async {
            for (var revision = 0; revision < 16; revision++) {
              final body = Uint8List(16 * 1024);
              body[0] = writer;
              body[1] = revision;
              await box.put('large-$writer', body);
              expect(
                (await box.get('large-$writer') as List<int>)[1],
                revision,
              );
            }
          }(),
      ]);
      await box.flush();
      await box.close();
      final reopened = await openPayloadBox(
        name: 'concurrent-budget',
        cipher: null,
      );
      for (var writer = 0; writer < 4; writer++) {
        final body = await reopened.get('large-$writer') as List<int>;
        expect(body.take(2), [writer, 15]);
      }
      expect(await reopened.get('small-29'), 29);
    },
  );

  test(
    'new stores and repeated updates retain durable latest values',
    () async {
      final box = await openPayloadBox(name: 'fresh', cipher: cipher);
      for (var i = 0; i < 8; i++) {
        await box.put('a', 'revision-$i');
        await box.put('b', 'other-$i');
      }
      await box.close();
      final reopened = await openPayloadBox(name: 'fresh', cipher: cipher);
      expect(await reopened.get('a'), 'revision-7');
      expect(await reopened.get('b'), 'other-7');
    },
  );
}

class _CountingCipher implements HiveCipher {
  final HiveCipher delegate = HiveAesGcmCipher(List.generate(32, (i) => i));
  int decryptions = 0;
  @override
  int calculateKeyCrc() => delegate.calculateKeyCrc();
  @override
  int maxEncryptedSize(Uint8List inp) => delegate.maxEncryptedSize(inp);
  @override
  int encrypt(
    Uint8List inp,
    int inpOff,
    int inpLength,
    Uint8List out,
    int outOff,
  ) => delegate.encrypt(inp, inpOff, inpLength, out, outOff);
  @override
  int decrypt(
    Uint8List inp,
    int inpOff,
    int inpLength,
    Uint8List out,
    int outOff,
  ) {
    decryptions++;
    return delegate.decrypt(inp, inpOff, inpLength, out, outOff);
  }
}
