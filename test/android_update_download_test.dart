import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/core/network/vpn_aware_remote_download.dart';
import 'package:meow_client/data/update/android_update_download.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('meow_client/update_download');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('retry is limited to temporary connection and server failures', () {
    final url = Uri.parse('https://example.com/update.apk');
    for (final message in ['network_unavailable', 'missing physical network']) {
      expect(
        isInterruptedUpdateDownload(
          PlatformException(
            code: 'underlying_download_failed',
            message: message,
          ),
        ),
        isTrue,
      );
    }
    expect(
      isInterruptedUpdateDownload(
        const HttpException('Connection closed while receiving data'),
      ),
      isTrue,
    );
    expect(
      isInterruptedUpdateDownload(RemoteDownloadHttpException(503, uri: url)),
      isTrue,
    );
    for (final error in [
      const RemoteDownloadCancelled(),
      const FormatException('checksum mismatch'),
      const FileSystemException('no space left'),
      RemoteDownloadHttpException(429, uri: url),
      RemoteDownloadHttpException(404, uri: url),
      RemoteDownloadHttpException(
        503,
        uri: url,
        headers: const {'retry-after': '90'},
      ),
      PlatformException(
        code: 'underlying_download_failed',
        message: 'invalid destination',
      ),
    ]) {
      expect(
        isInterruptedUpdateDownload(error),
        isFalse,
        reason: error.toString(),
      );
    }
  });

  testWidgets(
    'unlock wakes a pending APK retry without waiting for the timer',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      var waiting = false;
      final result = waitForUpdateRetry(
        retry: 6,
        error: const SocketException('network unavailable'),
        cancellation: RemoteDownloadCancellation(),
        onWaiting: () {
          waiting = true;
        },
      );
      expect(waiting, isTrue);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(await result, isTrue);
      expect(
        await waitForUpdateRetry(
          retry: 7,
          error: const SocketException('network unavailable'),
          cancellation: RemoteDownloadCancellation(),
          onWaiting: () {
            fail('foreground retries exhausted');
          },
        ),
        isFalse,
      );
    },
  );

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
