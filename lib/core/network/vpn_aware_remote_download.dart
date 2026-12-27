import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:meow_client/core/network/remote_download_timeout.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';
import 'package:path_provider/path_provider.dart';

enum RemoteDownloadRoute { outbound, app, underlying }

final class RemoteDownloadCancelled implements Exception {
  const RemoteDownloadCancelled();
}

final class RemoteDownloadCancellation {
  final _cancelled = Completer<void>();
  VoidCallback? _abort;

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    _abort?.call();
  }

  void throwIfCancelled() {
    if (isCancelled) throw const RemoteDownloadCancelled();
  }

  void _setAbort(VoidCallback? abort) {
    _abort = abort;
    if (isCancelled) abort?.call();
  }
}

typedef RemoteDownloadRouteAttemptCallback =
    void Function(RemoteDownloadRoute route, bool isFallback);

@visibleForTesting
final class RetryableFutureCache<T> {
  Future<T>? _pending;

  Future<T> resolve({
    required Future<T> Function() load,
    required Duration timeout,
  }) {
    final request = _pending ??= Future<T>.sync(load);
    return _awaitRequest(request, timeout);
  }

  Future<T> _awaitRequest(Future<T> request, Duration timeout) async {
    try {
      return await request.timeout(timeout);
    } catch (error, stackTrace) {
      if (identical(_pending, request)) {
        _pending = null;
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
}

@immutable
class RemoteDownloadResult {
  const RemoteDownloadResult({
    required this.statusCode,
    required this.headers,
    required this.finalUri,
    required this.route,
    required this.downloadedBytes,
    this.bytes,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uri finalUri;
  final RemoteDownloadRoute route;
  final int downloadedBytes;
  final Uint8List? bytes;
}

class RemoteDownloadHttpException extends HttpException {
  RemoteDownloadHttpException(
    this.statusCode, {
    required Uri uri,
    this.headers = const <String, String>{},
  }) : super('Remote server returned HTTP $statusCode', uri: uri);

  final int statusCode;
  final Map<String, String> headers;
}

@visibleForTesting
List<RemoteDownloadRoute> remoteDownloadRouteOrderForTest({
  required bool android,
  required bool? vpnActive,
  bool supportsOutboundFetch = false,
  bool requiresAppFallback = false,
}) {
  if (!android) {
    return const <RemoteDownloadRoute>[RemoteDownloadRoute.app];
  }
  if (vpnActive == false) {
    // Etonify is not the VPN owner, but Android's default app route can still
    // be another VPN. Preserve that working route first; only bind explicitly
    // to Wi-Fi/LTE after the system route actually fails.
    return const <RemoteDownloadRoute>[
      RemoteDownloadRoute.app,
      RemoteDownloadRoute.underlying,
    ];
  }
  if (vpnActive == true && supportsOutboundFetch) {
    return <RemoteDownloadRoute>[
      RemoteDownloadRoute.outbound,
      if (requiresAppFallback) RemoteDownloadRoute.app,
      RemoteDownloadRoute.underlying,
    ];
  }
  // A null state is deliberately treated like an active VPN. If the runtime
  // status bridge is temporarily unavailable, preserving the tunnel-first
  // privacy policy is safer than silently bypassing it.
  return const <RemoteDownloadRoute>[
    RemoteDownloadRoute.app,
    RemoteDownloadRoute.underlying,
  ];
}

@visibleForTesting
Future<T> runRemoteDownloadRouteAttemptsForTest<T>({
  required List<RemoteDownloadRoute> routes,
  required Future<T> Function(RemoteDownloadRoute route) attempt,
  RemoteDownloadRouteAttemptCallback? onAttempt,
  void Function(RemoteDownloadRoute route, Object error)? onFailure,
  Set<int> retryableClientStatusCodes = const {},
}) async {
  if (routes.isEmpty) {
    throw StateError('No remote download routes are available');
  }
  Object? lastError;
  Object? httpError;
  StackTrace? httpStackTrace;
  StackTrace? lastStackTrace;
  for (var index = 0; index < routes.length; index++) {
    final route = routes[index];
    onAttempt?.call(route, index > 0);
    try {
      return await attempt(route);
    } catch (error, stackTrace) {
      if (error is RemoteDownloadCancelled) rethrow;
      lastError = error;
      lastStackTrace = stackTrace;
      if (error is RemoteDownloadHttpException) {
        httpError = error;
        httpStackTrace = stackTrace;
        // Retrying credentials, expired links or rate limits on another route
        // cannot fix the HTTP response and can aggravate provider throttling.
        if (error.statusCode >= 400 &&
            error.statusCode < 500 &&
            !retryableClientStatusCodes.contains(error.statusCode)) {
          rethrow;
        }
      }
      onFailure?.call(route, error);
    }
  }
  Error.throwWithStackTrace(
    httpError ?? lastError!,
    httpStackTrace ?? lastStackTrace!,
  );
}

@visibleForTesting
Future<File> createPrivateDownloadTemporaryFile({
  required int generation,
  Future<Directory> Function()? temporaryDirectoryProvider,
  int? processIdentifier,
  DateTime? timestamp,
}) async {
  // The Android physical-network bridge refuses shared/system temp paths.
  // path_provider maps this directory to the app-private cache on Android.
  final temporaryDirectory =
      await (temporaryDirectoryProvider ?? getTemporaryDirectory)();
  return File(
    '${temporaryDirectory.path}${Platform.pathSeparator}'
    'etonify-remote-${processIdentifier ?? pid}-'
    '${(timestamp ?? DateTime.now()).microsecondsSinceEpoch}-$generation.tmp',
  );
}

// Only the app route may resume this private file. The physical network
// fallback writes to a different file and cannot corrupt the saved prefix.
final class _PartialTransfer {
  _PartialTransfer(this.file);

  final File file;
  Uri? origin;
  String? etag;
  int length = 0;
  int offset = 0;

  void remember(HttpClientResponse response, Uri uri) {
    final tag = response.headers.value(HttpHeaders.etagHeader);
    origin = uri;
    etag =
        tag != null &&
            tag.length >= 2 &&
            tag.startsWith('"') &&
            tag.endsWith('"') &&
            response.headers.value(HttpHeaders.contentEncodingHeader) == null
        ? tag
        : null;
    length = response.contentLength;
    offset = 0;
  }

  Future<void> prepareRetry() async {
    offset = etag != null && length > 0 && await file.exists()
        ? await file.length()
        : 0;
    if (offset >= length) offset = 0;
    if (offset == 0 && await file.exists()) await file.delete();
  }

  bool matches(HttpClientResponse response, Uri uri) {
    final tag = response.headers.value(HttpHeaders.etagHeader);
    return offset > 0 &&
        origin != null &&
        VpnAwareRemoteDownloader._sameOrigin(origin!, uri) &&
        tag == etag &&
        response.headers.value(HttpHeaders.contentEncodingHeader) == null &&
        response.headers.value(HttpHeaders.contentRangeHeader) ==
            'bytes $offset-${length - 1}/$length' &&
        (response.contentLength == -1 ||
            response.contentLength == length - offset);
  }
}

/// Downloads Etonify-owned remote data without pinning it to one Android path.
///
/// When the Etonify VPN is active, small bounded responses are fetched directly
/// through the selected core outbound. This avoids routing an app-owned HTTP
/// connection back through its own TUN. The regular Android app route remains a
/// fallback for responses larger than the RPC limit, followed by an explicitly
/// selected physical network. Every route fully terminates before the next one
/// starts, so late callbacks cannot overwrite a newer attempt's progress.
class VpnAwareRemoteDownloader {
  VpnAwareRemoteDownloader._();

  static final VpnAwareRemoteDownloader instance = VpnAwareRemoteDownloader._();

  static const responseStartTimeout = Duration(seconds: 15);
  static const _runtimeStatusTimeout = Duration(seconds: 1);
  static const _outboundFetchMaximumBytes = 3 * 1024 * 1024;
  static const _maxRedirects = 5;
  static const _redirectStatusCodes = <int>{301, 302, 303, 307, 308};

  int _temporaryFileGeneration = 0;
  final RetryableFutureCache<bool> _outboundFetchCapability =
      RetryableFutureCache<bool>();

  Future<RemoteDownloadResult> fetchBytes({
    required Uri uri,
    required int maximumBytes,
    Map<String, String> headers = const <String, String>{},
    Set<int> acceptedStatusCodes = const <int>{HttpStatus.ok},
    bool allowAppFallback = false,
    Set<int> retryableClientStatusCodes = const {},
    void Function(int completed, int total)? onProgress,
    RemoteDownloadRouteAttemptCallback? onRouteAttempt,
    Duration? overallTimeout,
  }) async {
    if (maximumBytes <= 0) {
      throw ArgumentError.value(maximumBytes, 'maximumBytes');
    }
    if (overallTimeout != null && overallTimeout <= Duration.zero) {
      throw TimeoutException('Remote download timed out', overallTimeout);
    }
    final cancellation = overallTimeout == null
        ? null
        : RemoteDownloadCancellation();
    final stopwatch = Stopwatch()..start();
    Duration remaining() {
      final budget = overallTimeout! - stopwatch.elapsed;
      if (budget <= Duration.zero) {
        throw TimeoutException('Remote download timed out', overallTimeout);
      }
      return budget;
    }

    final download = _fetchBytes(
      uri: uri,
      maximumBytes: maximumBytes,
      headers: headers,
      acceptedStatusCodes: acceptedStatusCodes,
      allowAppFallback: allowAppFallback,
      retryableClientStatusCodes: retryableClientStatusCodes,
      onProgress: onProgress,
      onRouteAttempt: onRouteAttempt,
      cancellation: cancellation,
      remaining: overallTimeout == null ? null : remaining,
    );
    if (overallTimeout == null) return download;
    return download.timeout(
      overallTimeout,
      onTimeout: () {
        cancellation!.cancel();
        throw TimeoutException('Remote download timed out', overallTimeout);
      },
    );
  }

  Future<RemoteDownloadResult> _fetchBytes({
    required Uri uri,
    required int maximumBytes,
    required Map<String, String> headers,
    required Set<int> acceptedStatusCodes,
    required bool allowAppFallback,
    required Set<int> retryableClientStatusCodes,
    void Function(int completed, int total)? onProgress,
    RemoteDownloadRouteAttemptCallback? onRouteAttempt,
    RemoteDownloadCancellation? cancellation,
    Duration Function()? remaining,
  }) async {
    final routeState = await _resolveRouteState();
    cancellation?.throwIfCancelled();
    remaining?.call();
    final routes = remoteDownloadRouteOrderForTest(
      android: Platform.isAndroid,
      vpnActive: routeState.vpnActive,
      supportsOutboundFetch: routeState.supportsOutboundFetch,
      requiresAppFallback:
          allowAppFallback || maximumBytes > _outboundFetchMaximumBytes,
    );
    AppLogStore.info(
      'remote download',
      'host=${uri.host} vpnActive=${routeState.vpnActive} '
          'routeOrder=${routes.map((route) => route.name).join('->')}',
    );
    var attemptGeneration = 0;
    return runRemoteDownloadRouteAttemptsForTest<RemoteDownloadResult>(
      routes: routes,
      retryableClientStatusCodes: retryableClientStatusCodes,
      onAttempt: (route, isFallback) {
        cancellation?.throwIfCancelled();
        remaining?.call();
        attemptGeneration++;
        onProgress?.call(0, 0);
        onRouteAttempt?.call(route, isFallback);
      },
      attempt: (route) async {
        final generation = attemptGeneration;
        void reportProgress(int completed, int total) {
          if (generation == attemptGeneration &&
              cancellation?.isCancelled != true) {
            onProgress?.call(completed, total);
          }
        }

        final budget = remaining?.call();
        final outboundTimeout = budget != null && budget < responseStartTimeout
            ? budget
            : responseStartTimeout;
        final result = switch (route) {
          RemoteDownloadRoute.outbound => await _fetchBytesViaOutbound(
            uri: uri,
            headers: headers,
            maximumBytes: maximumBytes,
            onProgress: reportProgress,
            timeout: outboundTimeout,
          ),
          RemoteDownloadRoute.app => await _fetchBytesViaApp(
            uri: uri,
            headers: headers,
            maximumBytes: maximumBytes,
            onProgress: reportProgress,
            cancellation: cancellation,
          ),
          RemoteDownloadRoute.underlying => await _fetchBytesViaUnderlying(
            uri: uri,
            headers: headers,
            maximumBytes: maximumBytes,
            onProgress: reportProgress,
            cancellation: cancellation,
          ),
        };
        cancellation?.throwIfCancelled();
        remaining?.call();
        if (!acceptedStatusCodes.contains(result.statusCode)) {
          throw RemoteDownloadHttpException(
            result.statusCode,
            uri: result.finalUri,
            headers: result.headers,
          );
        }
        return result;
      },
      onFailure: (route, error) {
        cancellation?.throwIfCancelled();
        remaining?.call();
        AppLogStore.warning(
          'remote download',
          'path=${route.name} failed host=${uri.host}: $error',
        );
      },
    );
  }

  Future<RemoteDownloadResult> downloadToFile({
    required Uri uri,
    required String destinationPath,
    required int maximumBytes,
    Map<String, String> headers = const <String, String>{},
    Set<int> acceptedStatusCodes = const <int>{HttpStatus.ok},
    void Function(int completed, int total)? onProgress,
    RemoteDownloadRouteAttemptCallback? onRouteAttempt,
    RemoteDownloadCancellation? cancellation,
    Future<bool> Function(int retry, Object error, int savedBytes)?
    retryTransfer,
  }) async {
    if (maximumBytes <= 0) {
      throw ArgumentError.value(maximumBytes, 'maximumBytes');
    }
    final destination = File(destinationPath);
    await destination.parent.create(recursive: true);
    final partial = retryTransfer == null
        ? null
        : _PartialTransfer(File(_nextAttemptPath(destination.path)));
    try {
      for (var retry = 1; ; retry++) {
        cancellation?.throwIfCancelled();
        try {
          return await _downloadFileRound(
            uri: uri,
            destination: destination,
            maximumBytes: maximumBytes,
            headers: headers,
            acceptedStatusCodes: acceptedStatusCodes,
            onProgress: onProgress,
            onRouteAttempt: onRouteAttempt,
            cancellation: cancellation,
            partial: partial,
          );
        } catch (error) {
          cancellation?.throwIfCancelled();
          if (retryTransfer == null ||
              !await retryTransfer(retry, error, partial?.offset ?? 0)) {
            rethrow;
          }
        }
      }
    } finally {
      if (partial != null && await partial.file.exists()) {
        await partial.file.delete();
      }
    }
  }

  Future<RemoteDownloadResult> _downloadFileRound({
    required Uri uri,
    required File destination,
    required int maximumBytes,
    required Map<String, String> headers,
    required Set<int> acceptedStatusCodes,
    void Function(int completed, int total)? onProgress,
    RemoteDownloadRouteAttemptCallback? onRouteAttempt,
    RemoteDownloadCancellation? cancellation,
    _PartialTransfer? partial,
  }) async {
    final routeState = await _resolveRouteState();
    cancellation?.throwIfCancelled();
    final routes = remoteDownloadRouteOrderForTest(
      android: Platform.isAndroid,
      vpnActive: routeState.vpnActive,
      // Cancellable transfers use streaming paths with a transport abort.
      supportsOutboundFetch:
          cancellation == null && routeState.supportsOutboundFetch,
      requiresAppFallback: maximumBytes > _outboundFetchMaximumBytes,
    );
    AppLogStore.info(
      'remote download',
      'host=${uri.host} vpnActive=${routeState.vpnActive} '
          'routeOrder=${routes.map((route) => route.name).join('->')}',
    );
    var attemptGeneration = 0;
    return runRemoteDownloadRouteAttemptsForTest<RemoteDownloadResult>(
      routes: routes,
      onAttempt: (route, isFallback) {
        attemptGeneration++;
        onProgress?.call(0, 0);
        onRouteAttempt?.call(route, isFallback);
      },
      attempt: (route) async {
        cancellation?.throwIfCancelled();
        final generation = attemptGeneration;
        void reportProgress(int completed, int total) {
          if (generation == attemptGeneration) {
            onProgress?.call(completed, total);
          }
        }

        final appPartial = route == RemoteDownloadRoute.app ? partial : null;
        final attemptFile =
            appPartial?.file ?? File(_nextAttemptPath(destination.path));
        try {
          final result = switch (route) {
            RemoteDownloadRoute.outbound => await _downloadFileViaOutbound(
              uri: uri,
              headers: headers,
              destination: attemptFile,
              maximumBytes: maximumBytes,
              onProgress: reportProgress,
            ),
            RemoteDownloadRoute.app => await _downloadFileViaApp(
              partial: appPartial,
              uri: uri,
              headers: headers,
              destination: attemptFile,
              maximumBytes: maximumBytes,
              onProgress: reportProgress,
              cancellation: cancellation,
            ),
            RemoteDownloadRoute.underlying => await _downloadFileViaUnderlying(
              uri: uri,
              headers: headers,
              destination: attemptFile,
              maximumBytes: maximumBytes,
              onProgress: reportProgress,
              reportWhileDownloading: onProgress != null,
              cancellation: cancellation,
            ),
          };
          cancellation?.throwIfCancelled();
          if (!acceptedStatusCodes.contains(result.statusCode)) {
            throw RemoteDownloadHttpException(
              result.statusCode,
              uri: result.finalUri,
              headers: result.headers,
            );
          }
          await _replaceDestination(attemptFile, destination);
          return result;
        } catch (_) {
          if (appPartial != null) {
            await appPartial.prepareRetry();
          } else if (await attemptFile.exists()) {
            await attemptFile.delete();
          }
          cancellation?.throwIfCancelled();
          rethrow;
        }
      },
      onFailure: (route, error) {
        // A different network cannot fix local storage or an APK size limit.
        if (error is FileSystemException ||
            error is RemoteDownloadTooLargeException) {
          throw error;
        }
        AppLogStore.warning(
          'remote download',
          'path=${route.name} failed host=${uri.host}: $error',
        );
      },
    );
  }

  Future<({bool? vpnActive, bool supportsOutboundFetch})>
  _resolveRouteState() async {
    if (!Platform.isAndroid) {
      return (vpnActive: false, supportsOutboundFetch: false);
    }
    late final Map<String, dynamic> status;
    try {
      status = await SingboxRuntime.instance.status().timeout(
        _runtimeStatusTimeout,
      );
    } catch (error) {
      AppLogStore.warning(
        'remote download',
        'runtime status unavailable before download: $error',
      );
      return (vpnActive: null, supportsOutboundFetch: false);
    }
    final vpnActive =
        status['running'] == true &&
        status['mode']?.toString().toLowerCase() == 'vpn';
    if (!vpnActive) {
      return (vpnActive: false, supportsOutboundFetch: false);
    }
    try {
      final supported = await _outboundFetchCapability.resolve(
        load: () => SingboxRuntime.instance.getCoreCapabilities().then(
          (value) => value.supportsOutboundHttpFetch,
        ),
        timeout: _runtimeStatusTimeout,
      );
      return (vpnActive: true, supportsOutboundFetch: supported);
    } catch (error) {
      AppLogStore.warning(
        'remote download',
        'outbound fetch capability unavailable before download: $error',
      );
      return (vpnActive: true, supportsOutboundFetch: false);
    }
  }

  Future<RemoteDownloadResult> _fetchBytesViaOutbound({
    required Uri uri,
    required Map<String, String> headers,
    required int maximumBytes,
    void Function(int completed, int total)? onProgress,
    Duration timeout = responseStartTimeout,
  }) async {
    final native = await SingboxRuntime.instance.fetchUrlViaOutbound(
      outboundTag: 'select',
      uri: uri,
      headers: headers,
      maxBytes: maximumBytes.clamp(1, _outboundFetchMaximumBytes).toInt(),
      timeout: timeout,
    );
    final bodyValue = native['body'];
    final bytes = switch (bodyValue) {
      Uint8List value => value,
      List<int> value => Uint8List.fromList(value),
      _ => Uint8List(0),
    };
    onProgress?.call(bytes.length, bytes.length);
    final headersValue = native['headersJson']?.toString() ?? '';
    final decodedHeaders = headersValue.isEmpty
        ? const <String, Object?>{}
        : (jsonDecode(headersValue) as Map).map(
            (key, value) => MapEntry(key.toString(), value),
          );
    return RemoteDownloadResult(
      statusCode: (native['statusCode'] as num?)?.toInt() ?? 0,
      headers: <String, String>{
        for (final entry in decodedHeaders.entries)
          entry.key.toLowerCase(): entry.value.toString(),
      },
      finalUri: Uri.tryParse(native['finalUrl']?.toString() ?? '') ?? uri,
      route: RemoteDownloadRoute.outbound,
      downloadedBytes: bytes.length,
      bytes: bytes,
    );
  }

  Future<RemoteDownloadResult> _downloadFileViaOutbound({
    required Uri uri,
    required Map<String, String> headers,
    required File destination,
    required int maximumBytes,
    void Function(int completed, int total)? onProgress,
  }) async {
    final result = await _fetchBytesViaOutbound(
      uri: uri,
      headers: headers,
      maximumBytes: maximumBytes,
      onProgress: onProgress,
    );
    await destination.writeAsBytes(result.bytes ?? Uint8List(0), flush: true);
    return RemoteDownloadResult(
      statusCode: result.statusCode,
      headers: result.headers,
      finalUri: result.finalUri,
      route: result.route,
      downloadedBytes: result.downloadedBytes,
    );
  }

  String _nextAttemptPath(String destinationPath) =>
      '$destinationPath.attempt-$pid-${DateTime.now().microsecondsSinceEpoch}-'
      '${_temporaryFileGeneration++}';

  static Future<void> _replaceDestination(
    File attempt,
    File destination,
  ) async {
    if (await destination.exists()) {
      await destination.delete();
    }
    try {
      await attempt.rename(destination.path);
    } on FileSystemException {
      await attempt.copy(destination.path);
      await attempt.delete();
    }
  }

  Future<RemoteDownloadResult> _fetchBytesViaApp({
    required Uri uri,
    required Map<String, String> headers,
    required int maximumBytes,
    void Function(int completed, int total)? onProgress,
    RemoteDownloadCancellation? cancellation,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = responseStartTimeout
      ..idleTimeout = remoteDownloadIdleTimeout;
    cancellation?._setAbort(() => client.close(force: true));
    try {
      cancellation?.throwIfCancelled();
      final opened = await _openAppResponse(client, uri, headers);
      final response = opened.response;
      final declaredLength = response.contentLength;
      if (declaredLength > maximumBytes) {
        throw RemoteDownloadTooLargeException(
          uri: uri,
          maximumBytes: maximumBytes,
        );
      }
      final builder = BytesBuilder(copy: false);
      var completed = 0;
      await for (final chunk in limitRemoteDownloadIdle(response, uri: uri)) {
        cancellation?.throwIfCancelled();
        completed += chunk.length;
        if (completed > maximumBytes) {
          throw RemoteDownloadTooLargeException(
            uri: uri,
            maximumBytes: maximumBytes,
          );
        }
        builder.add(chunk);
        onProgress?.call(completed, declaredLength > 0 ? declaredLength : 0);
      }
      cancellation?.throwIfCancelled();
      final bytes = builder.takeBytes();
      return RemoteDownloadResult(
        statusCode: response.statusCode,
        headers: _dartResponseHeaders(response),
        finalUri: opened.finalUri,
        route: RemoteDownloadRoute.app,
        downloadedBytes: bytes.length,
        bytes: bytes,
      );
    } finally {
      cancellation?._setAbort(null);
      client.close(force: true);
    }
  }

  Future<RemoteDownloadResult> _downloadFileViaApp({
    _PartialTransfer? partial,
    required Uri uri,
    required Map<String, String> headers,
    required File destination,
    required int maximumBytes,
    void Function(int completed, int total)? onProgress,
    RemoteDownloadCancellation? cancellation,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = responseStartTimeout
      ..idleTimeout = remoteDownloadIdleTimeout;
    cancellation?._setAbort(() => client.close(force: true));
    try {
      cancellation?.throwIfCancelled();
      var opened = await _openAppResponse(
        client,
        uri,
        headers,
        partial: partial,
      );
      var response = opened.response;
      var append = false;
      if (partial != null) {
        append =
            response.statusCode == HttpStatus.partialContent &&
            partial.matches(response, opened.finalUri);
        if (!append &&
            partial.offset > 0 &&
            (response.statusCode == HttpStatus.partialContent ||
                response.statusCode == 416)) {
          // A stale or inconsistent range must never be spliced into an APK.
          await response.listen((_) {}).cancel();
          partial.offset = 0;
          partial.etag = null;
          cancellation?.throwIfCancelled();
          opened = await _openAppResponse(
            client,
            uri,
            headers,
            partial: partial,
          );
          response = opened.response;
        }
        if (!append) {
          if (response.statusCode != HttpStatus.ok) {
            throw RemoteDownloadHttpException(
              response.statusCode,
              uri: opened.finalUri,
              headers: _dartResponseHeaders(response),
            );
          }
          partial.remember(response, opened.finalUri);
        }
      }
      final declaredLength = append ? partial!.length : response.contentLength;
      if (declaredLength > maximumBytes) {
        throw RemoteDownloadTooLargeException(
          uri: uri,
          maximumBytes: maximumBytes,
        );
      }
      var completed = append ? partial!.offset : 0;
      if (partial != null) onProgress?.call(completed, declaredLength);
      final output = await destination.open(
        mode: append ? FileMode.append : FileMode.write,
      );
      final chunks = StreamIterator(
        limitRemoteDownloadIdle(response, uri: uri),
      );
      cancellation?._setAbort(() {
        chunks.cancel().ignore();
        client.close(force: true);
      });
      try {
        while (await chunks.moveNext()) {
          cancellation?.throwIfCancelled();
          final chunk = chunks.current;
          completed += chunk.length;
          if (completed > maximumBytes) {
            throw RemoteDownloadTooLargeException(
              uri: uri,
              maximumBytes: maximumBytes,
            );
          }
          // Don't read another network chunk until the file accepts this one.
          // Await open/write directly so disk errors reach the transfer's caller.
          await output.writeFrom(chunk);
          cancellation?.throwIfCancelled();
          onProgress?.call(completed, declaredLength > 0 ? declaredLength : 0);
        }
        cancellation?.throwIfCancelled();
      } finally {
        try {
          await chunks.cancel();
        } finally {
          await output.close();
        }
      }
      if (partial != null &&
          declaredLength >= 0 &&
          completed != declaredLength) {
        throw HttpException('Connection closed while receiving data', uri: uri);
      }
      return RemoteDownloadResult(
        // A validated suffix plus its original prefix is a full response.
        statusCode: append ? HttpStatus.ok : response.statusCode,
        headers: _dartResponseHeaders(response),
        finalUri: opened.finalUri,
        route: RemoteDownloadRoute.app,
        downloadedBytes: completed,
      );
    } finally {
      cancellation?._setAbort(null);
      client.close(force: true);
    }
  }

  Future<RemoteDownloadResult> _fetchBytesViaUnderlying({
    required Uri uri,
    required Map<String, String> headers,
    required int maximumBytes,
    void Function(int completed, int total)? onProgress,
    RemoteDownloadCancellation? cancellation,
  }) async {
    final temp = await createPrivateDownloadTemporaryFile(
      generation: _temporaryFileGeneration++,
    );
    try {
      cancellation?.throwIfCancelled();
      final result = await _downloadFileViaUnderlying(
        uri: uri,
        headers: headers,
        destination: temp,
        maximumBytes: maximumBytes,
        onProgress: onProgress,
        cancellation: cancellation,
      );
      cancellation?.throwIfCancelled();
      final bytes = await temp.exists()
          ? await temp.readAsBytes()
          : Uint8List(0);
      return RemoteDownloadResult(
        statusCode: result.statusCode,
        headers: result.headers,
        finalUri: result.finalUri,
        route: result.route,
        downloadedBytes: result.downloadedBytes,
        bytes: bytes,
      );
    } finally {
      if (await temp.exists()) {
        await temp.delete();
      }
    }
  }

  Future<RemoteDownloadResult> _downloadFileViaUnderlying({
    required Uri uri,
    required Map<String, String> headers,
    required File destination,
    required int maximumBytes,
    void Function(int completed, int total)? onProgress,
    bool reportWhileDownloading = false,
    RemoteDownloadCancellation? cancellation,
  }) async {
    // Android writes each chunk to this attempt's private file before the
    // platform call returns. The response length arrives with the result.
    var observedBytes = 0;
    var statPending = false;
    final progressTimer = reportWhileDownloading && onProgress != null
        ? Timer.periodic(const Duration(milliseconds: 250), (timer) async {
            if (statPending) return;
            statPending = true;
            final stat = await destination.stat();
            statPending = false;
            if (!timer.isActive || stat.size <= observedBytes) return;
            observedBytes = stat.size;
            onProgress(observedBytes, 0);
          })
        : null;
    final Map<String, dynamic> native;
    try {
      cancellation?.throwIfCancelled();
      final runtime = SingboxRuntime.instance;
      final download = runtime.downloadUrlOnUnderlyingNetwork(
        uri: uri,
        headers: headers,
        destinationPath: destination.path,
        maxBytes: maximumBytes,
        responseStartTimeout: responseStartTimeout,
        idleTimeout: remoteDownloadIdleTimeout,
      );
      cancellation?._setAbort(() {
        unawaited(
          runtime.cancelUnderlyingNetworkDownload(destination.path).catchError((
            Object error,
          ) {
            AppLogStore.warning(
              'remote download',
              'Could not cancel native transfer: $error',
            );
          }),
        );
      });
      native = await download;
    } finally {
      cancellation?._setAbort(null);
      progressTimer?.cancel();
    }
    final downloadedBytes = (native['downloadedBytes'] as num?)?.toInt() ?? 0;
    onProgress?.call(downloadedBytes, downloadedBytes);
    return RemoteDownloadResult(
      statusCode: (native['statusCode'] as num?)?.toInt() ?? 0,
      headers: <String, String>{
        for (final entry in (native['headers'] as Map? ?? const {}).entries)
          entry.key.toString().toLowerCase(): entry.value.toString(),
      },
      finalUri: Uri.tryParse(native['finalUrl']?.toString() ?? '') ?? uri,
      route: RemoteDownloadRoute.underlying,
      downloadedBytes: downloadedBytes,
    );
  }

  Future<({HttpClientResponse response, Uri finalUri})> _openAppResponse(
    HttpClient client,
    Uri initialUri,
    Map<String, String> initialHeaders, {
    _PartialTransfer? partial,
  }) async {
    var uri = initialUri;
    var headers = Map<String, String>.from(initialHeaders);
    for (var redirectCount = 0; ; redirectCount++) {
      _validateRemoteUri(uri);
      final request = await awaitRemoteDownload(
        client.getUrl(uri),
        uri: uri,
        phase: RemoteDownloadTimeoutPhase.connecting,
        timeout: responseStartTimeout,
      );
      request.followRedirects = false;
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      if (partial != null) {
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        // Follow fresh GitHub redirects but only send the validator to the
        // origin that supplied it.
        if (partial.offset > 0 && _sameOrigin(partial.origin!, uri)) {
          request.headers.set(
            HttpHeaders.rangeHeader,
            'bytes=${partial.offset}-',
          );
          request.headers.set(HttpHeaders.ifRangeHeader, partial.etag!);
        }
      }
      final response = await awaitRemoteDownload(
        request.close(),
        uri: uri,
        phase: RemoteDownloadTimeoutPhase.awaitingResponse,
        timeout: responseStartTimeout,
      );
      if (!_redirectStatusCodes.contains(response.statusCode)) {
        return (response: response, finalUri: uri);
      }
      if (redirectCount >= _maxRedirects) {
        throw HttpException('Too many remote download redirects', uri: uri);
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null || location.trim().isEmpty) {
        throw HttpException('Remote redirect has no Location header', uri: uri);
      }
      final redirectedUri = uri.resolve(location.trim());
      if (uri.scheme.toLowerCase() == 'https' &&
          redirectedUri.scheme.toLowerCase() == 'http') {
        throw HttpException(
          'HTTPS to HTTP remote redirect is not allowed',
          uri: redirectedUri,
        );
      }
      if (!_sameOrigin(uri, redirectedUri)) {
        headers = <String, String>{
          for (final entry in headers.entries)
            if (_safeCrossOriginHeader(entry.key)) entry.key: entry.value,
        };
      }
      // A redirect's body is irrelevant and may never finish. Discard it
      // rather than waiting beyond the response/idle deadlines for the next hop.
      await response.listen((_) {}).cancel();
      uri = redirectedUri;
    }
  }

  static Map<String, String> _dartResponseHeaders(HttpClientResponse response) {
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(', ');
    });
    return headers;
  }

  static void _validateRemoteUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      throw HttpException('Only HTTP and HTTPS URLs are supported', uri: uri);
    }
    if (scheme == 'https' || _literalLoopbackHost(uri.host)) {
      return;
    }
    throw HttpException(
      'Remote downloads must use HTTPS outside the local device',
      uri: uri,
    );
  }

  static bool _literalLoopbackHost(String host) {
    final value = host.trim().toLowerCase();
    return value == 'localhost' || value == '127.0.0.1' || value == '::1';
  }

  static bool _safeCrossOriginHeader(String name) {
    final normalized = name.toLowerCase();
    return normalized == 'user-agent' || normalized == 'accept';
  }

  static bool _sameOrigin(Uri first, Uri second) {
    return first.scheme.toLowerCase() == second.scheme.toLowerCase() &&
        first.host.toLowerCase() == second.host.toLowerCase() &&
        first.port == second.port;
  }
}
