import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/data/update/android_update_download.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('meow_client/update_download');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  for (final fail in [true, false]) {
    test(
      'download protection is released after ${fail ? "failure" : "success"}',
      () async {
        final events = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          events.add(call.method);
          return null;
        });
        final result = withAndroidUpdateDownload(() async {
          events.add('transfer');
          if (fail) throw StateError('cancelled');
        });
        if (fail) {
          await expectLater(result, throwsStateError);
        } else {
          await result;
        }
        expect(events, ['start', 'transfer', 'stop']);
      },
    );
  }

  test(
    'Android refusing foreground service does not prevent transfer',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'unavailable');
      });
      var transfers = 0;
      await withAndroidUpdateDownload(() async {
        transfers++;
      });
      expect(transfers, 1);
    },
  );
}
