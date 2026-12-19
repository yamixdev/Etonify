import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:meow_client/core/network/vpn_aware_remote_download.dart';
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

bool isInterruptedUpdateDownload(Object error) {
  if (error is RemoteDownloadHttpException) {
    return const {408, 500, 502, 503, 504}.contains(error.statusCode) &&
        !error.headers.containsKey('retry-after');
  }
  if (error is PlatformException) {
    if (error.code != 'underlying_download_failed') return false;
    final message = error.message?.toLowerCase() ?? '';
    return const [
      'network_unavailable',
      'missing physical network',
      'network is unreachable',
      'connection reset',
      'timed out',
      'timeout',
      'unexpected end of stream',
      'unable to resolve host',
      'failed to connect',
      'socket closed',
    ].any(message.contains);
  }
  if (error is HttpException) {
    final message = error.message.toLowerCase();
    return message.contains('connection closed') ||
        message.contains('connection reset');
  }
  return error is SocketException || error is TimeoutException;
}

const _retrySeconds = [1, 2, 4, 8, 15, 30];

Future<bool> waitForUpdateRetry({
  required int retry,
  required Object error,
  required RemoteDownloadCancellation cancellation,
  required void Function() onWaiting,
}) async {
  if (!isInterruptedUpdateDownload(error) || retry > _retrySeconds.length + 1) {
    return false;
  }
  final waitForForeground = retry > _retrySeconds.length;
  final state = WidgetsBinding.instance.lifecycleState;
  if (waitForForeground &&
      (state == null ||
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.detached)) {
    return false;
  }

  cancellation.throwIfCancelled();
  final wake = Completer<bool>();
  void finish(bool retry) {
    if (!wake.isCompleted) wake.complete(retry);
  }

  final listener = AppLifecycleListener(onResume: () => finish(true));
  final timer = Timer(
    waitForForeground
        ? const Duration(minutes: 10)
        : Duration(seconds: _retrySeconds[retry - 1]),
    () => finish(!waitForForeground),
  );
  try {
    onWaiting();
    final ready = await Future.any([
      wake.future,
      cancellation.whenCancelled.then((_) => false),
    ]);
    cancellation.throwIfCancelled();
    return ready;
  } finally {
    timer.cancel();
    listener.dispose();
  }
}
