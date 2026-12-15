import 'package:flutter/services.dart';
import 'package:meow_client/logging/app_log_store.dart';

const _channel = MethodChannel('meow_client/update_download');

Future<void> _notifyService(String method) async {
  try {
    await _channel
        .invokeMethod<void>(method)
        .timeout(const Duration(seconds: 5));
  } catch (error) {
    // Android may refuse a foreground start after the activity loses focus.
    // Keep the existing download usable even when protection is unavailable.
    AppLogStore.warning('updates', 'Download service $method failed: $error');
  }
}

Future<void> withAndroidUpdateDownload(Future<void> Function() transfer) async {
  try {
    await _notifyService('start');
    await transfer();
  } finally {
    await _notifyService('stop');
  }
}
