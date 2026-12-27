import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/core/network/vpn_aware_remote_download.dart';

void main() {
  test(
    'an unwritable attempt fails promptly without publishing an APK',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'remote-unwritable-',
      );
      final destination = File('${directory.path}/asset');
      await destination.writeAsString('original');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
        await directory.delete(recursive: true);
      });
      server.listen((request) async {
        request.response.bufferOutput = false;
        try {
          request.response.add([1]);
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 60));
          request.response.add([2]);
          await request.response.close();
        } on IOException {
          // The attempt can fail while the server is still sending.
        }
      });
      final outside = Zone.current;
      final download = IOOverrides.runZoned(
        () => VpnAwareRemoteDownloader.instance.downloadToFile(
          uri: Uri.parse('http://127.0.0.1:${server.port}/asset'),
          destinationPath: destination.path,
          maximumBytes: 16,
        ),
        createFile: (path) => outside.run(() {
          if (path.contains('.attempt-')) Directory(path).createSync();
          return File(path);
        }),
      );
      await expectLater(
        download.timeout(const Duration(seconds: 3)),
        throwsA(isA<FileSystemException>()),
      );
      expect(await destination.readAsString(), 'original');
    },
  );

  for (final outcome in ['complete', 'cancel', 'write failure']) {
    test('slow APK writer bounds pending bytes: $outcome', () async {
      final directory = await Directory.systemTemp.createTemp(
        'remote-slow-writer-',
      );
      final destination = File('${directory.path}/asset');
      await destination.writeAsString('original');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final block = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 17);
      final length = block.length * 48;
      final gate = _WriteGate();
      addTearDown(() async {
        if (!gate.release.isCompleted) gate.release.complete();
        await server.close(force: true);
        await directory.delete(recursive: true);
      });
      server.listen((request) async {
        request.response.contentLength = length;
        try {
          for (var i = 0; i < 48; i++) {
            request.response.add(block);
            await request.response.flush();
          }
          await request.response.close();
        } on IOException {
          // The client may cancel the connection while the writer is blocked.
        }
      });
      final outer = Zone.current;
      final cancellation = RemoteDownloadCancellation();
      final progress = <int>[];
      final download = IOOverrides.runZoned(
        () => VpnAwareRemoteDownloader.instance.downloadToFile(
          uri: Uri.parse('http://127.0.0.1:${server.port}/asset'),
          destinationPath: destination.path,
          maximumBytes: length,
          cancellation: cancellation,
          onProgress: (completed, _) => progress.add(completed),
        ),
        createFile: (path) {
          final file = outer.run(() => File(path));
          if (!path.contains('.attempt-')) return file;
          return _SlowFile(
            file,
            (inner) => _GatedWriter(
              inner,
              gate,
              failWrite: outcome == 'write failure',
            ),
          );
        },
      ).then<Object>((result) => result, onError: (Object error) => error);

      await gate.entered.future.timeout(const Duration(seconds: 5));
      final queuedWhenBlocked = gate.queued;
      final reportedBeforeWrite = progress.where((n) => n > 0).toList();
      if (outcome == 'cancel') cancellation.cancel();
      gate.release.complete();
      final result = await download.timeout(const Duration(seconds: 5));
      expect(queuedWhenBlocked, lessThanOrEqualTo(gate.largestChunk));
      expect(gate.peak, lessThanOrEqualTo(gate.largestChunk));
      expect(gate.closes, 1);
      expect(reportedBeforeWrite, isEmpty);
      if (outcome == 'complete') {
        expect(result, isA<RemoteDownloadResult>());
        expect(await destination.length(), length);
        expect((await destination.readAsBytes()).every((b) => b == 17), isTrue);
      } else {
        expect(progress.where((n) => n > 0), isEmpty);
        expect(
          result,
          outcome == 'cancel'
              ? isA<RemoteDownloadCancelled>()
              : isA<FileSystemException>(),
        );
        expect(await destination.readAsString(), 'original');
      }
      expect(await directory.list().length, 1);
    });
  }
  for (final toFile in [false, true]) {
    test('follows redirect without waiting for body (file=$toFile)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final release = Completer<void>();
      final directory = await Directory.systemTemp.createTemp(
        'remote-redirect-',
      );
      final cancellation = RemoteDownloadCancellation();
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        cancellation.cancel();
        await server.close(force: true);
        await directory.delete(recursive: true);
      });
      server.listen((request) async {
        if (request.uri.path == '/redirect') {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(HttpHeaders.locationHeader, '/asset');
          request.response.bufferOutput = false;
          request.response.contentLength = 100;
          request.response.add([1]);
          await request.response.flush();
          await release.future;
          try {
            request.response.add(List<int>.filled(99, 0));
            await request.response.close();
          } catch (_) {
            // Expected when the client discards the redirect body.
          }
        } else {
          request.response.write('ok');
          await request.response.close();
        }
      });
      final uri = Uri.parse('http://127.0.0.1:${server.port}/redirect');
      final destination = '${directory.path}${Platform.pathSeparator}asset';
      final downloader = VpnAwareRemoteDownloader.instance;
      final result = toFile
          ? downloader.downloadToFile(
              uri: uri,
              destinationPath: destination,
              maximumBytes: 1024,
              cancellation: cancellation,
            )
          : downloader.fetchBytes(uri: uri, maximumBytes: 1024);
      final response = await result.timeout(const Duration(seconds: 3));
      expect(response.statusCode, HttpStatus.ok);
      expect(response.finalUri.path, '/asset');
      expect(release.isCompleted, isFalse);
      expect(
        toFile
            ? await File(destination).readAsString()
            : String.fromCharCodes(response.bytes!),
        'ok',
      );
    });
  }

  test(
    'overall byte-fetch timeout closes the active response stream',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <Socket>[];
      final responded = Completer<void>();
      final disconnected = Completer<void>();
      addTearDown(() async {
        for (final socket in sockets) {
          socket.destroy();
        }
        await server.close();
      });
      server.listen((socket) {
        sockets.add(socket);
        socket.listen(
          (_) {
            if (responded.isCompleted) return;
            socket.write(
              'HTTP/1.1 200 OK\r\n'
              'Content-Length: 100\r\nConnection: keep-alive\r\n\r\na',
            );
            responded.complete();
          },
          onDone: () {
            if (!disconnected.isCompleted) disconnected.complete();
          },
          onError: (Object _) {
            if (!disconnected.isCompleted) disconnected.complete();
          },
        );
      });
      final progress = <int>[];
      await expectLater(
        VpnAwareRemoteDownloader.instance.fetchBytes(
          uri: Uri.parse('http://127.0.0.1:${server.port}/asset'),
          maximumBytes: 1024,
          overallTimeout: const Duration(seconds: 1),
          onProgress: (completed, _) => progress.add(completed),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(responded.isCompleted, isTrue);
      expect(progress, contains(1));
      await disconnected.future.timeout(const Duration(seconds: 3));
      expect(sockets, hasLength(1));
    },
  );

  test('preserves HTTP 502 when fallback ends with a socket error', () async {
    final error = RemoteDownloadHttpException(
      502,
      uri: Uri.parse('https://provider.test/secret'),
    );
    await expectLater(
      runRemoteDownloadRouteAttemptsForTest<String>(
        routes: const [RemoteDownloadRoute.app, RemoteDownloadRoute.underlying],
        attempt: (route) async {
          if (route == RemoteDownloadRoute.app) throw error;
          throw const SocketException('Socket closed');
        },
      ),
      throwsA(same(error)),
    );
  });

  test('does not retry HTTP 429 on another route', () async {
    var calls = 0;
    await expectLater(
      runRemoteDownloadRouteAttemptsForTest<String>(
        routes: const [RemoteDownloadRoute.app, RemoteDownloadRoute.underlying],
        attempt: (_) async {
          calls++;
          throw RemoteDownloadHttpException(
            429,
            uri: Uri.parse('https://provider.test'),
          );
        },
      ),
      throwsA(isA<RemoteDownloadHttpException>()),
    );
    expect(calls, 1);
  });
  test(
    'underlying downloads stage bytes in the private temporary directory',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'etonify-private-download-test-',
      );
      try {
        final file = await createPrivateDownloadTemporaryFile(
          generation: 7,
          temporaryDirectoryProvider: () async => root,
          processIdentifier: 42,
          timestamp: DateTime.fromMicrosecondsSinceEpoch(123456),
        );

        expect(file.parent.absolute.path, root.absolute.path);
        expect(file.path, endsWith('etonify-remote-42-123456-7.tmp'));
        expect(file.existsSync(), isFalse);
      } finally {
        await root.delete(recursive: true);
      }
    },
  );

  test('capability cache retries after a failed read', () async {
    final cache = RetryableFutureCache<bool>();
    var reads = 0;

    Future<bool> load() async {
      reads++;
      if (reads == 1) {
        throw StateError('native bridge is not ready');
      }
      return true;
    }

    await expectLater(
      cache.resolve(load: load, timeout: const Duration(seconds: 1)),
      throwsStateError,
    );
    expect(
      await cache.resolve(load: load, timeout: const Duration(seconds: 1)),
      isTrue,
    );
    expect(reads, 2);
  });

  test('capability cache retries after a timed out read', () async {
    final cache = RetryableFutureCache<bool>();
    var reads = 0;

    Future<bool> load() {
      reads++;
      return reads == 1 ? Completer<bool>().future : Future<bool>.value(true);
    }

    await expectLater(
      cache.resolve(load: load, timeout: const Duration(milliseconds: 1)),
      throwsA(isA<TimeoutException>()),
    );
    expect(
      await cache.resolve(load: load, timeout: const Duration(seconds: 1)),
      isTrue,
    );
    expect(reads, 2);
  });

  test(
    'Android keeps the system route before physical fallback when Etonify VPN is off',
    () {
      expect(
        remoteDownloadRouteOrderForTest(android: true, vpnActive: false),
        const <RemoteDownloadRoute>[
          RemoteDownloadRoute.app,
          RemoteDownloadRoute.underlying,
        ],
      );
    },
  );

  test('VPN-off system route failure uses physical fallback', () async {
    final attempted = <RemoteDownloadRoute>[];

    await expectLater(
      runRemoteDownloadRouteAttemptsForTest<void>(
        routes: remoteDownloadRouteOrderForTest(
          android: true,
          vpnActive: false,
        ),
        attempt: (route) async {
          attempted.add(route);
          throw const FormatException('network route unavailable');
        },
      ),
      throwsA(isA<FormatException>()),
    );

    expect(attempted, const <RemoteDownloadRoute>[
      RemoteDownloadRoute.app,
      RemoteDownloadRoute.underlying,
    ]);
  });

  test('Android tries the VPN route before physical fallback when active', () {
    expect(
      remoteDownloadRouteOrderForTest(android: true, vpnActive: true),
      const <RemoteDownloadRoute>[
        RemoteDownloadRoute.app,
        RemoteDownloadRoute.underlying,
      ],
    );
  });

  test('supported core uses the selected outbound without an app detour', () {
    expect(
      remoteDownloadRouteOrderForTest(
        android: true,
        vpnActive: true,
        supportsOutboundFetch: true,
      ),
      const <RemoteDownloadRoute>[
        RemoteDownloadRoute.outbound,
        RemoteDownloadRoute.underlying,
      ],
    );
  });

  test('large responses retain a streaming app fallback', () {
    expect(
      remoteDownloadRouteOrderForTest(
        android: true,
        vpnActive: true,
        supportsOutboundFetch: true,
        requiresAppFallback: true,
      ),
      const <RemoteDownloadRoute>[
        RemoteDownloadRoute.outbound,
        RemoteDownloadRoute.app,
        RemoteDownloadRoute.underlying,
      ],
    );
  });

  test('unknown Android VPN state preserves tunnel-first routing', () {
    expect(
      remoteDownloadRouteOrderForTest(android: true, vpnActive: null),
      const <RemoteDownloadRoute>[
        RemoteDownloadRoute.app,
        RemoteDownloadRoute.underlying,
      ],
    );
  });

  test('non-Android platforms use their regular network route', () {
    expect(
      remoteDownloadRouteOrderForTest(android: false, vpnActive: false),
      const <RemoteDownloadRoute>[RemoteDownloadRoute.app],
    );
  });

  test('physical network is used only after the app route fails', () async {
    final attempted = <RemoteDownloadRoute>[];
    final notifications = <(RemoteDownloadRoute, bool)>[];

    final result = await runRemoteDownloadRouteAttemptsForTest<String>(
      routes: const <RemoteDownloadRoute>[
        RemoteDownloadRoute.app,
        RemoteDownloadRoute.underlying,
      ],
      onAttempt: (route, isFallback) {
        notifications.add((route, isFallback));
      },
      attempt: (route) async {
        attempted.add(route);
        if (route == RemoteDownloadRoute.app) {
          throw const FormatException('tunnel unavailable');
        }
        return 'physical network';
      },
    );

    expect(result, 'physical network');
    expect(attempted, const <RemoteDownloadRoute>[
      RemoteDownloadRoute.app,
      RemoteDownloadRoute.underlying,
    ]);
    expect(notifications, const <(RemoteDownloadRoute, bool)>[
      (RemoteDownloadRoute.app, false),
      (RemoteDownloadRoute.underlying, true),
    ]);
  });

  test('successful VPN route does not touch the physical network', () async {
    final attempted = <RemoteDownloadRoute>[];

    final result = await runRemoteDownloadRouteAttemptsForTest<String>(
      routes: const <RemoteDownloadRoute>[
        RemoteDownloadRoute.app,
        RemoteDownloadRoute.underlying,
      ],
      attempt: (route) async {
        attempted.add(route);
        return 'tunnel';
      },
    );

    expect(result, 'tunnel');
    expect(attempted, const <RemoteDownloadRoute>[RemoteDownloadRoute.app]);
  });

  test('fallback starts only after the previous route terminates', () async {
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    var fallbackStarted = false;

    final result = runRemoteDownloadRouteAttemptsForTest<String>(
      routes: const <RemoteDownloadRoute>[
        RemoteDownloadRoute.outbound,
        RemoteDownloadRoute.underlying,
      ],
      attempt: (route) async {
        if (route == RemoteDownloadRoute.outbound) {
          firstStarted.complete();
          await releaseFirst.future;
          throw const FormatException('outbound failed');
        }
        fallbackStarted = true;
        return 'physical';
      },
    );

    await firstStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(fallbackStarted, isFalse);
    releaseFirst.complete();
    expect(await result, 'physical');
    expect(fallbackStarted, isTrue);
  });
}

