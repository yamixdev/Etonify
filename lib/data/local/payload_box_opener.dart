import 'dart:async';
import 'dart:math' as math;
import 'package:hive_ce/hive.dart';
import 'dart:io';
import 'package:meow_client/logging/app_log_store.dart';

/// Opens the encrypted payload box lazily.
///
/// LazyBox reads only the binary key-offset index into memory upon opening,
/// deferring decryption and memory allocation for each multi-megabyte payload
/// until its specific key is requested.
Future<LazyBox<dynamic>> openPayloadBox({
  required String name,
  required HiveCipher? cipher,
  int compactionByteBudget = 4 * 1024 * 1024,
  Duration compactionIdleDelay = const Duration(seconds: 2),
}) async {
  if (Hive.isBoxOpen(name)) return Hive.lazyBox<dynamic>(name);

  final watch = Stopwatch()..start();
  final compaction = _PayloadCompactionBudget(
    compactionByteBudget,
    compactionIdleDelay,
  );
  final box = await Hive.openLazyBox<dynamic>(
    name,
    encryptionCipher: cipher,
    crashRecovery: !Platform.isWindows,
    compactionStrategy: compaction.afterWrite,
  );
  await compaction.attach(box);
  final elapsedMs = watch.elapsedMilliseconds;
  AppLogStore.info(
    'storage metrics',
    'payloadOpenMs=$elapsedMs entries=${box.length}',
  );
  return box;
}

/// Payload entries can be megabytes long. Hive's generic default waits for
/// many obsolete entries, which is unsuitable for a handful of big profiles.
bool shouldCompactPayloadBox(int entries, int deletedEntries) =>
    deletedEntries >= 2 && deletedEntries >= entries;

/// Hive's count policy misses a large obsolete frame among many tiny entries.
/// Use physical growth as a conservative proxy for obsolete bytes, with a
/// relative threshold for large boxes. Never scan/decrypt live values to
/// calculate their sizes or change Hive's crash recovery/flush behavior.
class _PayloadCompactionBudget {
  _PayloadCompactionBudget(this.byteBudget, this.idleDelay);

  final int byteBudget;
  final Duration idleDelay;
  LazyBox<dynamic>? _box;
  Timer? _timer;
  int? _baseline;
  int _generation = 0;
  bool _running = false;
  bool _uncleanBaseline = true;

  Future<void> attach(LazyBox<dynamic> box) async {
    _box = box;
    // Hive closes this stream with the box. Cancel pending maintenance rather
    // than retaining a box or touching a reopened file through a stale handle.
    box.watch().listen(
      (_) {},
      onDone: () {
        _timer?.cancel();
        _generation++;
        _box = null;
      },
    );
    _baseline = await _fileLength(box);
    if (box.isOpen && (_baseline ?? 0) >= byteBudget && _generation == 0) {
      // Old sessions may have left obsolete large frames without crossing
      // the count threshold. Hive's compact() is a no-op on a clean box.
      _schedule(_generation, null);
    }
  }

  bool afterWrite(int entries, int deletedEntries) {
    _timer?.cancel();
    final generation = ++_generation;
    if (_running) return false;
    if (shouldCompactPayloadBox(entries, deletedEntries)) {
      // Preserve the established count fallback, letting Hive perform it in
      // the original write path.
      _uncleanBaseline = false;
      return true;
    }
    _schedule(generation, deletedEntries);
    return false;
  }

  void _schedule(int generation, int? deletedEntries) {
    _timer = Timer(idleDelay, () {
      unawaited(_onIdle(generation, deletedEntries));
    });
  }

  Future<int?> _fileLength(LazyBox<dynamic> box) async {
    final path = box.path;
    if (path == null) return null;
    try {
      return await File(path).length();
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _onIdle(int generation, int? deletedEntries) async {
    final box = _box;
    if (box == null || !box.isOpen || generation != _generation) return;
    final length = await _fileLength(box);
    if (length == null || !box.isOpen || generation != _generation) return;
    final baseline = _baseline ?? length;
    final grew = length - baseline;
    if (deletedEntries == 0 || grew < 0) {
      _baseline = length;
      return;
    }
    // Existing boxes may already contain obsolete bytes from a previous
    // session; permit one check for these when writes leave the box dirty.
    final unknownOldBytes =
        _uncleanBaseline &&
        (deletedEntries == null || deletedEntries >= 2) &&
        length >= byteBudget;
    if (!unknownOldBytes && grew < math.max(byteBudget, baseline ~/ 4)) return;
    _uncleanBaseline = false;
    _running = true;
    try {
      await box.compact();
      _baseline = await _fileLength(box);
    } catch (error) {
      // Optional maintenance must not interfere with ordinary durable writes.
      AppLogStore.warning(
        'storage metrics',
        'Deferred payload compaction failed: ${error.runtimeType}',
      );
    } finally {
      _running = false;
    }
  }
}
