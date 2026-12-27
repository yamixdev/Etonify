import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:hive_ce/hive.dart';
import 'package:meow_client/data/local/secure_hive_storage.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/subscription.dart';

/// Recoverable runtime observations, not the user-owned subscription payload.
/// A bounded number of stable buckets avoids both per-proxy Hive keys and
/// rewriting a full profile when just one measurement changes.
class SubscriptionRuntimeCache {
  SubscriptionRuntimeCache(this.name, {required this.onOpen});

  final String name;
  final void Function() onOpen;
  LazyBox<dynamic>? _box;
  Future<LazyBox<dynamic>>? _opening;
  // Keep the all-profile hydration path bounded as well: too many tiny
  // records add one seek/authentication per bucket on every cold read.
  // Part of the box format. Change only with a new box name and migration.
  static const bucketCount = 32;

  static int bucketFor(String tag) =>
      sha256.convert(utf8.encode(tag)).bytes.first % bucketCount;

  static String _prefix(String id) =>
      sha256.convert(utf8.encode(id)).toString();

  Future<LazyBox<dynamic>> open() async {
    final opened = _box;
    if (opened?.isOpen == true) return opened!;
    if (_opening != null) return _opening!;
    final opening = Hive.openLazyBox<dynamic>(
      name,
      encryptionCipher: SecureHiveStorage.cipher,
      crashRecovery: !Platform.isWindows,
    );
    _opening = opening;
    try {
      final box = await opening;
      _box = box;
      onOpen();
      return box;
    } finally {
      _opening = null;
    }
  }

  Future<void> prepare() async {
    try {
      // Do not create two optional stores during a clean startup. The
      // first runtime observation opens its box on demand.
      if (await Hive.boxExists(name)) await open();
    } catch (error) {
      _log(error);
    }
  }

  /// On writes, return all values in the touched buckets for the merge. A
  /// failed write-side read must not turn a bucket into an empty replacement.
  Future<Map<String, dynamic>> read(
    Subscription profile, {
    Iterable<String>? tags,
  }) async {
    final writing = tags != null;
    final box = writing ? await open() : _box;
    if (box?.isOpen != true) return {};
    final prefix = _prefix(profile.id);
    final buckets =
        tags?.map(bucketFor).toSet() ?? Iterable<int>.generate(bucketCount);
    final values = <String, dynamic>{};
    for (final bucket in buckets) {
      final key = '$prefix:$bucket';
      if (!box!.containsKey(key)) continue;
      try {
        final record = await box.get(key);
        if (record is Map &&
            record['payloadRevision'] == profile.payloadRevision &&
            record['payloadGeneration'] == profile.payloadGeneration &&
            record['measurements'] is Map) {
          values.addAll(
            Map<String, dynamic>.from(record['measurements'] as Map),
          );
        }
      } catch (error) {
        if (writing) rethrow;
        // A bad optional cache bucket cannot block a usable subscription.
        _log(error);
      }
    }
    return values;
  }

  /// [stored] includes the complete touched buckets read under the caller's
  /// per-profile lock. Write only buckets containing actual updates.
  Future<void> write(
    Subscription profile,
    Map<String, dynamic> stored,
    Map<String, dynamic> updates,
  ) async {
    if (updates.isEmpty) return;
    final box = await open();
    final prefix = _prefix(profile.id);
    final buckets = <int, Map<String, dynamic>>{};
    for (final entry in updates.entries) {
      buckets.putIfAbsent(bucketFor(entry.key), () => {})[entry.key] =
          entry.value;
    }
    for (final entry in stored.entries) {
      buckets[bucketFor(entry.key)]?.putIfAbsent(entry.key, () => entry.value);
    }
    await box.putAll({
      for (final entry in buckets.entries)
        '$prefix:${entry.key}': {
          'payloadRevision': profile.payloadRevision,
          'payloadGeneration': profile.payloadGeneration,
          'measurements': entry.value,
        },
    });
  }

  Future<void> flush() async => (await open()).flush();

  Future<void> remove(String id) async {
    final box = _box;
    if (box?.isOpen != true) return;
    final prefix = _prefix(id);
    try {
      final keys = [
        for (var bucket = 0; bucket < bucketCount; bucket++)
          if (box!.containsKey('$prefix:$bucket')) '$prefix:$bucket',
      ];
      if (keys.isEmpty) return;
      await box!.deleteAll(keys);
      await box.flush();
    } catch (error) {
      _log(error);
    }
  }

  Future<void> clear() async {
    final box = _box;
    if (box?.isOpen != true) return;
    try {
      await box!.clear();
      await box.flush();
    } catch (error) {
      _log(error);
    }
  }

  Future<void> close() async {
    try {
      await _opening;
      if (_box?.isOpen == true) await _box!.close();
    } catch (error) {
      _log(error);
    } finally {
      _box = null;
    }
  }

  void _log(Object error) => AppLogStore.warning(
    'subscription storage',
    'Runtime cache $name unavailable: ${error.runtimeType}',
  );
}