// Intercept only the attempt writer. All HTTP, rename, cleanup and cancellation
// still use the downloader's public file entry point.
class _SlowFile implements File {
  _SlowFile(this.file, this.wrap);
  final File file;
  final RandomAccessFile Function(RandomAccessFile) wrap;
  @override
  String get path => file.path;
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      wrap(await file.open(mode: mode));
  @override
  Future<bool> exists() => file.exists();
  @override
  Future<File> rename(String path) => file.rename(path);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _WriteGate {
  final entered = Completer<void>(), release = Completer<void>();
  int queued = 0, peak = 0, largestChunk = 0, closes = 0;
}

class _GatedWriter implements RandomAccessFile {
  _GatedWriter(this.inner, this.gate, {required this.failWrite});
  final RandomAccessFile inner;
  final _WriteGate gate;
  final bool failWrite;
  @override
  Future<RandomAccessFile> writeFrom(
    List<int> data, [
    int start = 0,
    int? end,
  ]) async {
    final size = (end ?? data.length) - start;
    gate.queued += size;
    if (gate.queued > gate.peak) gate.peak = gate.queued;
    if (size > gate.largestChunk) gate.largestChunk = size;
    if (!gate.entered.isCompleted) gate.entered.complete();
    try {
      await gate.release.future;
      if (failWrite) throw const FileSystemException('simulated disk error');
      await inner.writeFrom(data, start, end);
      return this;
    } finally {
      gate.queued -= size;
    }
  }

  @override
  Future<void> close() async {
    gate.closes++;
    await inner.close();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
