import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:hive_ce/hive.dart';
import 'package:meow_client/app/bounded_task_runner.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/data/local/hive_storage_diagnostics.dart';
import 'package:meow_client/data/local/payload_box_opener.dart';
import 'package:meow_client/data/local/secure_hive_storage.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';

import 'package:meow_client/data/subscription/location_aliases.dart';
import 'package:meow_client/data/subscription/outbound_schema.dart';
import 'package:meow_client/data/subscription/parsers/xray_finalmask.dart';
import 'package:meow_client/data/subscription/subscription_failure.dart';
import 'package:meow_client/data/subscription/subscription_fetcher.dart';
import 'package:meow_client/data/subscription/subscription_parser.dart';
import 'package:meow_client/data/subscription/subscription_payload_decode_policy.dart';
import 'package:meow_client/data/subscription/subscription_runtime_cache.dart';
import 'package:meow_client/data/subscription/subscription_sources.dart';

class SubscriptionImportResult {
  const SubscriptionImportResult({
    required this.subscription,
    this.warning,
    this.alreadyAdded = false,
  });

  final Subscription subscription;
  final Object? warning;
  final bool alreadyAdded;

  bool get hasWarning => warning != null;
}

enum LocalListAddResult { added, alreadyAdded, unavailable }

typedef _RefreshedSourceContent = ({
  String rawContent,
  SubscriptionInfo info,
  List<Outbound> outbounds,
  List<SubscriptionGroup> groups,
});

class _ProfileRuntimeState {
  Object snapshotVersion = Object();
}

typedef _PayloadWithRuntime = ({
  Object payload,
  Map<dynamic, dynamic> pings,
  Map<String, dynamic> locations,
});

/// Hive-based persistent store for subscriptions.
///
/// Subscription metadata and heavy payload are stored separately so list UIs
/// can load fast without decoding large outbound collections.
class SubscriptionStore {
  static const _lagomWhitelistDetourTag = 'whitelist';
  static const _lagomWhitelistProxySourceTag = 'proxy-whitelist';
  static const _defaultRemoteOperationTimeout = Duration(seconds: 90);

  SubscriptionStore._();

  static const _metaBoxName = 'subscriptions_secure_v1';
  static const _payloadBoxName = 'subscription_payloads_secure_v1';
  static const _latestPingsBoxName = 'subscription_latest_pings_secure_v1';
  static const _payloadJournalBoxName = 'subscription_write_journal_secure_v1';
  static const _legacyMetaBoxName = 'subscriptions';
  static const _legacyPayloadBoxName = 'subscription_payloads';
  static const _legacySummaryBoxName = 'subscription_summaries';
  static const _storageSchemaVersionKey = '__etonify_storage_schema_version__';
  static const _storageSchemaVersion = 2;
  // Increment when stored Xray profiles need to be parsed with new rules.
  static const _legacyXrayProfileParserVersion = 3;
  static const _providerProfileParserVersion = 9;
  static const _localFileImportScheme = 'meow-file';
  static Box<dynamic>? _metaBox;
  static LazyBox<dynamic>? _payloadBox;
  static LazyBox<dynamic>? _latestPingsBox;
  static LazyBox<dynamic>? _payloadJournalBox;
  static final Map<String, Map<dynamic, dynamic>> _pendingPayloadRecovery = {};
  static Future<void>? _payloadInitialization;
  static Future<LazyBox<dynamic>>? _latestPingsInitialization;
  static bool _payloadMigrationRequired = false;
  static final Map<String, Future<void>> _subscriptionWriteLocks =
      <String, Future<void>>{};
  static final _providerProfileMigrations = <String, Future<Subscription>>{};
  static final _checkedProviderProfileRevisions = <String, String>{};
  static final Map<
    String,
    ({Future<Subscription> future, String? requestRevision})
  >
  _refreshesInFlight = {};
  static final Map<String, int> _refreshGenerations = {};
  static int _nextRefreshGeneration = 0;
  static final _profileRuntimeStates = <String, _ProfileRuntimeState>{};
  static final _profileSnapshotVersions = Expando<Object>();
  static final _locationCache = SubscriptionRuntimeCache(
    'subscription_location_blocks_secure_v1',
    onOpen: _invalidateRuntimeSnapshots,
  );
  static final _pingCache = SubscriptionRuntimeCache(
    'subscription_latest_ping_blocks_secure_v2',
    onOpen: _invalidateRuntimeSnapshots,
  );

  static void _invalidateRuntimeSnapshots() {
    for (final state in _profileRuntimeStates.values) {
      state.snapshotVersion = Object();
    }
  }

  // ─────────────────── Lifecycle ───────────────────

  /// Opens subscription storage.
  ///
  /// Most callers need both boxes and keep the default [openPayload] value.
  /// Startup uses [initForBootstrap] instead: it opens only compact metadata,
  /// allowing the first screen to appear before encrypted multi-megabyte
  /// subscription payloads are mapped into Hive.
  static Future<void> init({bool openPayload = true}) async {
    if (_metaBox?.isOpen != true || _payloadJournalBox?.isOpen != true) {
      _metaBox = null;
      await _openMetadataBox();
    }
    if (openPayload || _payloadMigrationRequired) {
      await ensurePayloadReady();
    }
  }

  /// Prepares only the small metadata box for the application bootstrap.
  static Future<void> initForBootstrap() => init(openPayload: false);

  /// Opens the heavy encrypted payload box exactly once.
  ///
  /// All runtime/config callers await this before reading proxy definitions.
  /// Multiple requests share one future, so a quick tap on Connect while the
  /// post-frame warm-up is running cannot race the Hive open operation.
  static Future<void> ensurePayloadReady() {
    final pending = _payloadInitialization;
    if (pending != null) {
      return pending;
    }
    if (_payloadBox?.isOpen == true &&
        _payloadJournalBox?.isOpen == true &&
        !_payloadMigrationRequired) {
      return Future<void>.value();
    }
    _payloadBox = null;
    late final Future<void> initialization;
    initialization = _initializePayload().whenComplete(() {
      if (identical(_payloadInitialization, initialization)) {
        _payloadInitialization = null;
      }
    });
    _payloadInitialization = initialization;
    return initialization;
  }

  static Future<void> _initializePayload() async {
    LazyBox<dynamic>? openedPayload;
    try {
      if (_metaBox?.isOpen != true || _payloadJournalBox?.isOpen != true) {
        _metaBox = null;
        await _openMetadataBox();
      }
      await _tryOpenLatestPingsStore();
      await _pingCache.prepare();
      await _locationCache.prepare();
      if (_payloadBox?.isOpen == true) {
        for (final id in <String>{
          ..._payloadJournal.keys.cast<String>(),
          ..._pendingPayloadRecovery.keys,
        }) {
          await _recoverPendingPayloadWrite(id);
        }
        await _runStorageMigrations();
        _payloadMigrationRequired = false;
        return;
      }
      final totalStopwatch = Stopwatch()..start();
      final payloadStopwatch = Stopwatch()..start();
      openedPayload = await openPayloadBox(
        name: _payloadBoxName,
        cipher: SecureHiveStorage.cipher,
      );
      _payloadBox = openedPayload;
      payloadStopwatch.stop();
      for (final id in <String>{
        ..._payloadJournal.keys.cast<String>(),
        ..._pendingPayloadRecovery.keys,
      }) {
        await _recoverPendingPayloadWrite(id);
      }
      await _runStorageMigrations();
      _payloadMigrationRequired = false;
      totalStopwatch.stop();
      await HiveStorageDiagnostics.logBoxOnce(
        label: _payloadBoxName,
        box: openedPayload,
        openElapsed: payloadStopwatch.elapsed,
      );
      AppLogStore.info(
        'storage metrics',
        'subscriptionPayloadStorageReadyMs='
            '${totalStopwatch.elapsedMilliseconds}',
      );
    } catch (error, stackTrace) {
      if (identical(_payloadBox, openedPayload)) {
        _payloadBox = null;
      }
      if (openedPayload?.isOpen == true) {
        try {
          await openedPayload!.close();
        } catch (_) {
          // Preserve the initialization failure; the next attempt will ask
          // Hive for a fresh box instance.
        }
      }
      AppLogStore.error(
        'subscription storage',
        'Failed to initialize Hive subscription payloads: '
            '$error\n$stackTrace',
      );
      rethrow;
    }
  }

  /// Closes subscription storage boxes and releases resources.
  static Future<void> close() async {
    final pending = _payloadInitialization;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {
        // Initialization already logged the original error. Closing remains
        // best-effort and must still release whichever box was opened.
      }
    }
    _payloadInitialization = null;
    if (_payloadBox != null && _payloadBox!.isOpen) {
      await _payloadBox!.close();
    }
    _payloadBox = null;
    try {
      final openingPings = _latestPingsInitialization;
      if (openingPings != null) await openingPings;
      if (_latestPingsBox?.isOpen == true) await _latestPingsBox!.close();
    } catch (error) {
      _logLatestPingsError(error);
    }
    _latestPingsBox = null;
    await _pingCache.close();
    await _locationCache.close();
    if (_payloadJournalBox?.isOpen == true) {
      await _payloadJournalBox!.close();
    }
    _payloadJournalBox = null;
    _pendingPayloadRecovery.clear();
    if (_metaBox != null && _metaBox!.isOpen) {
      await _metaBox!.close();
    }
    _metaBox = null;
    _payloadMigrationRequired = false;
    _subscriptionWriteLocks.clear();
    _refreshesInFlight.clear();
    _refreshGenerations.clear();
    _profileRuntimeStates.clear();
  }

  static Future<void> _openMetadataBox() async {
    final totalStopwatch = Stopwatch()..start();
    try {
      await SecureHiveStorage.init();
      final metaStopwatch = Stopwatch()..start();
      final openedMetadata = Hive.isBoxOpen(_metaBoxName)
          ? Hive.box<dynamic>(_metaBoxName)
          : await Hive.openBox<dynamic>(
              _metaBoxName,
              encryptionCipher: SecureHiveStorage.cipher,
              crashRecovery: !Platform.isWindows,
              compactionStrategy: shouldCompactMetadataBox,
            );
      _payloadJournalBox = await openPayloadBox(
        name: _payloadJournalBoxName,
        cipher: SecureHiveStorage.cipher,
      );
      _metaBox = openedMetadata;
      metaStopwatch.stop();
      totalStopwatch.stop();
      await HiveStorageDiagnostics.logBoxOnce(
        label: _metaBoxName,
        box: _metaBox!,
        openElapsed: metaStopwatch.elapsed,
      );
      AppLogStore.info(
        'storage metrics',
        'subscriptionMetadataStorageReadyMs='
            '${totalStopwatch.elapsedMilliseconds}',
      );
      // Storage schema upgrades move data between the metadata and payload
      // boxes. The bootstrap decides to complete that one-time migration
      // atomically instead of rendering an incomplete legacy profile list.
      final storedVersion =
          (_metaStore.get(_storageSchemaVersionKey) as num?)?.toInt() ?? 0;
      _payloadMigrationRequired =
          storedVersion < _storageSchemaVersion || _payloadJournal.isNotEmpty;
    } catch (error, stackTrace) {
      AppLogStore.error(
        'subscription storage',
        'Failed to initialize Hive subscription metadata: '
            '$error\n$stackTrace',
      );
      rethrow;
    }
  }

  static Future<void> _runStorageMigrations() async {
    final storedVersion =
        (_metaStore.get(_storageSchemaVersionKey) as num?)?.toInt() ?? 0;
    if (storedVersion >= _storageSchemaVersion) {
      return;
    }
    await _migratePlaintextBox(_legacyMetaBoxName, _metaStore);
    await _migratePlaintextBox(_legacyPayloadBoxName, _payloadStore);
    await _migrateLegacyData();
    // Do not rewrite or compact every legacy payload during app startup.
    // Readers accept both formats and each payload is compressed the next time
    // that subscription is saved or refreshed. A bulk rewrite here can keep
    // the bootstrap screen visible for close to a minute on large profiles.
    await _cleanupLegacySummaryBox();
    await _metaStore.put(_storageSchemaVersionKey, _storageSchemaVersion);
    await _metaStore.flush();
  }

  static Future<void> _migratePlaintextBox(
    String legacyName,
    BoxBase<dynamic> secureBox,
  ) async {
    if (!await Hive.boxExists(legacyName)) return;

    final legacyBox = Hive.isBoxOpen(legacyName)
        ? Hive.box<dynamic>(legacyName)
        : await Hive.openBox<dynamic>(legacyName);
    try {
      if (legacyBox.isNotEmpty) {
        final legacyValues = Map<dynamic, dynamic>.from(legacyBox.toMap());
        final missingValues = <dynamic, dynamic>{
          for (final entry in legacyValues.entries)
            if (!secureBox.containsKey(entry.key)) entry.key: entry.value,
        };
        if (missingValues.isNotEmpty) {
          await secureBox.putAll(missingValues);
          await secureBox.flush();
        }
        if (legacyValues.keys.any((key) => !secureBox.containsKey(key))) {
          throw StateError('Encrypted subscription migration was incomplete.');
        }
      }
    } finally {
      await legacyBox.close();
    }

    // Keep plaintext until the authenticated encrypted copy is durable.
    await Hive.deleteBoxFromDisk(legacyName);
  }

  static Box<dynamic> get _metaStore {
    if (_metaBox?.isOpen != true) {
      throw StateError('SubscriptionStore.init() must be awaited first');
    }
    return _metaBox!;
  }

  static LazyBox<dynamic> get _payloadStore {
    if (_payloadBox?.isOpen != true) {
      throw StateError(
        'SubscriptionStore.ensurePayloadReady() must be awaited first',
      );
    }
    return _payloadBox!;
  }

  static Future<LazyBox<dynamic>> _openLatestPingsStore() async {
    final opened = _latestPingsBox;
    if (opened?.isOpen == true) return opened!;
    final pending = _latestPingsInitialization;
    if (pending != null) return pending;
    final opening = Hive.openLazyBox<dynamic>(
      _latestPingsBoxName,
      encryptionCipher: SecureHiveStorage.cipher,
      crashRecovery: !Platform.isWindows,
    );
    _latestPingsInitialization = opening;
    try {
      final box = await opening;
      _latestPingsBox = box;
      _invalidateRuntimeSnapshots();
      return box;
    } finally {
      _latestPingsInitialization = null;
    }
  }

  static Future<void> _tryOpenLatestPingsStore() async {
    try {
      await _openLatestPingsStore();
    } catch (error) {
      _logLatestPingsError(error);
    }
  }

  static void _logLatestPingsError(Object error) => AppLogStore.warning(
    'subscription storage',
    'Latest proxy measurements storage is unavailable: ${error.runtimeType}',
  );

  static LazyBox<dynamic> get _payloadJournal {
    if (_payloadJournalBox?.isOpen != true) {
      throw StateError('Subscription write journal is unavailable');
    }
    return _payloadJournalBox!;
  }

  /// A durable undo record bridges the two Hive boxes. Metadata is the commit
  /// marker; its revision is published only after the payload is flushed.
  static Future<void> _recoverPendingPayloadWrite(String id) async {
    final pending =
        _pendingPayloadRecovery[id] ?? await _payloadJournal.get(id);
    if (pending == null) return;
    if (pending is! Map || pending['newRevision'] is! String) {
      throw StateError('Invalid subscription write journal');
    }
    final metadata = getMetadata(id);
    final payload = await _payloadStore.get(id);
    final committed =
        metadata?.payloadRevision == pending['newRevision'] &&
        payload is List<int> &&
        sha256.convert(payload).toString() == pending['newRevision'];
    if (!committed) {
      final oldMetadata = pending['oldMetadata'];
      // A deletion wins over a pending update. An interrupted initial import
      // has no old metadata either, so neither case may resurrect a profile.
      if (!_metaStore.containsKey(id) || oldMetadata == null) {
        await _payloadStore.delete(id);
        if (metadata != null) await _metaStore.delete(id);
      } else {
        final oldPayload = pending['oldPayload'];
        if (oldPayload == null) {
          await _payloadStore.delete(id);
        } else {
          await _payloadStore.put(id, oldPayload);
        }
        // Preserve intervening metadata-only edits when their payload never
        // changed. Only roll back metadata that claims the uncommitted payload.
        if (metadata == null ||
            metadata.payloadRevision == pending['newRevision']) {
          await _metaStore.put(id, oldMetadata);
        }
      }
    }
    // A matching in-memory revision is not proof of a durable commit: recovery
    // can run because the original flush failed after Hive published the value.
    // Keep the undo record until both halves have been flushed successfully.
    await _payloadStore.flush();
    await _metaStore.flush();
    await _finishPayloadJournalWrite(id, pending);
  }

  static Future<void> _finishPayloadJournalWrite(
    String id,
    Map<dynamic, dynamic> pending,
  ) async {
    // Hive removes the key from memory before flush confirms its deletion.
    // Keep a recovery copy so later writes cannot bypass failed cleanup and
    // change the payload while an old undo record may still exist on disk.
    _pendingPayloadRecovery[id] = pending;
    await _payloadJournal.delete(id);
    await _payloadJournal.flush();
    _pendingPayloadRecovery.remove(id);
  }

  static Future<T> _withSubscriptionWriteLock<T>(
    String id,
    Future<T> Function() action,
  ) async {
    final previous = _subscriptionWriteLocks[id] ?? Future<void>.value();
    late final Future<T> next;
    late final Future<void> queued;
    next = previous
        .catchError((_) {
          // Keep the per-subscription queue alive even if the previous write
          // failed. The next writer must still see the latest committed payload.
        })
        .then((_) async {
          if (_pendingPayloadRecovery.containsKey(id) ||
              (_payloadJournalBox?.isOpen == true &&
                  _payloadJournal.containsKey(id))) {
            await _recoverPendingPayloadWrite(id);
          }
          return action();
        });
    queued = next.then<void>((_) {}, onError: (_) {});
    _subscriptionWriteLocks[id] = queued;
    try {
      return await next;
    } finally {
      if (identical(_subscriptionWriteLocks[id], queued)) {
        unawaited(_subscriptionWriteLocks.remove(id));
      }
    }
  }

  static DateTime _operationDeadline(Duration? timeout) {
    return DateTime.now().add(timeout ?? _defaultRemoteOperationTimeout);
  }

  static Future<T> _withDeadline<T>(
    Future<T> future,
    DateTime deadline,
    String operationName,
  ) {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw TimeoutException('$operationName timed out');
    }
    return future.timeout(
      remaining,
      onTimeout: () =>
          throw TimeoutException('$operationName timed out', remaining),
    );
  }

  static Duration _remainingUntil(DateTime deadline) {
    final remaining = deadline.difference(DateTime.now());
    return remaining <= Duration.zero ? Duration.zero : remaining;
  }

  // ─────────────────── CRUD ───────────────────

  /// Returns all stored subscriptions.
  static Future<List<Subscription>> getAll() async {
    final indexedResults = <({int index, Subscription subscription})>[];
    var index = 0;
    for (final subscription in getAllMetadata()) {
      final snapshot = await get(subscription.id);
      if (snapshot == null) continue;
      indexedResults.add((index: index, subscription: snapshot));
      index++;
    }
    indexedResults.sort((a, b) {
      final left = a.subscription.sortOrder ?? (1 << 30) + a.index;
      final right = b.subscription.sortOrder ?? (1 << 30) + b.index;
      return left.compareTo(right);
    });
    return indexedResults
        .map((entry) => entry.subscription)
        .toList(growable: false);
  }

  /// Loads all complete subscriptions while decoding large payload JSON away
  /// from the UI isolate. Hive values are copied before the worker starts.
  static Future<List<Subscription>> getAllInBackground() async {
    await ensurePayloadReady();
    final metadataSnapshot = <String>[];
    final payloadSnapshot = <String, dynamic>{};
    for (final entry in getAllMetadata()) {
      final snapshot = await _storedSnapshot(entry.id);
      final metadata = snapshot.metadata;
      if (metadata != null) {
        metadataSnapshot.add(_encodeStoredMetadata(metadata));
        if (snapshot.raw != null) payloadSnapshot[metadata.id] = snapshot.raw;
      }
    }
    return Isolate.run(() {
      return _decodeMetadataSnapshot(metadataSnapshot)
          .map((metadata) {
            final raw = payloadSnapshot[metadata.id];
            return raw == null ? metadata : _withPayloadFromRaw(metadata, raw);
          })
          .toList(growable: false);
    }, debugName: 'meow-subscriptions-full');
  }

  /// Returns metadata-only subscriptions without loading raw content/outbounds.
  static List<Subscription> getAllMetadata() {
    return _decodeMetadataSnapshot(_metadataJsonSnapshot());
  }

  /// Copies compact metadata strings from Hive and performs JSON/model decoding
  /// outside the UI isolate.
  static Future<List<Subscription>> getAllMetadataInBackground() async {
    final snapshot = _metadataJsonSnapshot();
    if (snapshot.isEmpty) {
      return const <Subscription>[];
    }
    return Isolate.run(
      () => _decodeMetadataSnapshot(snapshot),
      debugName: 'meow-subscription-metadata',
    );
  }

  static List<String> _metadataJsonSnapshot() {
    final values = <String>[];
    for (final key in _metaStore.keys) {
      if (key == _storageSchemaVersionKey) {
        continue;
      }
      final raw = _metaStore.get(key);
      if (raw is String) {
        values.add(raw);
      }
    }
    return values;
  }

  static List<Subscription> _decodeMetadataSnapshot(List<String> snapshot) {
    final indexedResults = <({int index, Subscription subscription})>[];
    for (var index = 0; index < snapshot.length; index++) {
      try {
        final map = jsonDecode(snapshot[index]) as Map<String, dynamic>;
        indexedResults.add((
          index: index,
          subscription: Subscription.fromMetadataMap(map),
        ));
      } catch (_) {
        // Skip corrupt entries.
      }
    }
    indexedResults.sort((a, b) {
      final left = a.subscription.sortOrder ?? (1 << 30) + a.index;
      final right = b.subscription.sortOrder ?? (1 << 30) + b.index;
      return left.compareTo(right);
    });
    return indexedResults
        .map((entry) => entry.subscription)
        .toList(growable: false);
  }

  /// Gets a single subscription by ID with payload, or null.
  static Future<Subscription?> get(String id) async {
    await ensurePayloadReady();
    final subscription = await _withSubscriptionWriteLock(
      id,
      () => _getUnlocked(id),
    );
    return subscription == null ? null : _migrateProviderProfiles(subscription);
  }

  /// Only callers already holding the per-profile lock may use this reader.
  static Future<Subscription?> _getUnlocked(String id) async {
    final metadata = getMetadata(id);
    if (metadata == null) return null;
    final raw = await _payloadWithLatestPings(metadata);
    if (raw == null) return metadata;
    if (_isLargePayload(raw, metadata)) {
      return Isolate.run(
        () => _withPayloadFromRaw(metadata, raw),
        debugName: 'meow-subscription-locked-read',
      );
    }
    return _withPayloadFromRaw(metadata, raw);
  }

  /// Copy both halves while excluding writers and recovering any interrupted
  /// transaction. Decode outside the lock once the snapshot is stable.
  static Future<({Subscription? metadata, dynamic raw})> _storedSnapshot(
    String id,
  ) => _withSubscriptionWriteLock(id, () async {
    final metadata = getMetadata(id);
    return (
      metadata: metadata,
      raw: metadata == null ? null : await _payloadWithLatestPings(metadata),
    );
  });

  static Future<dynamic> _payloadWithLatestPings(Subscription metadata) async {
    final raw = await _payloadStore.get(metadata.id);
    if (raw == null) return null;
    final pings = await _latestPingMeasurements(metadata);
    final locations = await _locationCache.read(metadata);
    return pings.isEmpty && locations.isEmpty
        ? raw
        : (payload: raw as Object, pings: pings, locations: locations);
  }

  static Future<Map<dynamic, dynamic>> _latestPingMeasurements(
    Subscription metadata,
  ) async {
    final old = await _legacyPingMeasurements(metadata);
    final blocks = await _pingCache.read(metadata);
    if (old.isEmpty) return blocks;
    if (blocks.isEmpty) return old;
    return {...old, ...blocks};
  }

  static Future<Map<dynamic, dynamic>> _legacyPingMeasurements(
    Subscription metadata, {
    bool strict = false,
  }) async {
    final store = _latestPingsBox;
    if (store?.isOpen != true || !store!.containsKey(metadata.id)) {
      return const {};
    }
    try {
      final stored = await store.get(metadata.id);
      if (stored is Map &&
          stored['payloadRevision'] == metadata.payloadRevision &&
          stored['payloadGeneration'] == metadata.payloadGeneration &&
          stored['measurements'] is Map) {
        return stored['measurements'] as Map;
      }
    } catch (error) {
      if (strict) rethrow;
      _logLatestPingsError(error);
    }
    return const {};
  }

  static bool _isLargePayload(dynamic raw, Subscription metadata) =>
      shouldDecodeSubscriptionPayloadInBackground(
        _basePayload(raw),
        metadata.cachedVisibleProxyCount,
      );

  /// Gets metadata only for a single subscription by ID synchronously.
  static Subscription? getMetadata(String id) {
    final raw = _metaStore.get(id);
    if (raw is! String) return null;
    try {
      return Subscription.fromMetadataMap(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  /// Loads one complete subscription without decoding its payload on the UI
  /// isolate. Hive values are copied before the worker starts.
  static Future<Subscription?> getInBackground(String id) async {
    final subscription = await _getInBackground(id);
    return subscription == null ? null : _migrateProviderProfiles(subscription);
  }

  static Future<Subscription?> _getInBackground(String id) async {
    await ensurePayloadReady();
    final snapshot = await _storedSnapshot(id);
    if (snapshot.metadata == null) return null;
    final metadataRaw = _encodeStoredMetadata(snapshot.metadata!);
    final payloadRaw = snapshot.raw;
    if (!_isLargePayload(payloadRaw, snapshot.metadata!)) {
      try {
        final metadata = Subscription.fromMetadataMap(
          jsonDecode(metadataRaw) as Map<String, dynamic>,
        );
        return payloadRaw != null
            ? _withPayloadFromRaw(metadata, payloadRaw)
            : metadata;
      } catch (_) {
        return null;
      }
    }
    return Isolate.run(() {
      try {
        final metadata = Subscription.fromMetadataMap(
          jsonDecode(metadataRaw) as Map<String, dynamic>,
        );
        return payloadRaw != null
            ? _withPayloadFromRaw(metadata, payloadRaw)
            : metadata;
      } catch (_) {
        return null;
      }
    }, debugName: 'meow-subscription-single');
  }

  /// Hydrates raw content/outbounds for a metadata-only subscription.
  /// Takes metadata and payload under the same per-profile lock as writers.
  /// Decoding still happens outside the lock and away from the UI for large
  /// profiles. A cached payload may be reused, but never its metadata/chains.
  static Future<Subscription?> loadProfileSnapshotInBackground(
    String id, {
    Subscription? cachedPayload,
  }) async {
    await ensurePayloadReady();
    final snapshot = await _withSubscriptionWriteLock(id, () async {
      final metadata = getMetadata(id);
      if (metadata == null) return null;
      final version = _runtimeStateFor(id).snapshotVersion;
      if (cachedPayload != null &&
          cachedPayload.id == id &&
          cachedPayload.payloadRevision == metadata.payloadRevision &&
          cachedPayload.payloadGeneration == metadata.payloadGeneration &&
          identical(_profileSnapshotVersions[cachedPayload], version)) {
        return (
          metadata: metadata,
          raw: null,
          cached: cachedPayload,
          version: version,
        );
      }
      final raw = await _payloadWithLatestPings(metadata);
      if (raw == null &&
          (metadata.payloadRevision.isNotEmpty ||
              metadata.hasRawPayload ||
              metadata.cachedVisibleProxyCount > 0)) {
        throw StateError('Subscription payload is unavailable');
      }
      return (metadata: metadata, raw: raw, cached: null, version: version);
    });
    if (snapshot == null) return null;
    final metadata = snapshot.metadata;
    final raw = snapshot.raw;
    final cached = snapshot.cached;
    final Subscription loaded;
    if (cached != null) {
      loaded = metadata.withHydratedPayload(cached);
    } else if (raw == null) {
      loaded = metadata;
    } else if (!_isLargePayload(raw, metadata)) {
      loaded = _withPayloadFromRaw(metadata, raw, strict: true);
    } else {
      final metadataMap = _storedMetadataMap(metadata);
      loaded = await Isolate.run(
        () => _withPayloadFromRaw(
          Subscription.fromMetadataMap(metadataMap),
          raw,
          strict: true,
        ),
        debugName: 'meow-profile-snapshot',
      );
    }
    final migrated = raw == null && cached == null
        ? loaded
        : await _migrateProviderProfiles(loaded);
    _profileSnapshotVersions[migrated] = snapshot.version;
    return migrated;
  }

  /// Hydrates raw content/outbounds for a metadata-only subscription.
  static Future<Subscription> withPayload(Subscription metadata) {
    return _withPayload(metadata);
  }

  static Future<String?> payloadJsonFor(String id) async {
    final snapshot = await payloadSnapshotFor(id);
    if (snapshot == null) {
      return null;
    }
    try {
      if (shouldDecodeSubscriptionPayloadInBackground(
        _basePayload(snapshot),
        0,
      )) {
        return await Isolate.run(
          () => _payloadJson(snapshot),
          debugName: 'meow-export-subscription-payload',
        );
      }
      return _payloadJson(snapshot);
    } catch (_) {
      return null;
    }
  }

  /// Returns stored payload and saved measurements without decompression.
  /// Pass this snapshot to an existing worker isolate if one is available.
  static Future<dynamic> payloadSnapshotFor(String id) async {
    if (_payloadBox?.isOpen != true) {
      return null;
    }
    return (await _storedSnapshot(id)).raw;
  }

  static Subscription hydratePayloadJson(Subscription metadata, dynamic raw) {
    return _withPayloadFromRaw(metadata, raw);
  }

  /// Hydrates raw content/outbounds away from the UI isolate.
  static Future<Subscription> withPayloadInBackground(
    Subscription metadata,
  ) async {
    await ensurePayloadReady();
    final snapshot = await _storedSnapshot(metadata.id);
    metadata = snapshot.metadata ?? metadata;
    final raw = snapshot.raw;
    if (raw == null) {
      return metadata;
    }
    if (!_isLargePayload(raw, metadata)) {
      return hydratePayloadJson(metadata, raw);
    }
    final metadataMap = _storedMetadataMap(metadata);
    return Isolate.run(
      () => hydratePayloadJson(Subscription.fromMetadataMap(metadataMap), raw),
      debugName: 'meow-subscription-payload',
    );
  }

  /// Saves (creates or updates) a subscription.
  static Future<void> save(
    Subscription sub, {
    bool replaceEmptyPayload = false,
  }) async {
    await ensurePayloadReady();
    await _withSubscriptionWriteLock(sub.id, () async {
      final current = getMetadata(sub.id);
      await _saveUnlocked(
        current == null ? sub : sub.copyWith(proxyPins: current.proxyPins),
        replaceEmptyPayload: replaceEmptyPayload,
      );
    });
  }

  /// A backup's empty local list is a complete snapshot.
  static Future<void> saveImportedProfile(Subscription sub) async {
    await ensurePayloadReady();
    await _withSubscriptionWriteLock(sub.id, () async {
      await _saveUnlocked(
        sub,
        replaceEmptyPayload: sub.isLocalList,
        replaceRuntimeState: true,
      );
    });
  }

  static Future<Subscription> _saveUnlocked(
    Subscription sub, {
    bool replaceEmptyPayload = false,
    bool replaceRuntimeState = false,
  }) async {
    final totalStopwatch = Stopwatch()..start();
    final payloadReadStopwatch = Stopwatch()..start();
    final existingPayload = await _payloadStore.get(sub.id);
    payloadReadStopwatch.stop();
    final pins = sub.proxyPins;
    final isMetadataOnly =
        sub.outbounds.isEmpty &&
        sub.groups.isEmpty &&
        sub.rawContent.isEmpty &&
        !replaceEmptyPayload &&
        existingPayload != null;
    if (isMetadataOnly) {
      await _saveMetadataUnlocked(sub);
      return sub;
    }
    final previousMetadata = getMetadata(sub.id);
    final encodeStopwatch = Stopwatch()..start();
    final payloadResult = await Isolate.run(() {
      final payloadBytes = _encodeStoredPayload(jsonEncode(sub.toPayloadMap()));
      final revision = sha256.convert(payloadBytes).toString();
      final retainedPins = <String, String>{
        if (pins.isNotEmpty) ...{
          for (final outbound in sub.outbounds)
            if (pins[outbound.tag] case final identity?)
              if (_outboundPinIdentity(outbound) == identity)
                outbound.tag: identity,
          for (final group in sub.groups)
            if (pins[group.tag] case final identity?)
              if (_groupPinIdentity(group) == identity) group.tag: identity,
        },
      };
      final metadata = sub.copyWith(
        payloadRevision: revision,
        payloadGeneration:
            !replaceRuntimeState &&
                previousMetadata?.payloadRevision == revision
            ? previousMetadata!.payloadGeneration
            : _newPayloadGeneration(),
        proxyPins: retainedPins,
      );
      return (
        payload: payloadBytes,
        revision: revision,
        generation: metadata.payloadGeneration,
        pins: retainedPins,
        metadataJson: _encodeStoredMetadata(metadata),
      );
    }, debugName: 'meow-encode-subscription-payload');
    encodeStopwatch.stop();
    final updatedSub = sub.copyWith(
      payloadRevision: payloadResult.revision,
      payloadGeneration: payloadResult.generation,
      proxyPins: payloadResult.pins,
    );
    final metadataWriteStopwatch = Stopwatch();
    final payloadUnchanged =
        existingPayload is List<int> &&
        listEquals(existingPayload, payloadResult.payload);
    final payloadWriteStopwatch = Stopwatch()..start();
    Map<dynamic, dynamic>? undoRecord;
    if (!payloadUnchanged) {
      undoRecord = {
        'oldMetadata': _metaStore.get(sub.id),
        'oldPayload': existingPayload,
        'newRevision': payloadResult.revision,
      };
      await _payloadJournal.put(sub.id, undoRecord);
      await _payloadJournal.flush();
    }
    try {
      if (!payloadUnchanged) {
        await _payloadStore.put(updatedSub.id, payloadResult.payload);
        await _payloadStore.flush();
      }
      payloadWriteStopwatch.stop();
      metadataWriteStopwatch.start();
      await _metaStore.put(updatedSub.id, payloadResult.metadataJson);
      await _metaStore.flush();
      if (previousMetadata?.payloadGeneration != updatedSub.payloadGeneration) {
        _profileRuntimeStates.remove(sub.id);
      }
      metadataWriteStopwatch.stop();
    } catch (error, stackTrace) {
      if (!payloadUnchanged) {
        try {
          await _recoverPendingPayloadWrite(sub.id);
        } catch (recoveryError) {
          // Keep the durable undo record. Opening storage or the next locked
          // operation must recover it before exposing this payload again.
          AppLogStore.error(
            'subscription storage',
            'Pending profile write will be recovered on reopen: $recoveryError',
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (!payloadUnchanged) {
      try {
        await _finishPayloadJournalWrite(sub.id, undoRecord!);
      } catch (error) {
        // Both boxes have committed. A leftover journal is harmless and will
        // be verified and removed by recovery, not treated as a failed save.
        AppLogStore.warning(
          'subscription storage',
          'Write journal cleanup deferred: $error',
        );
      }
    }
    // The durable replacement carries its own (possibly freshly refreshed)
    // runtime fields. Old buckets are no longer applicable; remove them now
    // rather than decrypting stale observations on each future profile read.
    // This is optional-cache maintenance after the payload/metadata commit.
    if (previousMetadata?.payloadGeneration != updatedSub.payloadGeneration) {
      await _deleteLatestPings(sub.id);
      await _pingCache.remove(sub.id);
      await _locationCache.remove(sub.id);
    }
    payloadWriteStopwatch.stop();
    totalStopwatch.stop();
    AppLogStore.debug(
      'subscription save timing',
      'totalMs=${totalStopwatch.elapsedMilliseconds} '
          'payloadReadMs=${payloadReadStopwatch.elapsedMilliseconds} '
          'encodeMs=${encodeStopwatch.elapsedMilliseconds} '
          'metadataWriteMs=${metadataWriteStopwatch.elapsedMilliseconds} '
          'payloadWriteMs=${payloadWriteStopwatch.elapsedMilliseconds} '
          'payloadChanged=${!payloadUnchanged} '
          'bytes=${payloadResult.payload.length}',
    );
    return updatedSub;
  }

  /// Saves only lightweight subscription metadata.
  static Future<void> saveMetadata(Subscription sub) async {
    await _withSubscriptionWriteLock(sub.id, () async {
      final current = getMetadata(sub.id);
      if (current == null) return;
      await _saveMetadataUnlocked(sub.copyWith(proxyPins: current.proxyPins));
    });
  }

  static String? proxyPinIdentity(Subscription profile, String tag) {
    if (isSyntheticProxyTag(tag)) return null;
    for (final group in profile.groups) {
      if (group.tag == tag) return _groupPinIdentity(group);
    }
    for (final outbound in profile.outbounds) {
      if (outbound.tag == tag) return _outboundPinIdentity(outbound);
    }
    return null;
  }

  static String _groupPinIdentity(SubscriptionGroup group) =>
      'group:${sha256.convert(utf8.encode(jsonEncode([group.type, group.name])))}';

  static String? _outboundPinIdentity(Outbound outbound) {
    if (!isConcreteSubscriptionServer(outbound)) return null;
    final config = outbound.config;
    // Connection tuning may change during refresh without replacing the server.
    final identity = <String, dynamic>{
      'type': outbound.type,
      'server': outbound.server,
      'port': outbound.port,
      for (final key in [
        'uuid',
        'username',
        'password',
        'auth',
        'auth_string',
        'method',
        'detour',
      ])
        if (config.containsKey(key))
          key: _stableOutboundIdentityValue(config[key]),
    };
    return 'outbound:${sha256.convert(utf8.encode(jsonEncode(identity)))}';
  }

  static Future<bool> setProxyPinned(
    String profileId,
    String tag, {
    required String expectedIdentity,
    String? expectedPayloadRevision,
    String? expectedPayloadGeneration,
    required bool pinned,
  }) async {
    await ensurePayloadReady();
    return _withSubscriptionWriteLock(profileId, () async {
      final metadata = getMetadata(profileId);
      if (metadata == null) return false;
      final samePayload =
          expectedPayloadRevision?.isNotEmpty == true &&
          metadata.payloadRevision == expectedPayloadRevision &&
          expectedPayloadGeneration?.isNotEmpty == true &&
          metadata.payloadGeneration == expectedPayloadGeneration;
      if (samePayload) {
        if (!_payloadStore.containsKey(profileId)) return false;
      } else {
        final raw = await _payloadStore.get(profileId);
        if (raw == null) return false;
        final identity = await Isolate.run(() {
          final profile = _withPayloadFromRaw(metadata, raw, strict: true);
          return proxyPinIdentity(profile, tag);
        }, debugName: 'etonify-validate-proxy-pin');
        if (identity != expectedIdentity) return false;
      }
      final pins = Map<String, String>.of(metadata.proxyPins);
      if (pinned) {
        pins[tag] = expectedIdentity;
      } else {
        pins.remove(tag);
      }
      await _saveMetadataUnlocked(metadata.copyWith(proxyPins: pins));
      return true;
    });
  }

  /// Applies only the requested metadata edit to the latest stored profile.
  /// Reading inside the write lock prevents a concurrent refresh from being
  /// overwritten by an older screen snapshot. Deleted profiles stay deleted.
  static Future<void> updateMetadata(
    String id,
    Subscription Function(Subscription current) update, {
    bool includePayload = false,
  }) async {
    if (includePayload) await ensurePayloadReady();
    await _withSubscriptionWriteLock(id, () async {
      final current = includePayload ? await _getUnlocked(id) : getMetadata(id);
      if (current == null) return;
      final updated = update(current);
      if (updated.id != id) {
        throw ArgumentError('A metadata update cannot change the profile ID');
      }
      await _saveMetadataUnlocked(updated);
    });
  }

  static Future<void> applyMovedSubscriptionDecision(
    String id, {
    required String expectedUrl,
    required String expectedMovedUrl,
    required bool? accepted,
  }) async {
    if (accepted == null ||
        expectedMovedUrl.isEmpty ||
        expectedMovedUrl == expectedUrl) {
      return;
    }
    await _withSubscriptionWriteLock(id, () async {
      final current = getMetadata(id);
      final info = current?.info;
      if (current == null ||
          current.url != expectedUrl ||
          info == null ||
          info.newUrl != expectedMovedUrl ||
          info.ignoreSubscriptionMoved) {
        return;
      }
      final infoMap = info.toMap();
      if (accepted) {
        infoMap.remove('new_url');
      }
      infoMap['ignore_subscription_moved'] = !accepted;
      await _saveMetadataUnlocked(
        current.copyWith(
          url: accepted ? expectedMovedUrl : current.url,
          info: SubscriptionInfo.fromMap(infoMap),
        ),
      );
    });
  }

  /// Persists a proxy selection without letting an older in-memory snapshot
  /// overwrite metadata written by a concurrent subscription refresh.
  static Future<void> saveSelectedProxyMetadata(Subscription sub) async {
    await _withSubscriptionWriteLock(sub.id, () async {
      final raw = _metaStore.get(sub.id);
      if (raw is! String) {
        throw StateError('Subscription metadata not found: ${sub.id}');
      }
      late final Subscription current;
      try {
        current = Subscription.fromMetadataMap(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (error) {
        throw StateError(
          'Subscription metadata is invalid for ${sub.id}: $error',
        );
      }
      await _saveMetadataUnlocked(
        current.copyWith(selectedProxyTag: sub.selectedProxyTag),
      );
    });
  }

  static Future<void> _saveMetadataUnlocked(
    Subscription sub, {
    bool flush = false,
  }) async {
    final previous = getMetadata(sub.id);
    if (previous != null) {
      sub = sub.copyWith(
        payloadRevision: previous.payloadRevision,
        payloadGeneration: previous.payloadGeneration,
      );
    }
    if (sub.sources.isNotEmpty &&
        previous != null &&
        (sub.url != previous.url ||
            jsonEncode(sub.info?.toMap()) !=
                jsonEncode(previous.info?.toMap()))) {
      sub = sub.copyWith(
        sources: [
          sub.sources.first.copyWith(
            snapshot: sub.sources.first.snapshot.copyWith(
              url: sub.url,
              info: sub.info,
              clearInfo: sub.info == null,
            ),
          ),
          ...sub.sources.skip(1),
        ],
      );
    }
    await _metaStore.put(sub.id, _encodeStoredMetadata(sub));
    if (flush) await _metaStore.flush();
  }

  static String _newPayloadGeneration() {
    final random = Random.secure();
    return base64Url.encode(List.generate(16, (_) => random.nextInt(256)));
  }

  // The generation belongs to this installation. Backups keep portable data
  // and a restored profile receives a fresh generation if its ID was deleted.
  static String _encodeStoredMetadata(Subscription metadata) =>
      jsonEncode(_storedMetadataMap(metadata));

  static Map<String, dynamic> _storedMetadataMap(Subscription metadata) => {
    ...metadata.toMetadataMap(),
    if (metadata.payloadGeneration.isNotEmpty)
      'payload_generation': metadata.payloadGeneration,
  };

  static Future<bool> saveLatestPingsInBackground(
    String id,
    Map<String, int> latestPings, {
    required Map<String, String> expectedOutboundKeys,
    Object? expectedProfileToken,
  }) async {
    final token = expectedProfileToken ?? latestPingWriteToken(id);
    await ensurePayloadReady();
    return _withSubscriptionWriteLock(id, () async {
      if (!isCurrentLatestPingWriteToken(id, token)) return false;
      final metadata = getMetadata(id);
      if (metadata == null) return false;
      return _saveLatestPingsUnlocked(
        metadata,
        latestPings,
        expectedOutboundKeys,
      );
    });
  }

  static _ProfileRuntimeState _runtimeStateFor(String id) =>
      _profileRuntimeStates.putIfAbsent(id, _ProfileRuntimeState.new);

  /// Captures the profile incarnation before a measurement enters a queue.
  static Object latestPingWriteToken(String id) => _runtimeStateFor(id);

  static bool isCurrentLatestPingWriteToken(String id, Object token) =>
      identical(_profileRuntimeStates[id], token);

  static Future<bool> _saveLatestPingsUnlocked(
    Subscription metadata,
    Map<String, int> latestPings,
    Map<String, String> expectedOutboundKeys,
  ) async {
    final candidates = <String, ({String identity, int ping})>{};
    for (final entry in latestPings.entries) {
      final tag = entry.key.trim();
      final key = expectedOutboundKeys[tag];
      if (tag.isEmpty || entry.value <= 0 || key == null) continue;
      candidates[tag] = (
        identity: _outboundIdentityDigest(key),
        ping: entry.value,
      );
    }
    if (candidates.isEmpty) return false;
    final id = metadata.id;
    if (!_payloadStore.containsKey(id)) return false;
    await _migrateLegacyPingMeasurements(metadata);
    final stored = await _pingCache.read(metadata, tags: candidates.keys);
    final updates = <String, List<Object>>{};
    final unverified = <String, ({String identity, int ping})>{};
    for (final entry in candidates.entries) {
      final measurement = stored[entry.key];
      if (measurement is List &&
          measurement.length == 2 &&
          measurement[0] == entry.value.identity) {
        if (measurement[1] != entry.value.ping) {
          updates[entry.key] = [entry.value.identity, entry.value.ping];
        }
      } else {
        unverified[entry.key] = entry.value;
      }
    }
    if (unverified.isNotEmpty) {
      final raw = await _payloadStore.get(id);
      if (raw != null) {
        updates.addAll(
          await Isolate.run(
            () => _validateLatestPingUpdates(raw, unverified),
            debugName: 'meow-validate-latest-pings',
          ),
        );
      }
    }
    if (updates.isEmpty) return false;
    await _pingCache.write(metadata, stored, updates);
    _runtimeStateFor(id).snapshotVersion = Object();
    return true;
  }

  /// Older releases stored one encrypted map per profile. Transfer only
  /// missing records, preserve newer blocks after an interrupted migration,
  /// and keep the original frame until the replacement blocks are flushed.
  static Future<void> _migrateLegacyPingMeasurements(
    Subscription metadata,
  ) async {
    LazyBox<dynamic> legacy;
    try {
      legacy = await _openLatestPingsStore();
    } catch (error) {
      _logLatestPingsError(error);
      return;
    }
    if (!legacy.containsKey(metadata.id)) return;
    final Map<dynamic, dynamic> old;
    try {
      old = await _legacyPingMeasurements(metadata, strict: true);
    } catch (error) {
      // An inaccessible old cache is optional; leave it intact and allow
      // new measurements to use the new box.
      _logLatestPingsError(error);
      return;
    }
    final usable = <String, dynamic>{
      for (final entry in old.entries)
        if (entry.key is String &&
            entry.value is List &&
            (entry.value as List).length == 2 &&
            (entry.value as List)[0] is String &&
            (entry.value as List)[1] is int)
          entry.key as String: entry.value,
    };
    if (usable.isNotEmpty) {
      final existing = await _pingCache.read(metadata, tags: usable.keys);
      await _pingCache.write(metadata, existing, {
        for (final entry in usable.entries)
          if (!existing.containsKey(entry.key)) entry.key: entry.value,
      });
      await _pingCache.flush();
    }
    // At this point any applicable legacy values are durable in the new box.
    // A failure deleting the old frame is harmless: the new bucket wins.
    await legacy.delete(metadata.id);
    await legacy.flush();
  }

  static Future<void> _deleteLatestPings(String id) async {
    final store = _latestPingsBox;
    if (store?.isOpen != true || !store!.containsKey(id)) return;
    try {
      await store.delete(id);
      await store.flush();
    } catch (error) {
      _logLatestPingsError(error);
    }
  }

  static Future<bool> saveOutboundRuntimeInfoInBackground(
    String id, {
    Map<String, int> latestPings = const <String, int>{},
    Map<String, String> expectedOutboundKeys = const <String, String>{},
    Map<String, Map<String, String?>> externalInfos =
        const <String, Map<String, String?>>{},
    Object? expectedProfileToken,
  }) async {
    final token = expectedProfileToken ?? latestPingWriteToken(id);
    await ensurePayloadReady();
    return _withSubscriptionWriteLock(id, () async {
      if (!isCurrentLatestPingWriteToken(id, token)) return false;
      final metadata = getMetadata(id);
      if (metadata == null) return false;
      var externalInfoSaved = false;
      Object? locationError;
      StackTrace? locationTrace;
      try {
        externalInfoSaved = await _saveOutboundExternalInfoUnlocked(
          metadata,
          expectedOutboundKeys: expectedOutboundKeys,
          externalInfos: externalInfos,
        );
      } catch (error, stackTrace) {
        locationError = error;
        locationTrace = stackTrace;
      }
      if (latestPings.isEmpty || !isCurrentLatestPingWriteToken(id, token)) {
        if (locationError != null) {
          Error.throwWithStackTrace(locationError, locationTrace!);
        }
        return externalInfoSaved;
      }
      try {
        final pingsSaved = await _saveLatestPingsUnlocked(
          metadata,
          latestPings,
          expectedOutboundKeys,
        );
        if (locationError != null) {
          if (!pingsSaved) {
            Error.throwWithStackTrace(locationError, locationTrace!);
          }
          AppLogStore.warning(
            'subscription storage',
            'Location cache unavailable: ${locationError.runtimeType}',
          );
        }
        return pingsSaved || externalInfoSaved;
      } catch (error) {
        if (!externalInfoSaved) rethrow;
        _logLatestPingsError(error);
        return true;
      }
    });
  }

  static Future<bool> _saveOutboundExternalInfoUnlocked(
    Subscription metadata, {
    required Map<String, String> expectedOutboundKeys,
    required Map<String, Map<String, String?>> externalInfos,
  }) async {
    final candidates = <String, Map<String, String>>{};
    final identities = <String, String>{};
    for (final entry in externalInfos.entries) {
      final tag = entry.key.trim();
      final expectedKey = expectedOutboundKeys[tag];
      if (tag.isEmpty || expectedKey == null) {
        continue;
      }
      final externalIp = entry.value['external_ip']?.trim();
      final sourceCountry = entry.value['source_country']?.trim().toUpperCase();
      final exitCountry =
          (entry.value['exit_country'] ?? entry.value['country'])
              ?.trim()
              .toUpperCase();
      if ((externalIp == null || externalIp.isEmpty) &&
          (sourceCountry == null || sourceCountry.isEmpty) &&
          (exitCountry == null || exitCountry.isEmpty)) {
        continue;
      }
      final update = candidates.putIfAbsent(tag, () => <String, String>{});
      identities[tag] = _outboundIdentityDigest(expectedKey);
      if (externalIp != null && externalIp.isNotEmpty) {
        update['external_ip'] = externalIp;
      }
      if (sourceCountry != null && sourceCountry.isNotEmpty) {
        update['country'] = sourceCountry;
      }
      if (exitCountry != null && exitCountry.isNotEmpty) {
        update['exit_country'] = exitCountry;
      }
    }
    if (candidates.isEmpty || !_payloadStore.containsKey(metadata.id)) {
      return false;
    }
    final stored = await _locationCache.read(metadata, tags: candidates.keys);
    final updates = <String, List<Object>>{};
    final unverified = <String, Map<String, String>>{};
    for (final entry in candidates.entries) {
      final tag = entry.key;
      final identity = identities[tag]!;
      final old = _locationFields(stored[tag], identity);
      if (old == null) {
        unverified[tag] = entry.value;
      } else if (entry.value.entries.any((e) => old[e.key] != e.value)) {
        updates[tag] = [
          identity,
          {...old, ...entry.value},
        ];
      }
    }
    if (unverified.isNotEmpty) {
      final raw = await _payloadStore.get(metadata.id);
      if (raw != null) {
        updates.addAll(
          await Isolate.run(
            () => _validateLocationUpdates(raw, unverified, identities),
            debugName: 'meow-validate-location-updates',
          ),
        );
      }
    }
    if (updates.isEmpty) return false;
    await _locationCache.write(metadata, stored, updates);
    _runtimeStateFor(metadata.id).snapshotVersion = Object();
    return true;
  }

  /// Deletes a subscription by ID.
  static Future<void> delete(String id) async {
    await ensurePayloadReady();
    await _withSubscriptionWriteLock(id, () => _deleteUnlocked(id));
  }

  static Future<void> _deleteUnlocked(String id) async {
    // Backups may later restore the same ID and URL. A request issued for the
    // deleted profile must not be allowed to update that new incarnation.
    _refreshGenerations[id] = ++_nextRefreshGeneration;
    _refreshesInFlight.remove(id);
    _checkedProviderProfileRevisions.remove(id);
    _profileRuntimeStates.remove(id);
    await _metaStore.delete(id);
    await _metaStore.flush();
    await _payloadStore.delete(id);
    await _payloadStore.flush();
    await _deleteLatestPings(id);
    await _pingCache.remove(id);
    await _locationCache.remove(id);
  }

  static Future<void> deleteMany(Iterable<String> ids) async {
    await ensurePayloadReady();
    final idList = ids.toList(growable: false);
    for (final id in idList) {
      await _withSubscriptionWriteLock(id, () => _deleteUnlocked(id));
    }
  }

  /// Deletes all subscriptions.
  static Future<void> clear() async {
    await ensurePayloadReady();
    final ids = getAllMetadata().map((s) => s.id).toList(growable: false);
    for (final id in ids) {
      await _withSubscriptionWriteLock(id, () => _deleteUnlocked(id));
    }
    await _metaStore.clear();
    await _metaStore.flush();
    await _payloadStore.deleteAll(_payloadStore.keys);
    await _payloadStore.flush();
    final store = _latestPingsBox;
    if (store?.isOpen == true) {
      try {
        await store!.clear();
        await store.flush();
      } catch (error) {
        _logLatestPingsError(error);
      }
    }
    await _locationCache.clear();
    await _pingCache.clear();
  }

  // ─────────────────── High-level operations ───────────────────

  /// Adds a new subscription from a URL.
  ///
  /// 1. Fetches the URL
  /// 2. Parses headers + body
  /// 3. Creates Outbound objects from parsed configs
  /// 4. Saves to store
  ///
  /// Returns the created [Subscription].
  static Future<SubscriptionImportResult> addFromUrl(
    String url, {
    String? targetProfileId,
    String? customName,
    int autoRefreshMinutes = 360,
    SubscriptionInfo? requestInfo,
    Duration? operationTimeout,
    bool Function()? isCancelled,
    bool allowInsecureTls = false,
    SubscriptionFetchRouteAttemptCallback? onRouteAttempt,
  }) async {
    await ensurePayloadReady();
    final id = SubscriptionFetcher.generateId();
    final deadline = _operationDeadline(operationTimeout);
    _throwIfImportCancelled(isCancelled);
    try {
      final result = await _withDeadline(
        SubscriptionFetcher.fetch(
          url,
          requestInfo: requestInfo,
          operationTimeout: _remainingUntil(deadline),
          allowInsecureTls: allowInsecureTls,
          onRouteAttempt: onRouteAttempt,
        ),
        deadline,
        'subscription import',
      );
      _throwIfImportCancelled(isCancelled);

      final payload = await _withDeadline(
        _buildSubscriptionPayloadAsync(
          result.parseResult,
          providerName: _providerNameHint(
            customName: customName,
            headerTitle: result.headerInfo.title,
          ),
        ),
        deadline,
        'subscription import',
      );
      _throwIfImportCancelled(isCancelled);
      final outbounds = payload.outbounds;
      if (!_hasUsableOutbounds(outbounds)) {
        throw payload.warning ??
            SubscriptionContentException(
              result.parseResult.hasUnsupportedWireGuard
                  ? SubscriptionContentFailureKind.wireGuardUnsupported
                  : SubscriptionContentFailureKind.noUsableProxies,
            );
      }

      final sub = Subscription(
        id: id,
        name: _pickSubscriptionName(
          customName: customName,
          headerTitle: result.headerInfo.title,
          outbounds: outbounds,
          url: url,
        ),
        url: url,
        selectedProxyTag: _selectedProxyTagForOutbounds(
          outbounds,
          groups: payload.groups,
        ),
        sortOrder: _nextSortOrder(),
        lastUpdated: DateTime.now().millisecondsSinceEpoch,
        autoRefreshMinutes: result.headerInfo.updateIntervalHours != null
            ? result.headerInfo.updateIntervalHours! * 60
            : autoRefreshMinutes,
        rawContent: result.rawContent,
        outbounds: outbounds,
        groups: payload.groups,
        providerProfileParserVersion: _providerProfileParserVersion,
        urlTestConfig: const UrlTestConfig(),
        info: result.headerInfo.copyWith(
          happCryptoLink:
              requestInfo?.happCryptoLink ?? result.headerInfo.happCryptoLink,
          customUserAgent:
              requestInfo?.customUserAgent ?? result.headerInfo.customUserAgent,
          customRequestHeader:
              requestInfo?.customRequestHeader ??
              result.headerInfo.customRequestHeader,
          requireHwid:
              requestInfo?.requireHwid ?? result.headerInfo.requireHwid,
          customHwid: requestInfo?.customHwid ?? result.headerInfo.customHwid,
        ),
      );

      _logLikelyHwidWarning(sub);
      _throwIfImportCancelled(isCancelled);
      final saved = targetProfileId == null
          ? sub
          : await _addImportedSource(targetProfileId, sub, isCancelled);
      if (targetProfileId == null) await save(sub);
      if (isCancelled?.call() ?? false) {
        if (targetProfileId == null) await delete(id);
        throw const SubscriptionImportCancelledException();
      }
      return SubscriptionImportResult(
        subscription: saved,
        warning:
            payload.warning ??
            (result.parseResult.hasUnsupportedWireGuard
                ? const SubscriptionContentException(
                    SubscriptionContentFailureKind.wireGuardUnsupported,
                  )
                : null),
      );
    } catch (error) {
      if (targetProfileId != null) rethrow;
      if (error is SubscriptionImportCancelledException ||
          (isCancelled?.call() ?? false)) {
        throw const SubscriptionImportCancelledException();
      }
      if (error is TimeoutException) {
        AppLogStore.warning(
          'subscription',
          'Initial subscription import timed out for "$url": $error',
        );
        rethrow;
      }
      final sub = Subscription(
        id: id,
        name: _pickSubscriptionName(
          customName: customName,
          headerTitle: requestInfo?.title,
          outbounds: const [],
          url: url,
        ),
        url: url,
        sortOrder: _nextSortOrder(),
        autoRefreshMinutes: autoRefreshMinutes,
        urlTestConfig: const UrlTestConfig(),
        info: requestInfo,
      );
      _throwIfImportCancelled(isCancelled);
      await save(sub);
      if (isCancelled?.call() ?? false) {
        await delete(id);
        throw const SubscriptionImportCancelledException();
      }
      AppLogStore.warning(
        'subscription',
        'Initial subscription import failed for "$url", '
            'saved placeholder entry instead: $error',
      );
      return SubscriptionImportResult(subscription: sub, warning: error);
    }
  }

  static Future<SubscriptionImportResult> addFromContent(
    String content, {
    String? targetProfileId,
    String? customName,
    String? sourceName,
    bool createLocalList = false,
    bool quickAdd = false,
    Duration? operationTimeout,
    bool Function()? isCancelled,
  }) async {
    await ensurePayloadReady();
    final deadline = _operationDeadline(operationTimeout);
    _throwIfImportCancelled(isCancelled);
    final localTargetId =
        targetProfileId != null &&
            getMetadata(targetProfileId)?.isLocalList == true
        ? targetProfileId
        : null;
    final localName = createLocalList ? customName?.trim() : null;
    if (createLocalList &&
        (targetProfileId != null || localName == null || localName.isEmpty)) {
      throw ArgumentError('A local list requires a name and its own profile');
    }
    final emptyList = createLocalList && content.trim().isEmpty;
    final parseResult = emptyList
        ? null
        : await _withDeadline(
            SubscriptionParser.parseInBackground(content),
            deadline,
            'subscription file import',
          );
    _throwIfImportCancelled(isCancelled);
    final payload = parseResult == null
        ? null
        : await _withDeadline(
            _buildSubscriptionPayloadAsync(
              parseResult,
              providerName: _providerNameHint(
                customName: createLocalList ? null : customName,
                headerTitle: sourceName,
              ),
            ),
            deadline,
            'subscription file import',
          );
    _throwIfImportCancelled(isCancelled);
    final outbounds = payload?.outbounds ?? const <Outbound>[];
    final groups = payload?.groups ?? const <SubscriptionGroup>[];
    final warning =
        payload?.warning ??
        (parseResult?.hasUnsupportedWireGuard == true
            ? const SubscriptionContentException(
                SubscriptionContentFailureKind.wireGuardUnsupported,
              )
            : null);
    if (!emptyList &&
        (createLocalList
            ? concreteSubscriptionServerTags(outbounds, groups).isEmpty
            : !_hasUsableOutbounds(outbounds))) {
      throw warning ??
          const SubscriptionContentException(
            SubscriptionContentFailureKind.noUsableProxies,
          );
    }

    if (localTargetId != null) {
      return _appendImportedLocalList(
        localTargetId,
        outbounds,
        groups,
        deadline: deadline,
        warning: warning,
        isCancelled: isCancelled,
      );
    }

    final id = SubscriptionFetcher.generateId();
    final normalizedSourceName = _normalizeName(sourceName) ?? 'subscription';
    final localUrl = _localFileImportUrl(
      createLocalList ? 'local-list/$id' : normalizedSourceName,
    );
    final sub = Subscription(
      id: id,
      name:
          localName ??
          _pickSubscriptionName(
            customName: customName,
            headerTitle: null,
            outbounds: outbounds,
            url: localUrl,
          ),
      url: localUrl,
      selectedProxyTag: _selectedProxyTagForOutbounds(
        outbounds,
        groups: groups,
      ),
      sortOrder: _nextSortOrder(),
      lastUpdated: DateTime.now().millisecondsSinceEpoch,
      disableAutoUpdate: true,
      isLocalList: createLocalList,
      quickAdd: createLocalList && quickAdd,
      autoRefreshMinutes: createLocalList ? 0 : 360,
      cachedVisibleProxyCount: emptyList ? 0 : -1,
      rawContent: emptyList ? '' : content,
      outbounds: outbounds,
      groups: groups,
      providerProfileParserVersion: _providerProfileParserVersion,
      urlTestConfig: const UrlTestConfig(),
    );

    _throwIfImportCancelled(isCancelled);
    final saved = targetProfileId == null
        ? sub
        : await _addImportedSource(targetProfileId, sub, isCancelled);
    if (targetProfileId == null) await save(sub);
    if (isCancelled?.call() ?? false) {
      if (targetProfileId == null) await delete(sub.id);
      throw const SubscriptionImportCancelledException();
    }
    return SubscriptionImportResult(subscription: saved, warning: warning);
  }

  static Future<SubscriptionImportResult> _appendImportedLocalList(
    String id,
    List<Outbound> outbounds,
    List<SubscriptionGroup> groups, {
    required DateTime deadline,
    required Object? warning,
    required bool Function()? isCancelled,
  }) => _withSubscriptionWriteLock(id, () async {
    final current = await _getUnlocked(id);
    if (current == null || !current.isLocalList) {
      throw StateError('Local list no longer exists');
    }
    _throwIfImportCancelled(isCancelled);
    final (result, updated) = await _withDeadline(
      _prepareLocalListImport(current, outbounds, groups),
      deadline,
      'local list import',
    );
    _throwIfImportCancelled(isCancelled);
    if (result == LocalListAddResult.unavailable) {
      throw warning ??
          const SubscriptionContentException(
            SubscriptionContentFailureKind.noUsableProxies,
          );
    }
    var saved = current;
    if (updated != null) {
      saved = await _saveUnlocked(updated);
      if (isCancelled?.call() == true) {
        await _saveUnlocked(current, replaceEmptyPayload: true);
        throw const SubscriptionImportCancelledException();
      }
    }
    return SubscriptionImportResult(
      subscription: saved,
      warning: warning,
      alreadyAdded: result == LocalListAddResult.alreadyAdded,
    );
  });

  static Future<(LocalListAddResult, Subscription?)> _prepareLocalListImport(
    Subscription current,
    List<Outbound> outbounds,
    List<SubscriptionGroup> groups,
  ) => Isolate.run(() {
    final serverTags = concreteSubscriptionServerTags(outbounds, groups);
    return _appendLocalProxies(
      current,
      outbounds.where((item) => serverTags.contains(item.tag)),
      outbounds,
    );
  }, debugName: 'meow-local-list-import');

  static Future<List<Subscription>> getQuickAddLocalLists() async {
    if (_metaBox?.isOpen != true) return const [];
    return (await getAllMetadataInBackground())
        .where((profile) => profile.isLocalList && profile.quickAdd)
        .toList(growable: false);
  }

  static Future<LocalListAddResult> addProxyToLocalList(
    String id,
    Outbound outbound, {
    String? sourceProfileId,
  }) async {
    if (!isConcreteSubscriptionServer(outbound)) {
      return LocalListAddResult.unavailable;
    }
    await ensurePayloadReady();
    final sourceId = sourceProfileId?.trim() ?? '';
    final source = outbound.config['detour'] is String && sourceId.isNotEmpty
        ? await get(sourceId)
        : null;
    return _withSubscriptionWriteLock(id, () async {
      final profile = await _getUnlocked(id);
      if (profile == null || !profile.isLocalList || !profile.quickAdd) {
        return LocalListAddResult.unavailable;
      }
      final (result, updated) = await Isolate.run(
        () => _appendLocalProxies(profile, [
          outbound,
        ], source?.outbounds ?? const []),
        debugName: 'meow-local-list-add-proxy',
      );
      if (updated != null) await _saveUnlocked(updated);
      return result;
    });
  }

  static (LocalListAddResult, Subscription?) _appendLocalProxies(
    Subscription profile,
    Iterable<Outbound> incoming,
    List<Outbound> sourceOutbounds,
  ) {
    if (incoming.isEmpty) return (LocalListAddResult.unavailable, null);
    final sourceByTag = {
      for (final candidate in sourceOutbounds) candidate.tag: candidate,
    };
    final existingByTag = {
      for (final item in profile.outbounds) item.tag: item,
    };
    final existingIdentities = {
      for (final tag in profile.concreteServerTags)
        if (existingByTag[tag] case final item?)
          _localProxyChainIdentity(_localProxyChain(item, existingByTag)),
    };
    final usedTags = <String>{
      ...profile.groups.map((group) => group.tag),
      ...providerDirectOutbounds(profile.groups).keys,
      ...existingByTag.keys,
    };
    final outbounds = [...profile.outbounds];
    final nextSuffixByBase = <String, int>{};
    for (final outbound in incoming) {
      final chain = _localProxyChain(outbound, sourceByTag);
      if (chain.isEmpty) return (LocalListAddResult.unavailable, null);
      if (!existingIdentities.add(_localProxyChainIdentity(chain))) continue;
      String? detour;
      for (final item in chain.reversed) {
        final sanitized = _sanitizeTag(item.name);
        final base = sanitized.isEmpty ? 'local-proxy' : sanitized;
        var suffix = nextSuffixByBase[base] ?? 1;
        var tag = suffix == 1 ? base : '$base-$suffix';
        while (isReservedProxyTag(tag) || !usedTags.add(tag)) {
          tag = '$base-${++suffix}';
        }
        nextSuffixByBase[base] = suffix + 1;
        final config = Map<String, dynamic>.of(item.config)
          ..removeWhere((key, _) => key.startsWith('_'))
          ..['tag'] = tag;
        if (detour != null) config['detour'] = detour;
        if (item != outbound) config['_group_only'] = true;
        outbounds.add(
          item.copyWith(
            tag: tag,
            config: config,
            info: OutboundInfo(country: item.info.country),
          ),
        );
        detour = tag;
      }
    }
    if (outbounds.length == profile.outbounds.length) {
      return (LocalListAddResult.alreadyAdded, null);
    }
    return (
      LocalListAddResult.added,
      profile.copyWith(
        lastUpdated: DateTime.now().millisecondsSinceEpoch,
        selectedProxyTag: _selectedProxyTagForOutbounds(
          outbounds,
          preferredTag: profile.selectedProxyTag,
          groups: profile.groups,
        ),
        outbounds: outbounds,
      ),
    );
  }

  static String _localProxyChainIdentity(List<Outbound> chain) =>
      jsonEncode([for (final item in chain) _localProxyIdentity(item.config)]);

  static List<Outbound> _localProxyChain(
    Outbound root,
    Map<String, Outbound> byTag,
  ) {
    final chain = <Outbound>[];
    final seen = <String>{};
    Outbound? item = root;
    while (item != null) {
      if (!seen.add(item.tag) ||
          item.info.deleted ||
          ParsedOutboundSchema.validate(item.config) != null) {
        return const [];
      }
      chain.add(item);
      final detour = item.config['detour'];
      if (detour == null) return chain;
      if (detour is! String) return const [];
      item = byTag[detour];
    }
    return const [];
  }

  static String _localProxyIdentity(Map<String, dynamic> config) => jsonEncode([
    outboundIdentityKey(config),
    _stableOutboundIdentityValue({
      for (final entry in config.entries)
        if (entry.key != 'tag' &&
            entry.key != 'detour' &&
            !entry.key.startsWith('_') &&
            !_identityKeys.contains(entry.key))
          entry.key: entry.value,
    }),
  ]);

  static void _throwIfImportCancelled(bool Function()? isCancelled) {
    if (isCancelled?.call() ?? false) {
      throw const SubscriptionImportCancelledException();
    }
  }

  static Future<Subscription> _addImportedSource(
    String id,
    Subscription imported,
    bool Function()? isCancelled,
  ) => _withSubscriptionWriteLock(id, () async {
    final current = await _getUnlocked(id);
    if (current == null) throw StateError('Profile no longer exists');
    if (current.isLocalList) {
      throw StateError('A local list cannot contain subscription sources');
    }
    final sources = current.effectiveSources;
    if (!isLocalFileImportUrl(imported.url) &&
        sources.any((s) => s.url == imported.url)) {
      throw StateError('This subscription URL is already in the profile');
    }
    if (isLocalFileImportUrl(imported.url) &&
        sources.any(
          (s) =>
              isLocalFileImportUrl(s.url) &&
              s.snapshot.rawContent.trim() == imported.rawContent.trim(),
        )) {
      throw StateError('This local import is already in the profile');
    }
    _throwIfImportCancelled(isCancelled);
    final added = SubscriptionSource(
      id: imported.id,
      snapshot: imported.copyWith(sources: const []),
    );
    // Local imports start with updates disabled. Only the first remote
    // addition changes that default, even if an existing source is disabled.
    final firstRemote =
        imported.hasRemoteUrl &&
        !sources.any((source) => source.snapshot.hasRemoteUrl);
    final merged = await _composeSources(
      firstRemote ? current.copyWith(disableAutoUpdate: false) : current,
      [...sources, added],
    );
    final saved = await _saveUnlocked(merged);
    if (isCancelled?.call() ?? false) {
      await _saveUnlocked(current);
      throw const SubscriptionImportCancelledException();
    }
    return saved;
  });

  static Future<Subscription> _composeSources(
    Subscription current,
    List<SubscriptionSource> sources, {
    Map<String, _RefreshedSourceContent> downloads = const {},
  }) => Isolate.run(() {
    final attemptedAt = DateTime.now().millisecondsSinceEpoch;
    final refreshedSources = downloads.isEmpty
        ? sources
        : [
            for (final source in sources)
              if (downloads[source.id] case final content?)
                _applySourceDownload(source, content, attemptedAt)
              else
                source,
          ];
    final composed = composeSubscriptionSources(refreshedSources);
    final preserved = _preserveUserState(current.outbounds, composed.outbounds);
    final updated = _withRefreshedSourceMetadata(current, refreshedSources)
        .copyWith(
          rawContent: refreshedSources.first.snapshot.rawContent,
          outbounds: preserved,
          groups: composed.groups,
          selectedProxyTag: _selectedProxyTagForOutbounds(
            preserved,
            preferredTag: current.selectedProxyTag,
            groups: composed.groups,
          ),
        );
    return _preserveProviderProfileState(current, updated);
  }, debugName: 'meow-compose-sources');

  static Subscription _withRefreshedSourceMetadata(
    Subscription current,
    List<SubscriptionSource> refreshedSources,
  ) {
    final primary = refreshedSources.first.snapshot;
    return current.copyWith(
      sources: refreshedSources,
      url: primary.url,
      info: primary.info,
      clearInfo: primary.info == null,
      autoRefreshMinutes:
          !current.autoRefreshOverridden &&
              primary.info?.updateIntervalHours != null
          ? primary.info!.updateIntervalHours! * 60
          : current.autoRefreshMinutes,
      providerProfileParserVersion: refreshedSources.fold<int>(
        _providerProfileParserVersion,
        (version, source) =>
            min(version, source.snapshot.providerProfileParserVersion),
      ),
      lastUpdated: refreshedSources.fold<int>(
        0,
        (v, s) => s.lastUpdated > v ? s.lastUpdated : v,
      ),
    );
  }

  static Future<Subscription> setSourceEnabled(
    String id,
    String sourceId,
    bool enabled,
  ) async {
    await ensurePayloadReady();
    return _withSubscriptionWriteLock(id, () async {
      final current = await _getUnlocked(id);
      if (current == null) throw StateError('Profile no longer exists');
      final sources = current.effectiveSources;
      if (!sources.any((s) => s.id == sourceId)) {
        throw StateError('Source no longer exists');
      }
      final updated = sources
          .map((s) => s.id == sourceId ? s.copyWith(enabled: enabled) : s)
          .toList();
      if (!updated.any((s) => s.enabled)) {
        throw StateError('At least one source must remain enabled');
      }
      final merged = await _composeSources(current, updated);
      return _saveUnlocked(merged);
    });
  }

  static Future<Subscription> removeSource(String id, String sourceId) async {
    await ensurePayloadReady();
    return _withSubscriptionWriteLock(id, () async {
      final current = await _getUnlocked(id);
      if (current == null) throw StateError('Profile no longer exists');
      final sources = current.effectiveSources
          .where((s) => s.id != sourceId)
          .toList();
      if (sources.length == current.effectiveSources.length) {
        throw StateError('Source no longer exists');
      }
      if (sources.isEmpty || !sources.any((s) => s.enabled)) {
        throw StateError('At least one source must remain enabled');
      }
      final merged = await _composeSources(current, sources);
      return _saveUnlocked(merged);
    });
  }

  static String backgroundSourceRevision(
    Subscription profile,
    String sourceId,
  ) {
    final source = profile.effectiveSources
        .where((s) => s.id == sourceId)
        .firstOrNull;
    if (source == null) throw StateError('Source no longer exists');
    return _sourceRevision(profile, source);
  }

  static String _sourceRevision(
    Subscription profile,
    SubscriptionSource source,
  ) => sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'profile': profile.id,
            'source': source.id,
            'url': source.url,
            'updated': source.lastUpdated,
            'enabled': source.enabled,
            'disabled': profile.disableAutoUpdate,
            'autoRefreshEnabled': profile.autoRefreshMinutes > 0,
            'info': source.snapshot.info?.toMap(),
            'sendHwid': SubscriptionFetcher.sendHwidToProviders,
          }),
        ),
      )
      .toString();

  static String _sourceFailureCode(Object error) {
    final failure = classifySubscriptionFailure(error);
    return failure.httpStatus == null
        ? failure.kind.name
        : '${failure.kind.name}:${failure.httpStatus}';
  }

  static Future<Subscription> recordSourceFailure(
    String id,
    String sourceId,
    Object error, {
    String? expectedRevision,
  }) async {
    await ensurePayloadReady();
    return _withSubscriptionWriteLock(id, () async {
      final current = await _getUnlocked(id);
      if (current == null) throw StateError('Profile no longer exists');
      if (expectedRevision != null &&
          backgroundSourceRevision(current, sourceId) != expectedRevision) {
        throw StateError('Source changed during refresh');
      }
      final message = _sourceFailureCode(error);
      final sources = current.effectiveSources
          .map(
            (s) => s.id == sourceId
                ? s.copyWith(
                    lastAttempt: DateTime.now().millisecondsSinceEpoch,
                    lastError: message,
                  )
                : s,
          )
          .toList();
      if (!sources.any((s) => s.id == sourceId)) {
        throw StateError('Source no longer exists');
      }
      final updated = current.copyWith(sources: sources);
      if (current.sources.isEmpty) {
        // An implicit primary has no entry in the stored source payload map.
        // Persist its payload when materializing the source metadata.
        return _saveUnlocked(updated);
      }
      await _saveMetadataUnlocked(updated, flush: true);
      return updated;
    });
  }

  static Future<Subscription> refreshSource(
    String id,
    String sourceId, {
    bool allowInsecureTls = false,
    Duration? operationTimeout,
    SubscriptionFetchRouteAttemptCallback? onRouteAttempt,
  }) async {
    await ensurePayloadReady();
    final profile = await _withSubscriptionWriteLock(
      id,
      () async => getMetadata(id),
    );
    if (profile == null) throw StateError('Profile no longer exists');
    final source = profile.effectiveSources
        .where((s) => s.id == sourceId)
        .firstOrNull;
    if (source == null || !source.enabled) {
      throw StateError('Source is unavailable');
    }
    if (isLocalFileImportUrl(source.url)) {
      throw StateError('Manual imports cannot be refreshed');
    }
    final revision = backgroundSourceRevision(profile, sourceId);
    try {
      final result = await SubscriptionFetcher.fetch(
        source.url,
        requestInfo: source.snapshot.info,
        allowInsecureTls: allowInsecureTls,
        operationTimeout: operationTimeout,
        onRouteAttempt: onRouteAttempt,
      );
      return await _applySourceResult(id, sourceId, result, revision);
    } catch (error) {
      await recordSourceFailure(
        id,
        sourceId,
        error,
        expectedRevision: revision,
      );
      rethrow;
    }
  }

  static Future<Subscription> applyBackgroundSourceDownload(
    String id,
    String sourceId, {
    required String revision,
    required List<int> bytes,
    required Map<String, String> headers,
  }) async {
    await ensurePayloadReady();
    final profile = await _withSubscriptionWriteLock(
      id,
      () async => getMetadata(id),
    );
    if (profile == null ||
        backgroundSourceRevision(profile, sourceId) != revision) {
      throw StateError('Source changed since background download');
    }
    final source = profile.effectiveSources.firstWhere((s) => s.id == sourceId);
    final result = await SubscriptionFetcher.parseDownloadedResponse(
      url: source.url,
      bytes: bytes,
      headers: headers,
    );
    return _applySourceResult(id, sourceId, result, revision);
  }

  static Future<_RefreshedSourceContent> _buildRefreshedSourceContent(
    String id,
    String sourceId,
    FetchResult result,
  ) async {
    final metadata = getMetadata(id);
    final source = metadata?.effectiveSources
        .where((s) => s.id == sourceId)
        .firstOrNull;
    if (source == null) throw StateError('Source no longer exists');
    final payload = await _buildSubscriptionPayloadAsync(
      result.parseResult,
      providerName: _providerNameHint(
        customName: source.name,
        headerTitle: result.headerInfo.title,
      ),
    );
    if (!_hasUsableOutbounds(payload.outbounds)) {
      throw const SubscriptionContentException(
        SubscriptionContentFailureKind.noUsableProxies,
      );
    }
    return (
      rawContent: result.rawContent,
      info: result.headerInfo,
      outbounds: payload.outbounds,
      groups: payload.groups,
    );
  }

  static SubscriptionSource _applySourceDownload(
    SubscriptionSource source,
    _RefreshedSourceContent download,
    int attemptedAt,
  ) {
    final refreshed = _refreshSourceMetadata(
      source,
      download.info,
      attemptedAt,
    );
    return refreshed.copyWith(
      snapshot: refreshed.snapshot.copyWith(
        rawContent: download.rawContent,
        outbounds: _preserveUserState(
          source.snapshot.outbounds,
          download.outbounds,
        ),
        groups: download.groups,
        providerProfileParserVersion: _providerProfileParserVersion,
      ),
    );
  }

  static SubscriptionSource _refreshSourceMetadata(
    SubscriptionSource source,
    SubscriptionInfo header,
    int attemptedAt,
  ) {
    final old = source.snapshot;
    return source.copyWith(
      clearError: true,
      lastAttempt: attemptedAt,
      snapshot: old.copyWith(
        autoRefreshMinutes: header.updateIntervalHours != null
            ? header.updateIntervalHours! * 60
            : old.autoRefreshMinutes,
        lastUpdated: attemptedAt,
        info: header.copyWith(
          customUserAgent: old.info?.customUserAgent,
          customRequestHeader: old.info?.customRequestHeader,
          requireHwid: old.info?.requireHwid ?? false,
          customHwid: old.info?.customHwid,
          happCryptoLink: old.info?.happCryptoLink,
        ),
      ),
    );
  }

  static bool _canReuseRefreshedPayload(
    Subscription profile,
    FetchResult result,
  ) =>
      result.rawContent.isNotEmpty &&
      profile.providerProfileParserVersion == _providerProfileParserVersion &&
      profile.rawContent == result.rawContent &&
      _normalizeName(profile.info?.title) ==
          _normalizeName(result.headerInfo.title) &&
      profile.outbounds.isNotEmpty;

  static Subscription _metadataForExistingPayload(Subscription subscription) =>
      subscription.copyWith(
        rawContent: '',
        outbounds: const [],
        groups: const [],
        sources: [
          for (final source in subscription.sources)
            source.copyWith(
              snapshot: _metadataForExistingPayload(source.snapshot),
            ),
        ],
      );

  static Future<Subscription> _applySourceResult(
    String id,
    String sourceId,
    FetchResult result,
    String revision,
  ) async {
    return _withSubscriptionWriteLock(id, () async {
      final current = await _getUnlocked(id);
      if (current == null ||
          backgroundSourceRevision(current, sourceId) != revision) {
        throw StateError('Source changed during refresh');
      }
      final sources = current.effectiveSources;
      final source = sources.firstWhere((source) => source.id == sourceId);
      if (current.sources.isNotEmpty &&
          _canReuseRefreshedPayload(source.snapshot, result)) {
        final updated = _withRefreshedSourceMetadata(current, [
          for (final item in sources)
            if (item.id == sourceId)
              _refreshSourceMetadata(
                item,
                result.headerInfo,
                DateTime.now().millisecondsSinceEpoch,
              )
            else
              item,
        ]);
        await _saveMetadataUnlocked(
          _metadataForExistingPayload(updated),
          flush: true,
        );
        return updated;
      }
      final download = await _buildRefreshedSourceContent(id, sourceId, result);
      final merged = await _composeSources(
        current,
        sources,
        downloads: {sourceId: download},
      );
      return _saveUnlocked(merged);
    });
  }

  static Future<Subscription> _refreshProfileSources(
    Subscription profile, {
    required bool onlyDueSources,
    required bool allowInsecureTls,
    required DateTime deadline,
    int? requestGeneration,
    SubscriptionFetchRouteAttemptCallback? onRouteAttempt,
  }) async {
    final id = profile.id;
    final sendHwid = SubscriptionFetcher.sendHwidToProviders;
    final now = DateTime.now().millisecondsSinceEpoch;
    final sources = [
      for (final source in profile.sources)
        if (source.canRefresh &&
            (!onlyDueSources ||
                (profile.sourceAutoRefreshAtMillis(source) ??
                        double.infinity) <=
                    now))
          source,
    ];
    if (sources.isEmpty) {
      return (await get(id)) ?? (throw StateError('Profile no longer exists'));
    }
    final revisions = {
      for (final source in sources) source.id: _sourceRevision(profile, source),
    };
    final results = await runBoundedTasks<FetchResult>([
      for (final source in sources)
        () => SubscriptionFetcher.fetch(
          source.url,
          requestInfo: source.snapshot.info,
          allowInsecureTls: allowInsecureTls,
          operationTimeout: _remainingUntil(deadline),
          onRouteAttempt: onRouteAttempt,
        ),
    ], concurrency: 2);

    return _withSubscriptionWriteLock(id, () async {
      final current = await _getUnlocked(id);
      if (current == null) throw StateError('Profile no longer exists');
      void requireCurrentRequest() {
        if (SubscriptionFetcher.sendHwidToProviders != sendHwid ||
            (requestGeneration != null &&
                _refreshGenerations[id] != requestGeneration)) {
          throw StateError('Subscription request changed during refresh');
        }
      }

      requireCurrentRequest();
      final sourceIndices = {
        for (var index = 0; index < sources.length; index++)
          sources[index].id: index,
      };
      final downloads = <String, _RefreshedSourceContent>{};
      final updatedSources = <SubscriptionSource>[];
      final attemptedAt = DateTime.now().millisecondsSinceEpoch;
      Object? lastError;
      var failuresRecorded = false;
      var successes = 0;
      for (final source in current.effectiveSources) {
        final index = sourceIndices[source.id];
        if (index == null) {
          updatedSources.add(source);
          continue;
        }
        if (_sourceRevision(current, source) != revisions[source.id]) {
          lastError = StateError('Source changed during refresh');
          updatedSources.add(source);
          continue;
        }
        switch (results[index]) {
          case BoundedTaskSuccess(value: final result):
            try {
              if (_canReuseRefreshedPayload(source.snapshot, result)) {
                updatedSources.add(
                  _refreshSourceMetadata(
                    source,
                    result.headerInfo,
                    attemptedAt,
                  ),
                );
              } else {
                downloads[source.id] = await _buildRefreshedSourceContent(
                  id,
                  source.id,
                  result,
                );
                updatedSources.add(source);
              }
              successes++;
              continue;
            } catch (error) {
              lastError = error;
            }
          case BoundedTaskFailure(error: final error):
            lastError = error;
        }
        failuresRecorded = true;
        updatedSources.add(
          source.copyWith(
            lastAttempt: attemptedAt,
            lastError: _sourceFailureCode(lastError),
          ),
        );
      }
      requireCurrentRequest();
      if (successes == 0) {
        if (failuresRecorded) {
          await _saveMetadataUnlocked(
            current.copyWith(sources: updatedSources),
            flush: true,
          );
        }
        throw lastError ?? StateError('Sources changed during refresh');
      }
      if (downloads.isEmpty) {
        final updated = _withRefreshedSourceMetadata(current, updatedSources);
        await _saveMetadataUnlocked(
          _metadataForExistingPayload(updated),
          flush: true,
        );
        return updated;
      }
      final merged = await _composeSources(
        current,
        updatedSources,
        downloads: downloads,
      );
      requireCurrentRequest();
      return _saveUnlocked(merged);
    });
  }

  static String backgroundRevision(Subscription subscription) => sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'url': subscription.url,
            'sendHwid': SubscriptionFetcher.sendHwidToProviders,
            'updated': subscription.lastUpdated,
            'payloadRevision': subscription.payloadRevision,
            'info': subscription.info?.toMap(),
            'disabled': subscription.disableAutoUpdate,
            'interval': subscription.autoRefreshMinutes,
            'sources': subscription.sources
                .map((s) => s.toMetadataMap())
                .toList(),
          }),
        ),
      )
      .toString();

  static String _requestRevision(
    Subscription subscription, {
    bool allowInsecureTls = false,
  }) => sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'url': subscription.url,
            'sources': subscription.sources
                .map(
                  (s) => {
                    'id': s.id,
                    'url': s.url,
                    'enabled': s.enabled,
                    'info': s.snapshot.info?.toMap(),
                  },
                )
                .toList(),
            'allowInsecureTls': allowInsecureTls,
            'sendHwid': SubscriptionFetcher.sendHwidToProviders,
            'userAgent': subscription.info?.customUserAgent,
            'headers': subscription.info?.customRequestHeader,
            'requireHwid': subscription.info?.requireHwid ?? false,
            'hwid': subscription.info?.customHwid,
          }),
        ),
      )
      .toString();

  static Future<Subscription> applyBackgroundDownload(
    String id, {
    required String revision,
    required List<int> bytes,
    required Map<String, String> headers,
  }) async {
    await ensurePayloadReady();
    final existing = await get(id);
    if (existing == null || backgroundRevision(existing) != revision) {
      throw StateError('Subscription changed since background download');
    }
    final result = await SubscriptionFetcher.parseDownloadedResponse(
      url: existing.url,
      bytes: bytes,
      headers: headers,
    );
    return _refresh(
      id,
      allowInsecureTls: false,
      downloadedResult: result,
      expectedRevision: revision,
    );
  }

  /// Refreshes an existing subscription (re-fetches from URL).
  ///
  /// Returns the updated [Subscription].
  static Future<Subscription> refresh(
    String id, {
    bool onlyDueSources = false,
    Duration? operationTimeout,
    bool allowInsecureTls = false,
    SubscriptionFetchRouteAttemptCallback? onRouteAttempt,
  }) {
    final current = _metaBox?.isOpen == true ? getMetadata(id) : null;
    final requestRevision = current == null
        ? null
        : '${_requestRevision(current, allowInsecureTls: allowInsecureTls)}/$onlyDueSources';
    final inFlight = _refreshesInFlight[id];
    if (inFlight != null && inFlight.requestRevision == requestRevision) {
      return inFlight.future;
    }
    final generation = ++_nextRefreshGeneration;
    _refreshGenerations[id] = generation;
    final operation = _refresh(
      id,
      requestGeneration: generation,
      onlyDueSources: onlyDueSources,
      operationTimeout: operationTimeout,
      allowInsecureTls: allowInsecureTls,
      onRouteAttempt: onRouteAttempt,
    );
    _refreshesInFlight[id] = (
      future: operation,
      requestRevision: requestRevision,
    );
    return operation.whenComplete(() {
      if (identical(_refreshesInFlight[id]?.future, operation)) {
        _refreshesInFlight.remove(id);
      }
    });
  }

  static Future<Subscription> _refresh(
    String id, {
    bool onlyDueSources = false,
    Duration? operationTimeout,
    required bool allowInsecureTls,
    SubscriptionFetchRouteAttemptCallback? onRouteAttempt,
    FetchResult? downloadedResult,
    String? expectedRevision,
    int? requestGeneration,
  }) async {
    final totalStopwatch = Stopwatch()..start();
    final payloadOpenStopwatch = Stopwatch()..start();
    await ensurePayloadReady();
    payloadOpenStopwatch.stop();
    final metadataStopwatch = Stopwatch()..start();
    final existingBeforeFetch = getMetadata(id);
    final requestRevision = existingBeforeFetch == null
        ? null
        : _requestRevision(
            existingBeforeFetch,
            allowInsecureTls: allowInsecureTls,
          );
    metadataStopwatch.stop();
    if (existingBeforeFetch == null) {
      throw StateError('Subscription $id not found');
    }
    if (expectedRevision != null &&
        backgroundRevision(existingBeforeFetch) != expectedRevision) {
      throw StateError('Subscription changed since background download');
    }
    if (onlyDueSources && downloadedResult == null) {
      final due = existingBeforeFetch.nextAutoRefreshAtMillis();
      if (due == null || due > DateTime.now().millisecondsSinceEpoch) {
        return (await _getInBackground(id)) ?? existingBeforeFetch;
      }
    }
    if (existingBeforeFetch.sources.isNotEmpty && downloadedResult == null) {
      return _refreshProfileSources(
        existingBeforeFetch,
        onlyDueSources: onlyDueSources,
        allowInsecureTls: allowInsecureTls,
        deadline: _operationDeadline(operationTimeout),
        requestGeneration: requestGeneration,
        onRouteAttempt: onRouteAttempt,
      );
    }
    if (isLocalFileImportUrl(existingBeforeFetch.url)) {
      throw StateError('Manual imports cannot be refreshed');
    }

    final deadline = _operationDeadline(operationTimeout);
    final fetchStopwatch = Stopwatch()..start();
    final result = await _withDeadline(
      downloadedResult != null
          ? Future.value(downloadedResult)
          : SubscriptionFetcher.fetch(
              existingBeforeFetch.url,
              requestInfo: existingBeforeFetch.info,
              operationTimeout: _remainingUntil(deadline),
              allowInsecureTls: allowInsecureTls,
              onRouteAttempt: onRouteAttempt,
            ),
      deadline,
      'subscription refresh',
    );
    fetchStopwatch.stop();
    final lockWaitStopwatch = Stopwatch()..start();
    return _withSubscriptionWriteLock(id, () async {
      lockWaitStopwatch.stop();
      final lockReadStopwatch = Stopwatch()..start();
      final existing = await _getUnlocked(id);
      lockReadStopwatch.stop();
      if (existing == null) {
        throw StateError('Subscription $id not found');
      }
      if ((requestGeneration != null &&
              _refreshGenerations[id] != requestGeneration) ||
          _requestRevision(existing, allowInsecureTls: allowInsecureTls) !=
              requestRevision) {
        throw StateError('Subscription request changed during refresh');
      }
      if (expectedRevision != null &&
          backgroundRevision(existing) != expectedRevision) {
        throw StateError('Subscription changed since background download');
      }
      final existingMovedUrl = existing.info?.newUrl;
      final nextMovedUrl = result.headerInfo.newUrl;
      final preserveMovedIgnore =
          existing.info?.ignoreSubscriptionMoved == true &&
          existingMovedUrl != null &&
          existingMovedUrl.isNotEmpty &&
          existingMovedUrl == nextMovedUrl;

      final metadata = existing.copyWith(
        lastUpdated: DateTime.now().millisecondsSinceEpoch,
        autoRefreshMinutes:
            !existing.autoRefreshOverridden &&
                result.headerInfo.updateIntervalHours != null
            ? result.headerInfo.updateIntervalHours! * 60
            : existing.autoRefreshMinutes,
        info: result.headerInfo.copyWith(
          happCryptoLink: existing.info?.happCryptoLink,
          ignoreSubscriptionMoved: preserveMovedIgnore,
          customUserAgent: existing.info?.customUserAgent,
          customRequestHeader: existing.info?.customRequestHeader,
          requireHwid: existing.info?.requireHwid ?? false,
          customHwid: existing.info?.customHwid,
        ),
      );
      if (_canReuseRefreshedPayload(existing, result)) {
        await _saveMetadataUnlocked(
          _metadataForExistingPayload(metadata),
          flush: true,
        );
        _logLikelyHwidWarning(metadata);
        AppLogStore.debug(
          'subscription refresh timing',
          'totalMs=${totalStopwatch.elapsedMilliseconds} '
              'fetchMs=${fetchStopwatch.elapsedMilliseconds} payloadReused=true',
        );
        return metadata;
      }

      final buildStopwatch = Stopwatch()..start();
      final payload = await _withDeadline(
        _buildSubscriptionPayloadAsync(
          result.parseResult,
          providerName: _providerNameHint(
            customName: existing.name,
            headerTitle: result.headerInfo.title ?? existing.info?.title,
          ),
        ),
        deadline,
        'subscription refresh',
      );
      buildStopwatch.stop();
      final outbounds = payload.outbounds;
      if (!_hasUsableOutbounds(outbounds)) {
        throw payload.warning ??
            SubscriptionContentException(
              result.parseResult.hasUnsupportedWireGuard
                  ? SubscriptionContentFailureKind.wireGuardUnsupported
                  : SubscriptionContentFailureKind.noUsableProxies,
            );
      }
      final preserveStopwatch = Stopwatch()..start();
      final (
        preservedOutbounds,
        selectedTag,
      ) = await _prepareRefreshedOutbounds(
        existing.outbounds,
        outbounds,
        payload.groups,
        existing.selectedProxyTag,
      );
      preserveStopwatch.stop();
      if ((requestGeneration != null &&
              _refreshGenerations[id] != requestGeneration) ||
          _requestRevision(existing, allowInsecureTls: allowInsecureTls) !=
              requestRevision) {
        throw StateError('Subscription request changed during refresh');
      }

      final updated = metadata.copyWith(
        selectedProxyTag: selectedTag,
        rawContent: result.rawContent,
        outbounds: preservedOutbounds,
        groups: payload.groups,
        providerProfileParserVersion: _providerProfileParserVersion,
      );
      _logLikelyHwidWarning(updated);
      final saveStopwatch = Stopwatch()..start();
      final saved = await _saveUnlocked(
        _preserveProviderProfileState(existing, updated),
      );
      saveStopwatch.stop();
      totalStopwatch.stop();
      AppLogStore.info(
        'subscription refresh timing',
        'totalMs=${totalStopwatch.elapsedMilliseconds} '
            'payloadOpenMs=${payloadOpenStopwatch.elapsedMilliseconds} '
            'metadataMs=${metadataStopwatch.elapsedMilliseconds} '
            'fetchMs=${fetchStopwatch.elapsedMilliseconds} '
            'buildMs=${buildStopwatch.elapsedMilliseconds} '
            'lockWaitMs=${lockWaitStopwatch.elapsedMilliseconds} '
            'lockReadMs=${lockReadStopwatch.elapsedMilliseconds} '
            'preserveMs=${preserveStopwatch.elapsedMilliseconds} '
            'saveMs=${saveStopwatch.elapsedMilliseconds} '
            'nodes=${preservedOutbounds.length}',
      );
      return saved;
    });
  }

  /// Rebuilds outbounds from saved raw content without fetching the network URL.
  ///
  /// This is useful when parsing rules change and we want to re-interpret the
  /// already stored subscription payload.
  static Future<Subscription> reparseFromRaw(String id) async {
    await ensurePayloadReady();
    final existingBeforeParse = await _getInBackground(id);
    if (existingBeforeParse == null) {
      throw StateError('Subscription $id not found');
    }
    if (existingBeforeParse.isLocalList) {
      throw StateError('A local list is maintained as parsed outbounds');
    }
    return _reparseSnapshot(existingBeforeParse);
  }

  static bool _couldContainLegacyXray(String raw) {
    final sample = SubscriptionParser.jsonDocumentText(raw);
    return sample != null &&
        sample.contains('"outbounds"') &&
        sample.contains('"protocol"');
  }

  static bool _shouldReparseStoredProviderProfile(Subscription subscription) {
    final version = subscription.providerProfileParserVersion;
    final raw = subscription.rawContent;
    if (version >= _providerProfileParserVersion || raw.trim().isEmpty) {
      return false;
    }
    // Since version 7 a rejection is recorded on the profile or its balancer.
    // Leave working profiles alone, even in a multi-source subscription.
    if (subscription.groups.any(
      (group) => group.config[xrayProfileUnsupportedKey] != null,
    )) {
      return true;
    }
    if (version >= 7) return false;
    if (version < _legacyXrayProfileParserVersion &&
        (_couldContainLegacyXray(raw) ||
            subscription.groups.any(
              (group) => group.config[xrayProfileKey] == true,
            ))) {
      return true;
    }
    return SubscriptionParser.couldContainXrayCompatibilityChanges(raw);
  }

  static bool _isProviderProfileMigrationResult(ParseResult result) =>
      result.format == SubscriptionFormat.xrayConfig ||
      result.outbounds.any((outbound) {
        final transport = outbound['transport'];
        return outbound.containsKey(xrayFragmentKey) ||
            transport is Map && transport['type'] == 'xhttp';
      });

  static bool _needsProviderProfileMigration(Subscription subscription) {
    if (subscription.providerProfileParserVersion >=
            _providerProfileParserVersion ||
        subscription.isLocalList) {
      return false;
    }
    if (subscription.sources.isNotEmpty) {
      return subscription.sources.any(
        (source) => _shouldReparseStoredProviderProfile(source.snapshot),
      );
    }
    return _shouldReparseStoredProviderProfile(subscription);
  }

  /// Upgrades the subscription payload before capturing a runtime snapshot.
  static Future<void> ensureProviderProfileMigration(String id) async {
    final metadata = getMetadata(id);
    if (metadata == null ||
        metadata.isLocalList ||
        metadata.providerProfileParserVersion >=
            _providerProfileParserVersion ||
        _checkedProviderProfileRevisions[id] == metadata.payloadRevision ||
        (!metadata.hasRawPayload &&
            !metadata.sources.any((source) => source.snapshot.hasRawPayload))) {
      return;
    }
    final subscription = await _getInBackground(id);
    if (subscription != null) await _migrateProviderProfiles(subscription);
  }

  static Future<Subscription> _migrateProviderProfiles(
    Subscription subscription,
  ) async {
    if (_checkedProviderProfileRevisions[subscription.id] ==
        subscription.payloadRevision) {
      return subscription;
    }
    if (!_needsProviderProfileMigration(subscription)) {
      _checkedProviderProfileRevisions[subscription.id] =
          subscription.payloadRevision;
      return subscription;
    }
    final key = '${subscription.id}:${subscription.payloadRevision}';
    final migration = _providerProfileMigrations.putIfAbsent(key, () async {
      try {
        final migrated = await _reparseSnapshot(
          subscription,
          migrateProviderProfiles: true,
        );
        _checkedProviderProfileRevisions[migrated.id] =
            migrated.payloadRevision;
        return migrated;
      } on StateError {
        // The user or a concurrent refresh may already have stored a new revision.
        return await _getInBackground(subscription.id) ?? subscription;
      } on SubscriptionContentException {
        _checkedProviderProfileRevisions[subscription.id] =
            subscription.payloadRevision;
        return subscription;
      } on XrayImportException {
        _checkedProviderProfileRevisions[subscription.id] =
            subscription.payloadRevision;
        return subscription;
      }
    });
    try {
      return await migration;
    } finally {
      if (identical(_providerProfileMigrations[key], migration)) {
        unawaited(_providerProfileMigrations.remove(key));
      }
    }
  }

  static Future<Subscription> _reparseSnapshot(
    Subscription existingBeforeParse, {
    bool migrateProviderProfiles = false,
  }) async {
    final id = existingBeforeParse.id;
    if (existingBeforeParse.sources.isNotEmpty) {
      final parsed =
          <
            String,
            ({List<Outbound> outbounds, List<SubscriptionGroup> groups})
          >{};
      for (final source in existingBeforeParse.sources) {
        if (migrateProviderProfiles &&
            !_shouldReparseStoredProviderProfile(source.snapshot)) {
          continue;
        }
        final result = await SubscriptionParser.parseInBackground(
          source.snapshot.rawContent,
        );
        if (migrateProviderProfiles &&
            !_isProviderProfileMigrationResult(result)) {
          continue;
        }
        final payload = await _buildSubscriptionPayloadAsync(
          result,
          providerName: source.name,
        );
        if (!_hasUsableOutbounds(payload.outbounds)) {
          if (migrateProviderProfiles) {
            // Keep the saved data for this source and migrate the other sources.
            continue;
          }
          throw payload.warning ??
              const SubscriptionContentException(
                SubscriptionContentFailureKind.noUsableProxies,
              );
        }
        parsed[source.id] = (
          outbounds: payload.outbounds,
          groups: payload.groups,
        );
      }
      return _withSubscriptionWriteLock(id, () async {
        final current = await _getUnlocked(id);
        if (current == null ||
            current.payloadRevision != existingBeforeParse.payloadRevision) {
          throw StateError('Profile changed while reparsing');
        }
        if (parsed.isEmpty) return current;
        final sources = current.sources
            .map(
              (s) => !parsed.containsKey(s.id)
                  ? s
                  : s.copyWith(
                      snapshot: s.snapshot.copyWith(
                        outbounds: _preserveUserState(
                          s.snapshot.outbounds,
                          parsed[s.id]!.outbounds,
                        ),
                        groups: parsed[s.id]!.groups,
                        providerProfileParserVersion:
                            _providerProfileParserVersion,
                      ),
                    ),
            )
            .toList();
        final updated = await _composeSources(current, sources);
        return _saveUnlocked(
          migrateProviderProfiles
              ? _preserveMigratedServerSelection(current, updated)
              : updated,
        );
      });
    }
    final rawContent = existingBeforeParse.rawContent.trim();
    if (rawContent.isEmpty) {
      throw const SubscriptionContentException(
        SubscriptionContentFailureKind.emptyResponse,
      );
    }

    final parseResult = await SubscriptionParser.parseInBackground(rawContent);
    if (migrateProviderProfiles &&
        !_isProviderProfileMigrationResult(parseResult)) {
      return _withSubscriptionWriteLock(id, () async {
        final existing = await _getUnlocked(id);
        if (existing == null ||
            existing.payloadRevision != existingBeforeParse.payloadRevision) {
          throw StateError('Profile changed while reparsing');
        }
        final updated = existing.copyWith(
          providerProfileParserVersion: _providerProfileParserVersion,
        );
        await _saveMetadataUnlocked(updated);
        return updated;
      });
    }
    if (parseResult.outbounds.isEmpty) {
      throw _xrayImportWarning(parseResult.warnings) ??
          SubscriptionContentException(
            parseResult.hasUnsupportedWireGuard
                ? SubscriptionContentFailureKind.wireGuardUnsupported
                : SubscriptionContentFailureKind.noUsableProxies,
          );
    }

    final payload = await _buildSubscriptionPayloadAsync(
      parseResult,
      providerName: _providerNameHint(
        customName: existingBeforeParse.name,
        headerTitle: existingBeforeParse.info?.title,
      ),
    );
    final reparsedOutbounds = payload.outbounds;
    if (!_hasUsableOutbounds(reparsedOutbounds)) {
      throw payload.warning ??
          const SubscriptionContentException(
            SubscriptionContentFailureKind.noUsableProxies,
          );
    }

    return _withSubscriptionWriteLock(id, () async {
      final existing = await _getUnlocked(id);
      if (existing == null) {
        throw StateError('Subscription $id not found');
      }
      if (existing.payloadRevision != existingBeforeParse.payloadRevision ||
          existing.rawContent != existingBeforeParse.rawContent) {
        throw StateError('Subscription $id changed while reparsing');
      }
      final preservedOutbounds = _preserveUserState(
        existing.outbounds,
        reparsedOutbounds,
      );

      final updated = existing.copyWith(
        providerProfileParserVersion: _providerProfileParserVersion,
        selectedProxyTag: _selectedProxyTagForOutbounds(
          preservedOutbounds,
          preferredTag: existing.selectedProxyTag,
          groups: payload.groups,
        ),
        outbounds: preservedOutbounds,
        groups: payload.groups,
      );
      final restored = _preserveProviderProfileState(existing, updated);
      return _saveUnlocked(
        migrateProviderProfiles
            ? _preserveMigratedServerSelection(existing, restored)
            : restored,
      );
    });
  }

  static Subscription _preserveMigratedServerSelection(
    Subscription previous,
    Subscription updated,
  ) {
    final identities = <String, String>{
      for (final node in previous.outbounds)
        if (node.tag == previous.selectedProxyTag ||
            previous.proxyPins.containsKey(node.tag))
          node.tag: ?_outboundPinIdentity(node),
    };
    if (identities.isEmpty) return updated;
    final wanted = identities.values.toSet();
    final newTags = <String, List<String>>{};
    for (final node in updated.outbounds) {
      final identity = _outboundPinIdentity(node);
      if (identity != null && wanted.contains(identity)) {
        newTags.putIfAbsent(identity, () => []).add(node.tag);
      }
    }

    String? replacement(String tag, String identity) {
      final candidates = newTags[identity];
      return candidates?.contains(tag) == true ? tag : candidates?.singleOrNull;
    }

    final selected = previous.selectedProxyTag;
    final identity = identities[selected];
    return updated.copyWith(
      selectedProxyTag: identity == null
          ? updated.selectedProxyTag
          : _selectedProxyTagForOutbounds(
              updated.outbounds,
              preferredTag: replacement(selected, identity),
              groups: updated.groups,
            ),
      proxyPins: {
        ...updated.proxyPins,
        for (final entry in previous.proxyPins.entries)
          if (identities[entry.key] == entry.value)
            ?replacement(entry.key, entry.value): entry.value,
      },
    );
  }

  static Future<void> moveUp(String id) async {
    final subscriptions = getAllMetadata();
    final index = subscriptions.indexWhere(
      (subscription) => subscription.id == id,
    );
    if (index <= 0) {
      return;
    }
    final reordered = subscriptions.toList(growable: false);
    final previous = reordered[index - 1];
    reordered[index - 1] = reordered[index];
    reordered[index] = previous;
    await _saveOrdered(reordered);
  }

  static Future<void> reorder(List<Subscription> subscriptions) async {
    await _saveOrdered(subscriptions);
  }

  static Future<void> cachePayloadSummaries(
    Map<
      String,
      ({int visibleProxyCount, bool hasRawPayload, String payloadRevision})
    >
    summaries,
  ) async {
    if (summaries.isEmpty) {
      return;
    }
    for (final entry in summaries.entries) {
      await _withSubscriptionWriteLock(entry.key, () async {
        final raw = _metaStore.get(entry.key);
        if (raw is! String) return;
        late final Subscription current;
        try {
          current = Subscription.fromMetadataMap(
            jsonDecode(raw) as Map<String, dynamic>,
          );
        } catch (_) {
          // Leave corrupt metadata untouched; getAllMetadata already skips it.
          return;
        }
        // The payload may have changed while the sheet was decoding it.
        // Never let an old zero overwrite a newer refresh result.
        if (current.payloadRevision != entry.value.payloadRevision ||
            current.cachedVisibleProxyCount > 0) {
          return;
        }
        if (current.cachedVisibleProxyCount == entry.value.visibleProxyCount &&
            current.hasRawPayload == entry.value.hasRawPayload) {
          return;
        }
        final updated = current.copyWith(
          cachedVisibleProxyCount: entry.value.visibleProxyCount,
          hasRawPayload: entry.value.hasRawPayload,
        );
        await _metaStore.put(entry.key, _encodeStoredMetadata(updated));
      });
    }
  }

  // ─────────────────── Helpers ───────────────────

  static String _selectedProxyTagForOutbounds(
    List<Outbound> outbounds, {
    String? preferredTag,
    List<SubscriptionGroup> groups = const [],
  }) {
    return ProxySelectionCatalog(
      outbounds,
      groups,
    ).resolveSelection(preferredTag ?? '');
  }

  static bool _hasUsableOutbounds(List<Outbound> outbounds) {
    return outbounds.any(
      (outbound) =>
          !outbound.info.deleted && outbound.config['_group_only'] != true,
    );
  }

  static Future<(List<Outbound>, String)> _prepareRefreshedOutbounds(
    List<Outbound> previousOutbounds,
    List<Outbound> newOutbounds,
    List<SubscriptionGroup> groups,
    String preferredTag,
  ) => Isolate.run(() {
    final preserved = _preserveUserState(previousOutbounds, newOutbounds);
    return (
      preserved,
      _selectedProxyTagForOutbounds(
        preserved,
        preferredTag: preferredTag,
        groups: groups,
      ),
    );
  }, debugName: 'meow-preserve-subscription-refresh');

  /// Converts parsed outbound configs into [Outbound] model objects.
  static List<Outbound> _buildOutbounds(
    List<Map<String, dynamic>> parsedConfigs,
  ) {
    final payload = _buildOutboundModels(parsedConfigs);
    _logBuildWarningEntries(payload.warnings);
    return payload.outbounds;
  }

  static Future<
    ({
      List<Outbound> outbounds,
      List<SubscriptionGroup> groups,
      XrayImportException? warning,
    })
  >
  _buildSubscriptionPayloadAsync(
    ParseResult parseResult, {
    String? providerName,
  }) async {
    final payload = await Isolate.run(() {
      final normalizedGroups = parseResult.groups
          .map((entry) => entry.toMap())
          .toList(growable: false);
      final built = _buildOutboundModels(
        parseResult.outbounds,
        normalizedGroups,
        providerName,
      );
      return (
        outbounds: built.outbounds,
        groups: built.groups
            .where((group) => group.outboundTags.isNotEmpty)
            .toList(growable: false),
        warnings: built.warnings,
      );
    }, debugName: 'meow-build-subscription-payload');
    final warnings = [...parseResult.warnings, ...payload.warnings];
    _logBuildWarningEntries(warnings);
    return (
      outbounds: payload.outbounds,
      groups: payload.groups,
      warning: parseResult.format == SubscriptionFormat.xrayConfig
          ? _xrayImportWarning(warnings)
          : null,
    );
  }

  static XrayImportException? _xrayImportWarning(List<String> warnings) =>
      warnings.isEmpty ? null : XrayImportException(warnings.first);

  static ({
    List<Map<String, dynamic>> outbounds,
    List<Map<String, dynamic>> groups,
    List<String> warnings,
  })
  _buildOutboundPayload(
    List<Map<String, dynamic>> parsedConfigs, [
    List<Map<String, dynamic>> parsedGroups = const [],
    String? providerName,
  ]) {
    final built = _buildOutboundModels(
      parsedConfigs,
      parsedGroups,
      providerName,
    );
    return (
      outbounds: built.outbounds
          .map((entry) => entry.toMap())
          .toList(growable: false),
      groups: built.groups
          .map((entry) => entry.toMap())
          .toList(growable: false),
      warnings: built.warnings,
    );
  }

  static ({
    List<Outbound> outbounds,
    List<SubscriptionGroup> groups,
    List<String> warnings,
  })
  _buildOutboundModels(
    List<Map<String, dynamic>> parsedConfigs, [
    List<Map<String, dynamic>> parsedGroups = const [],
    String? providerName,
  ]) {
    final lagomProfile = _looksLikeLagomProviderName(providerName);
    final buildConfigs = lagomProfile
        ? _normalizeLagomConfigs(parsedConfigs)
        : parsedConfigs;
    final buildGroups = lagomProfile
        ? _normalizeLagomGroups(buildConfigs, parsedGroups)
        : parsedGroups;
    final outbounds = <Outbound>[];
    final groups = <SubscriptionGroup>[];
    final warnings = <String>[];
    final usedTags = <String>{xrayProfileRejectTag};
    final sourceScopeToTagToTags = <String, Map<String, List<String>>>{};
    final nativeDetours = <String, ({String scope, String target})>{};

    for (var i = 0; i < buildConfigs.length; i++) {
      final config = Map<String, dynamic>.from(buildConfigs[i]);

      // Extract and remove the _name meta field
      final rawName = (config.remove('_name') ?? 'Proxy ${i + 1}') as String;
      final sourceTag = config.remove('_source_tag')?.toString().trim() ?? '';
      final sourceScope =
          config.remove('_source_scope')?.toString().trim() ?? '';
      final detourSourceTag =
          config.remove('_detour_source_tag')?.toString().trim() ?? '';
      config.remove('_source_profile_name');
      if (sourceScope.startsWith('xray-') && sourceTag.isNotEmpty) {
        config[xraySourceOutboundTagKey] = sourceTag;
      }
      final countryOverride = _normalizeCountryCode(
        config.remove('_country_override')?.toString(),
      );
      final parsedName = _extractCountryFromName(rawName);
      final name = parsedName.name;

      final validationError = ParsedOutboundSchema.validate(config);
      if (validationError != null) {
        warnings.add('Skipping outbound "$name": $validationError');
        continue;
      }

      // Generate a unique tag
      final type = (config['type'] ?? 'proxy') as String;
      var tag = _uniqueTag('$type-$i', usedTags);
      // Try to use name-based tag
      final sanitized = _sanitizeTag(name);
      if (sanitized.isNotEmpty &&
          !usedTags.contains(sanitized) &&
          !isReservedProxyTag(sanitized)) {
        tag = sanitized;
      }
      usedTags.add(tag);
      if (sourceTag.isNotEmpty) {
        sourceScopeToTagToTags
            .putIfAbsent(sourceScope, () => <String, List<String>>{})
            .putIfAbsent(sourceTag, () => <String>[])
            .add(tag);
      }
      if (detourSourceTag.isNotEmpty) {
        final resolvedDetourTags =
            sourceScopeToTagToTags[sourceScope]?[detourSourceTag] ??
            const <String>[];
        if (resolvedDetourTags.isNotEmpty) {
          config['detour'] = resolvedDetourTags.last;
        } else {
          warnings.add('Skipping outbound "$name": missing chain detour');
          continue;
        }
      }

      // Set the tag in the config
      config['tag'] = tag;
      final xrayDetour =
          sourceScope.startsWith('xray-') &&
          !(lagomProfile &&
              sourceTag == _lagomWhitelistProxySourceTag &&
              config['_group_only'] == true);
      if ((sourceScope.startsWith('singbox-') || xrayDetour) &&
          config['detour'] is String) {
        nativeDetours[tag] = (
          scope: sourceScope,
          target: config['detour'] as String,
        );
      }

      outbounds.add(
        Outbound(
          tag: tag,
          name: name,
          config: config,
          info: OutboundInfo(
            country: countryOverride ?? parsedName.countryCode,
          ),
        ),
      );
    }

    final parsedGroupModels = buildGroups
        .map(ParsedOutboundGroup.fromMap)
        .toList();
    final xrayProfileNames = <String, int>{};
    final xrayBalancersByScope = <String, List<ParsedOutboundGroup>>{};
    for (final group in parsedGroupModels) {
      if (group.config[xrayProfileKey] == true) {
        xrayProfileNames.update(
          group.name,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      } else if (group.config[xrayProfileBalancerKey] == true) {
        xrayBalancersByScope
            .putIfAbsent(group.sourceScope, () => [])
            .add(group);
      }
    }
    final outboundsByTag = {
      for (final outbound in outbounds) outbound.tag: outbound,
    };
    final groupTags = <String>[];
    final sourceGroups = <String, Map<String, ParsedOutboundGroup>>{};
    final sourceGroupTags = <String, Map<String, String>>{};
    final directByScope = <String, Map<String, Map<String, dynamic>>>{};
    for (final group in parsedGroupModels) {
      final direct = group.config['_direct_outbounds'];
      if (direct is! Map) continue;
      final scoped = directByScope.putIfAbsent(group.sourceScope, () => {});
      for (final entry in direct.entries) {
        final source = entry.key.toString();
        if (scoped.containsKey(source) || entry.value is! Map) continue;
        final tag = _uniqueTag(
          'provider-${group.sourceScope}-$source',
          usedTags,
        );
        usedTags.add(tag);
        scoped[source] = Map<String, dynamic>.from(entry.value as Map)
          ..['tag'] = tag;
        sourceScopeToTagToTags.putIfAbsent(
          group.sourceScope,
          () => {},
        )[source] = [
          tag,
        ];
      }
    }
    for (final group in parsedGroupModels) {
      var tag = _uniqueTag(
        group.config[xrayProfileKey] == true
            ? _xrayProfileTagSeed(
                group,
                disambiguate:
                    group.name == 'Xray profile' ||
                    (xrayProfileNames[group.name] ?? 0) > 1,
                scopedTags:
                    sourceScopeToTagToTags[group.sourceScope] ?? const {},
                scopedBalancers:
                    xrayBalancersByScope[group.sourceScope] ?? const [],
                outboundsByTag: outboundsByTag,
              )
            : lagomProfile &&
                  group.sourceTag.trim().toLowerCase() ==
                      _lagomWhitelistDetourTag
            ? _lagomWhitelistDetourTag
            : _groupTagSeed(group.sourceTag, group.name, groupTags.length),
        usedTags,
      );
      if (isReservedProxyTag(tag)) {
        tag = _uniqueTag('group-${groupTags.length + 1}', usedTags);
      }
      usedTags.add(tag);
      groupTags.add(tag);
      sourceGroups.putIfAbsent(group.sourceScope, () => {})[group.sourceTag] =
          group;
      sourceGroupTags.putIfAbsent(
        group.sourceScope,
        () => {},
      )[group.sourceTag] = tag;
    }
    for (var i = 0; i < outbounds.length; i++) {
      final outbound = outbounds[i];
      final detour = nativeDetours[outbound.tag];
      if (detour == null) continue;
      final leaf =
          sourceScopeToTagToTags[detour.scope]?[detour.target]?.firstOrNull;
      final resolved = detour.scope.startsWith('xray-')
          ? leaf
          : sourceGroupTags[detour.scope]?[detour.target] ?? leaf;
      if (resolved == null) {
        warnings.add(
          'Skipping outbound "${outbound.name}": missing chain detour',
        );
        outbounds.removeAt(i--);
        for (final tags
            in sourceScopeToTagToTags[detour.scope]?.values ??
                const <List<String>>[]) {
          tags.remove(outbound.tag);
        }
        continue;
      }
      outbounds[i] = outbound.copyWith(
        config: {...outbound.config, 'detour': resolved},
      );
    }
    for (var i = 0; i < parsedGroupModels.length; i++) {
      final group = parsedGroupModels[i];
      final sourceTagToTags =
          sourceScopeToTagToTags[group.sourceScope] ??
          (group.sourceScope.isEmpty
              ? _mergeSourceTagScopes(sourceScopeToTagToTags.values)
              : const <String, List<String>>{});
      final memberTags = <String>[];
      final seenMembers = <String>{};
      final scopedGroups = sourceGroups[group.sourceScope]!;
      final scopedGroupTags = sourceGroupTags[group.sourceScope]!;
      final fallbackGroup = group.config[xrayProfileFallbackBalancerKey] == true
          ? scopedGroupTags[group.sourceFallbackTag]
          : null;
      final fallbackTags = group.config[xrayProfileFallbackBalancerKey] == true
          ? [?fallbackGroup]
          : sourceTagToTags[group.sourceFallbackTag] ?? const <String>[];
      // Resolve leaves for existing runtime checks, while preserving the direct
      // hierarchy separately for presentation and native sing-box export.
      void collectMembers(Iterable<String> references) {
        final pending = references.toList().reversed.toList();
        final visited = <String>{group.sourceTag};
        while (pending.isNotEmpty) {
          final sourceTag = pending.removeLast();
          if (!visited.add(sourceTag)) continue;
          final nested = scopedGroups[sourceTag];
          if (nested != null) {
            if (nested.sourceOutboundTags.isNotEmpty) {
              pending.addAll(nested.sourceOutboundTags.reversed);
            } else if (nested.config[xrayProfileBalancerKey] == true) {
              if (nested.sourceFallbackTag case final fallback?) {
                pending.add(fallback);
              }
            }
            continue;
          }
          final resolvedTags = sourceTagToTags[sourceTag] ?? const <String>[];
          for (final resolvedTag in resolvedTags) {
            if (seenMembers.add(resolvedTag)) memberTags.add(resolvedTag);
          }
        }
      }

      collectMembers(group.sourceOutboundTags);
      final fallbackOnly =
          memberTags.isEmpty && group.config[xrayProfileBalancerKey] == true;
      if (fallbackOnly) {
        if (fallbackGroup != null) {
          collectMembers([group.sourceFallbackTag!]);
        } else {
          memberTags.addAll(fallbackTags);
        }
      }
      if (memberTags.isEmpty) {
        continue;
      }

      final rawGroupName = group.name.trim().isNotEmpty
          ? group.name.trim()
          : 'Proxy group ${groups.length + 1}';
      final parsedGroupName = _extractCountryFromName(rawGroupName);
      final groupName = parsedGroupName.name.trim().isNotEmpty
          ? parsedGroupName.name.trim()
          : 'Proxy group ${groups.length + 1}';
      final groupCountry =
          _normalizeCountryCode(group.countryCode) ??
          parsedGroupName.countryCode;
      final tag = groupTags[i];
      final config = Map<String, dynamic>.from(group.config);
      if (config[xrayProfileKey] == true) {
        config['outbounds'] = memberTags.toList(growable: false);
        config[xrayProfileSelectionAliasesKey] = [
          for (final sourceGroup in sourceGroups[group.sourceScope]!.values)
            if (sourceGroup.config[xrayProfileBalancerKey] == true)
              scopedGroupTags[sourceGroup.sourceTag]!,
        ];
        config[xrayProfileDefaultKey] =
            sourceTagToTags[config[xrayProfileDefaultKey]]?.firstOrNull ??
            xrayProfileRejectTag;
        config[xrayProfileRulesKey] = [
          for (final rawRule in (config[xrayProfileRulesKey] as List))
            _resolveXrayProfileRule(
              rawRule as Map<dynamic, dynamic>,
              scopedGroupTags,
              sourceTagToTags,
            ),
        ];
      } else if (config[xrayProfileBalancerKey] == true) {
        if (group.sourceFallbackTag != null && fallbackTags.isEmpty) {
          warnings.add(
            'Xray fallback for "$groupName" is missing or unsupported',
          );
        }
        if (fallbackOnly) config[xrayProfileFallbackOnlyKey] = true;
      }
      if (directByScope[group.sourceScope]?.isNotEmpty == true) {
        config['_direct_outbounds'] = {
          for (final direct in directByScope[group.sourceScope]!.values)
            direct['tag']: direct,
        };
      }
      if (config['type'] == 'selector' || config['type'] == 'urltest') {
        List<String> resolve(String sourceTag) {
          final nested = sourceGroupTags[group.sourceScope]?[sourceTag];
          return nested != null
              ? [nested]
              : sourceTagToTags[sourceTag] ?? const [];
        }

        config['outbounds'] = group.sourceOutboundTags
            .expand(resolve)
            .toSet()
            .toList();
        final preferred = config['default'];
        if (preferred is String) {
          final choices = resolve(preferred);
          if (choices.isEmpty) {
            config.remove('default');
          } else {
            config['default'] = choices.first;
          }
        }
      }
      groups.add(
        SubscriptionGroup(
          tag: tag,
          name: groupName,
          type: group.type.trim().isEmpty ? 'urltest' : group.type.trim(),
          country: groupCountry,
          outboundTags: memberTags,
          fallbackOutboundTags: fallbackTags,
          config: config,
          urlTestConfig: UrlTestConfig(
            url: group.url,
            method: group.method,
            intervalSeconds: group.intervalSeconds,
            timeoutSeconds: group.timeoutSeconds,
            concurrency: group.concurrency,
            unavailableCheckIntervalSeconds:
                group.unavailableCheckIntervalSeconds,
          ),
        ),
      );
    }

    final usable = filterProxyDependencies(outbounds, groups);
    if (usable.outbounds.length != outbounds.length) {
      warnings.add('Skipping outbounds with unavailable detour dependencies');
    }
    return (
      outbounds: usable.outbounds,
      groups: usable.groups,
      warnings: warnings,
    );
  }

  static Map<String, List<String>> _mergeSourceTagScopes(
    Iterable<Map<String, List<String>>> scopes,
  ) {
    final merged = <String, List<String>>{};
    for (final scope in scopes) {
      for (final entry in scope.entries) {
        merged.putIfAbsent(entry.key, () => <String>[]).addAll(entry.value);
      }
    }
    return merged;
  }

  static String _groupTagSeed(String sourceTag, String name, int groupIndex) {
    final source = sourceTag.trim().isNotEmpty ? sourceTag : name;
    final sanitized = _sanitizeTag(source);
    return sanitized.isNotEmpty ? 'group-$sanitized' : 'group-$groupIndex';
  }

  static String _xrayProfileTagSeed(
    ParsedOutboundGroup group, {
    required bool disambiguate,
    required Map<String, List<String>> scopedTags,
    required List<ParsedOutboundGroup> scopedBalancers,
    required Map<String, Outbound> outboundsByTag,
  }) {
    if (disambiguate) {
      String stableSourceTag(String tag) {
        final prefix = '${group.sourceScope}-outbound-';
        return tag.startsWith(prefix)
            ? tag.substring(group.sourceScope.length)
            : tag;
      }

      final members = [
        for (final sourceTag in group.sourceOutboundTags)
          for (final tag in scopedTags[sourceTag] ?? const <String>[])
            if (outboundsByTag[tag] case final outbound?)
              jsonEncode([
                stableSourceTag(sourceTag),
                _outboundPinIdentity(outbound),
              ]),
      ]..sort();
      final balancers = [
        for (final balancer in scopedBalancers)
          jsonEncode([
            balancer.sourceTag,
            balancer.type,
            [...balancer.sourceOutboundTags]..sort(),
            balancer.sourceFallbackTag,
          ]),
      ]..sort();
      final identity = sha256.convert(
        utf8.encode(
          jsonEncode([
            group.name,
            group.countryCode,
            members,
            balancers,
            if (group.config[xrayProfileDefaultKey] case final String tag)
              stableSourceTag(tag),
            _stableOutboundIdentityValue(group.config[xrayProfileRulesKey]),
          ]),
        ),
      );
      return 'group-xray-profile-$identity';
    }
    final identity = group.name;
    var hash = 0x811c9dc5;
    for (final unit in identity.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'group-xray-${hash.toRadixString(16)}';
  }

  static Map<String, dynamic> _resolveXrayProfileRule(
    Map<dynamic, dynamic> rawRule,
    Map<String, String> scopedGroups,
    Map<String, List<String>> scopedOutbounds,
  ) {
    final rule = Map<String, dynamic>.from(rawRule);
    final sourceTarget = rule['outbound'] as String;
    final unavailable = rule.remove('_unavailable') == true;
    final isBalancer = rule.remove('_balancer') == true;
    rule['outbound'] = unavailable
        ? xrayProfileRejectTag
        : (isBalancer
                  ? scopedGroups[sourceTarget]
                  : scopedOutbounds[sourceTarget]?.firstOrNull) ??
              xrayProfileRejectTag;
    return rule;
  }

  static Subscription _preserveProviderProfileState(
    Subscription previous,
    Subscription updated,
  ) {
    final profiles = updated.groups
        .where((group) => group.config[xrayProfileKey] == true)
        .toList(growable: false);
    if (profiles.isEmpty || previous.groups.isEmpty) return updated;

    // Alias suffixes from a newly parsed response reflect its order. Recover
    // them from the stored group and its members before the order changed.
    final oldProfiles = previous.groups
        .where((group) => group.config[xrayProfileKey] == true)
        .toList(growable: false);
    final legacyScopes = <String>{
      if (_couldContainLegacyXray(previous.rawContent)) '',
      for (final source in previous.sources)
        if (source.id != 'primary' &&
            _couldContainLegacyXray(source.snapshot.rawContent))
          'source:${source.id}:',
    };
    if (oldProfiles.isEmpty && legacyScopes.isEmpty) return updated;
    final oldOutbounds = {
      for (final outbound in previous.outbounds) outbound.tag: outbound,
    };
    final newOutbounds = {
      for (final outbound in updated.outbounds) outbound.tag: outbound,
    };
    Set<String> memberIdentities(
      SubscriptionGroup group,
      Map<String, Outbound> nodes,
    ) => {
      for (final tag in group.outboundTags)
        if (nodes[tag] case final outbound?) ?_outboundPinIdentity(outbound),
    };

    final nextMembers = {
      for (final profile in profiles)
        profile.tag: memberIdentities(profile, newOutbounds),
    };
    final aliasesByTag = <String, Set<String>>{};
    final pins = {...updated.proxyPins};
    for (final group in oldProfiles) {
      pins.remove(group.tag);
    }
    for (final old in previous.groups) {
      final isProfile = old.config[xrayProfileKey] == true;
      final prefix = _xrayGroupSourcePrefix(old.tag);
      if (!isProfile &&
          (!legacyScopes.contains(prefix) ||
              old.config[xrayProfileBalancerKey] == true)) {
        continue;
      }
      final candidates = profiles.where(
        (profile) =>
            _xrayGroupSourcePrefix(profile.tag) == prefix &&
            (!isProfile || profile.name == old.name),
      );
      final members = memberIdentities(old, oldOutbounds);
      final matches = candidates
          .where((profile) {
            final candidateMembers = nextMembers[profile.tag]!;
            return members.isNotEmpty &&
                candidateMembers.containsAll(members) &&
                (!isProfile || members.length == candidateMembers.length);
          })
          .toList(growable: false);
      final SubscriptionGroup match;
      final stableMatch = candidates
          .where(
            (profile) =>
                profile.tag == old.tag &&
                profile.tag
                    .substring(prefix.length)
                    .startsWith('group-xray-profile-'),
          )
          .firstOrNull;
      if (isProfile && stableMatch != null) {
        match = stableMatch;
      } else if (matches.length == 1) {
        match = matches.single;
      } else if (matches.isEmpty &&
          isProfile &&
          old.name != 'Xray profile' &&
          candidates.length == 1 &&
          oldProfiles
                  .where(
                    (group) =>
                        group.name == old.name &&
                        _xrayGroupSourcePrefix(group.tag) == prefix,
                  )
                  .length ==
              1) {
        // A unique provider name keeps its identity when hosts are rotated.
        match = candidates.single;
      } else {
        continue;
      }
      final aliases = old.config[xrayProfileSelectionAliasesKey];
      aliasesByTag.putIfAbsent(match.tag, () => {}).addAll([
        if (old.tag != match.tag) old.tag,
        if (isProfile && aliases is List) ...aliases.whereType<String>(),
      ]);
      if (previous.proxyPins.containsKey(old.tag)) {
        pins[match.tag] = _groupPinIdentity(match);
      }
    }

    final groups = [
      for (final group in updated.groups)
        if (group.config[xrayProfileKey] == true)
          group.copyWith(
            config: {
              ...group.config,
              xrayProfileSelectionAliasesKey:
                  (aliasesByTag[group.tag] ?? const <String>{}).toList(
                    growable: false,
                  ),
            },
          )
        else
          group,
    ];
    final selectedTag = _selectedProxyTagForOutbounds(
      updated.outbounds,
      preferredTag: previous.selectedProxyTag,
      groups: groups,
    );
    return updated.copyWith(
      groups: groups,
      selectedProxyTag: selectedTag,
      proxyPins: pins,
    );
  }

  static String _xrayGroupSourcePrefix(String tag) {
    if (!tag.startsWith('source:')) return '';
    final end = tag.indexOf(':', 'source:'.length);
    return end < 0 ? '' : tag.substring(0, end + 1);
  }

  static String _uniqueTag(String seed, Set<String> usedTags) {
    final sanitized = _sanitizeTag(seed);
    var tag = sanitized.isEmpty ? 'proxy' : sanitized;
    if (!usedTags.contains(tag)) {
      return tag;
    }
    var suffix = 2;
    while (usedTags.contains('$tag-$suffix')) {
      suffix++;
    }
    return '$tag-$suffix';
  }

  static String _sanitizeTag(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
  }

  static bool likelyRequiresHwidEnable(Subscription subscription) {
    final info = subscription.info;
    if (SubscriptionFetcher.shouldSendHwid(info)) {
      return false;
    }
    final visibleOutbounds = subscription.outbounds
        .where((outbound) => !outbound.info.deleted)
        .where((outbound) => outbound.config['_group_only'] != true)
        .toList(growable: false);
    if (visibleOutbounds.length != 1) {
      return false;
    }
    final outboundName = visibleOutbounds.first.name.trim().toLowerCase();
    final subscriptionName = subscription.name.trim().toLowerCase();
    final title = info?.title?.trim().toLowerCase() ?? '';
    return _looksLikeHwidMarker(outboundName) ||
        _looksLikeHwidMarker(subscriptionName) ||
        _looksLikeHwidMarker(title);
  }

  static void _logLikelyHwidWarning(Subscription subscription) {
    if (!likelyRequiresHwidEnable(subscription)) {
      return;
    }
    AppLogStore.warning(
      'subscription',
      'Subscription "${subscription.name}" looks like it requires HWID. '
          'Only one outbound was returned and its name/title mentions app or HWID.',
    );
  }

  static bool _looksLikeHwidMarker(String value) {
    if (value.isEmpty) {
      return false;
    }
    if (value.contains('hwid')) {
      return true;
    }
    return RegExp(r'(^|[^a-z])app([^a-z]|$)').hasMatch(value);
  }

  /// Preserves user state only when the provider identity still matches.
  ///
  /// Removed provider keys are dropped from the active payload. Historical
  /// storage should not keep secrets in soft-deleted active outbounds.
  static List<Outbound> _preserveUserState(
    List<Outbound> oldOutbounds,
    List<Outbound> newOutbounds,
  ) {
    if (oldOutbounds.isEmpty || newOutbounds.isEmpty) {
      return newOutbounds;
    }

    final oldByTag = <String, Outbound>{};
    final oldKeyByTag = <String, String>{};
    final oldByKey = <String, List<Outbound>>{};
    for (final ob in oldOutbounds) {
      oldByTag[ob.tag] = ob;
      final key = _outboundKey(ob.config);
      oldKeyByTag[ob.tag] = key;
      oldByKey.putIfAbsent(key, () => <Outbound>[]).add(ob);
    }

    final newKeys = List<String>.filled(newOutbounds.length, '');
    final newKeyCounts = <String, int>{};
    for (var i = 0; i < newOutbounds.length; i++) {
      final ob = newOutbounds[i];
      final exactOld = oldByTag[ob.tag];
      final String key;
      if (exactOld != null && identical(exactOld.config, ob.config)) {
        key = oldKeyByTag[ob.tag]!;
      } else {
        key = _outboundKey(ob.config);
      }
      newKeys[i] = key;
      newKeyCounts[key] = (newKeyCounts[key] ?? 0) + 1;
    }

    final merged = List<Outbound>.generate(newOutbounds.length, (i) {
      final ob = newOutbounds[i];
      final key = newKeys[i];
      final exactOldOutbound = oldByTag[ob.tag];
      final exactOldKeyMatches =
          exactOldOutbound != null && oldKeyByTag[ob.tag] == key;
      final oldMatches = oldByKey[key] ?? const <Outbound>[];
      final oldOutbound =
          (exactOldKeyMatches ? exactOldOutbound : null) ??
          (oldMatches.length == 1 && newKeyCounts[key] == 1
              ? oldMatches.single
              : null);
      final oldInfo = oldOutbound?.info;
      if (oldInfo != null) {
        final canCarryEndpointState =
            oldMatches.length == 1 && newKeyCounts[key] == 1;
        return ob.copyWith(
          info: ob.info.copyWith(
            checked: oldInfo.checked,
            deleted: false,
            externalIp: canCarryEndpointState ? oldInfo.externalIp : null,
            country:
                ob.info.country ??
                (canCarryEndpointState ? oldInfo.country : null),
            exitCountry: canCarryEndpointState ? oldInfo.exitCountry : null,
            latestPing: canCarryEndpointState ? oldInfo.latestPing : null,
          ),
        );
      }
      return ob;
    }, growable: false);

    return merged;
  }

  @visibleForTesting
  static List<Outbound> preserveUserStateForTest(
    List<Outbound> oldOutbounds,
    List<Outbound> newOutbounds,
  ) => _preserveUserState(oldOutbounds, newOutbounds);

  @visibleForTesting
  static ({String name, String? countryCode}) extractCountryFromNameForTest(
    String rawName,
  ) => _extractCountryFromName(rawName);

  static String? inferCountryCodeFromName(String rawName) =>
      _extractCountryFromName(rawName).countryCode;

  @visibleForTesting
  static List<Outbound> buildOutboundsForTest(
    List<Map<String, dynamic>> parsedConfigs,
  ) => _buildOutbounds(parsedConfigs);

  @visibleForTesting
  static String selectedProxyTagForOutboundsForTest(
    List<Outbound> outbounds, {
    String? preferredTag,
    List<SubscriptionGroup> groups = const [],
  }) => _selectedProxyTagForOutbounds(
    outbounds,
    preferredTag: preferredTag,
    groups: groups,
  );

  @visibleForTesting
  static ({
    List<Map<String, dynamic>> outbounds,
    List<Map<String, dynamic>> groups,
    List<String> warnings,
  })
  buildSubscriptionPayloadForTest(
    ParseResult parseResult, {
    String? providerName,
  }) {
    return _buildOutboundPayload(
      parseResult.outbounds,
      parseResult.groups.map((group) => group.toMap()).toList(growable: false),
      providerName,
    );
  }

  static bool isLocalFileImportUrl(String url) {
    return url.trim().startsWith('$_localFileImportScheme://');
  }

  static String? localFileImportDisplayName(String url) {
    if (!isLocalFileImportUrl(url)) {
      return null;
    }
    final trimmed = url.trim();
    final encoded = trimmed.substring('$_localFileImportScheme://'.length);
    final decoded = Uri.decodeComponent(encoded).trim();
    return decoded.isEmpty ? null : decoded;
  }

  static int _nextSortOrder() {
    final subscriptions = getAllMetadata();
    if (subscriptions.isEmpty) {
      return 0;
    }
    var maxOrder = -1;
    for (final subscription in subscriptions) {
      final order = subscription.sortOrder;
      if (order != null && order > maxOrder) {
        maxOrder = order;
      }
    }
    return maxOrder >= 0 ? maxOrder + 1 : subscriptions.length;
  }

  static Future<void> _saveOrdered(List<Subscription> subscriptions) async {
    for (var i = 0; i < subscriptions.length; i++) {
      final id = subscriptions[i].id;
      final sortOrder = i;
      await _withSubscriptionWriteLock(id, () async {
        final current = getMetadata(id);
        if (current == null) return;
        await _saveMetadataUnlocked(current.copyWith(sortOrder: sortOrder));
      });
    }
  }

  static void _logBuildWarningEntries(List<dynamic> warnings) {
    for (final entry in warnings) {
      final message = entry.toString().trim();
      if (message.isNotEmpty) {
        AppLogStore.warning('subscription', message);
      }
    }
  }

  static Future<Subscription> _withPayload(Subscription metadata) async {
    if (_payloadBox?.isOpen != true) {
      return metadata;
    }
    final snapshot = await _storedSnapshot(metadata.id);
    metadata = snapshot.metadata ?? metadata;
    final raw = snapshot.raw;
    if (raw == null) {
      return metadata;
    }
    if (_isLargePayload(raw, metadata)) {
      return Isolate.run(
        () => _withPayloadFromRaw(metadata, raw),
        debugName: 'meow-hydrate-subscription',
      );
    }
    return _withPayloadFromRaw(metadata, raw);
  }

  static Subscription _withPayloadFromRaw(
    Subscription metadata,
    dynamic raw, {
    bool strict = false,
  }) {
    try {
      final map = _decodePayloadMap(raw);
      if (strict && map['outbounds'] is! List) {
        throw const FormatException('Subscription payload has no server list');
      }
      return Subscription.fromMap({
        ..._storedMetadataMap(metadata),
        'raw_content': map['raw_content'],
        'outbounds': map['outbounds'],
        'groups': map['groups'],
        'source_payloads': map['source_payloads'],
      });
    } catch (_) {
      if (strict) rethrow;
      return metadata;
    }
  }

  static Future<void> _migrateLegacyData() async {
    final updatedMetadata = <dynamic, String>{};
    final updatedPayloads = <dynamic, String>{};

    for (final key in _metaStore.keys) {
      final raw = _metaStore.get(key);
      if (raw is! String) {
        continue;
      }
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        final hasEmbeddedPayload =
            map.containsKey('raw_content') || map.containsKey('outbounds');
        if (!hasEmbeddedPayload) {
          continue;
        }
        final subscription = Subscription.fromMap(map);
        updatedMetadata[subscription.id] = jsonEncode(
          subscription.toMetadataMap(),
        );
        updatedPayloads[subscription.id] = jsonEncode(
          subscription.toPayloadMap(),
        );
      } catch (_) {
        // Leave corrupt legacy entries untouched so they can still be inspected.
      }
    }

    if (updatedMetadata.isNotEmpty) {
      await _metaStore.putAll(updatedMetadata);
    }
    if (updatedPayloads.isNotEmpty) {
      await _payloadStore.putAll(updatedPayloads);
    }
  }

  static Future<void> _cleanupLegacySummaryBox() async {
    if (Hive.isBoxOpen(_legacySummaryBoxName)) {
      await Hive.box<dynamic>(_legacySummaryBoxName).close();
    }
    if (!await Hive.boxExists(_legacySummaryBoxName)) {
      return;
    }
    // This cache is obsolete. Opening it would decode every legacy summary
    // before clearing it, which is especially expensive for huge profiles.
    await Hive.deleteBoxFromDisk(_legacySummaryBoxName);
  }

  static const List<String> _identityKeys = [
    'auth',
    'auth_str',
    'auth_string',
    'flow',
    'method',
    'multiplex',
    'network',
    'obfs',
    'obfs-password',
    'packet_encoding',
    'password',
    'peers',
    'plugin',
    'plugin_opts',
    'private_key',
    'security',
    'server',
    'server_port',
    'server_ports',
    'tls',
    'transport',
    'type',
    'username',
    'uuid',
  ];

  /// Creates a lookup key from outbound config for matching across refreshes.
  static String _outboundKey(Map<String, dynamic> config) {
    final identity = <String, dynamic>{
      for (final key in _identityKeys)
        if (config.containsKey(key))
          key: _stableOutboundIdentityValue(config[key]),
    };
    return jsonEncode(identity);
  }

  /// Identity used to guard deferred runtime measurements against a refresh.
  static String outboundIdentityKey(Map<String, dynamic> config) =>
      _outboundKey(config);

  static dynamic _stableOutboundIdentityValue(dynamic value) {
    if (value is Map) {
      final result = <String, dynamic>{};
      final entries =
          value.entries
              .map((entry) => MapEntry(entry.key.toString(), entry.value))
              .toList(growable: false)
            ..sort((a, b) => a.key.compareTo(b.key));
      for (final entry in entries) {
        result[entry.key] = _stableOutboundIdentityValue(entry.value);
      }
      return result;
    }
    if (value is Iterable) {
      return value.map(_stableOutboundIdentityValue).toList(growable: false);
    }
    return value;
  }

  /// Extracts a sensible name from a URL.
  static String _nameFromUrl(String url) {
    if (localFileImportDisplayName(url) case final displayName?) {
      return displayName;
    }
    try {
      final uri = SubscriptionFetcher.parseRequestUri(url);
      return uri.host.isNotEmpty ? uri.host : 'Subscription';
    } catch (_) {
      final match = RegExp(
        r'^[A-Za-z][A-Za-z0-9+.\-]*:\/\/(?:[^\/?#@]+@)?([^\/?#:]+)',
      ).firstMatch(url.trim());
      final host = match?.group(1)?.trim();
      if (host != null && host.isNotEmpty) {
        return host;
      }
      return 'Subscription';
    }
  }

  static String _localFileImportUrl(String sourceName) {
    return '$_localFileImportScheme://${Uri.encodeComponent(sourceName)}';
  }

  static String? _providerNameHint({
    required String? customName,
    required String? headerTitle,
  }) {
    final parts = [?_normalizeName(customName), ?_normalizeName(headerTitle)];
    return parts.isEmpty ? null : parts.join(' ');
  }

  static String _pickSubscriptionName({
    required String? customName,
    required String? headerTitle,
    required List<Outbound> outbounds,
    required String url,
  }) {
    final normalizedCustom = _normalizeName(customName);
    if (normalizedCustom != null) {
      return normalizedCustom;
    }

    final normalizedHeader = _normalizeName(headerTitle);
    if (normalizedHeader != null) {
      return normalizedHeader;
    }

    final outboundName = _nameFromOutbounds(outbounds);
    if (outboundName != null) {
      return outboundName;
    }

    return _nameFromUrl(url);
  }

  static String? _nameFromOutbounds(List<Outbound> outbounds) {
    String? genericFallback;
    for (final outbound in outbounds) {
      final normalized = _normalizeName(outbound.name);
      if (normalized == null) {
        continue;
      }
      if (!_looksGenericName(normalized)) {
        return normalized;
      }
      genericFallback ??= normalized;
    }
    for (final outbound in outbounds) {
      final server = _normalizeName(outbound.server);
      if (server != null) {
        return server;
      }
    }
    if (genericFallback != null) {
      return genericFallback;
    }
    for (final outbound in outbounds) {
      final type = outbound.type.trim();
      if (type.isNotEmpty) {
        return type.toUpperCase();
      }
    }
    return null;
  }

  static String? _normalizeName(String? value) {
    if (value == null) return null;
    final normalized = value.trim().replaceAll(RegExp(r'^"+|"+$'), '');
    if (normalized.isEmpty) return null;
    return normalized;
  }

  static bool _looksGenericName(String value) {
    final normalized = value.trim().toLowerCase();
    return RegExp(
      r'^(proxy|node|server|outbound|profile|subscription)\s*[-_#:]?\s*\d+$',
    ).hasMatch(normalized);
  }

  static bool _looksLikeLagomProviderName(String? value) {
    final normalized = value?.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '',
    );
    return normalized != null && normalized.contains('lagomvpn');
  }

  static List<Map<String, dynamic>> _normalizeLagomConfigs(
    List<Map<String, dynamic>> parsedConfigs,
  ) {
    final results = <Map<String, dynamic>>[];
    final seenWlConfigs = <String>{};
    final nameCounts = <String, int>{};

    for (final rawConfig in parsedConfigs) {
      final config = Map<String, dynamic>.from(rawConfig);
      final sourceTag = config['_source_tag']?.toString().trim() ?? '';
      final type = config['type']?.toString().trim().toLowerCase() ?? '';

      if (sourceTag == 'proxy' && type == 'vless') {
        final profileName = _normalizeLagomProfileName(
          config['_source_profile_name']?.toString(),
        );
        if (profileName != null) {
          final countryCode = _extractCountryFromName(profileName).countryCode;
          if (countryCode != null) {
            config['_country_override'] = countryCode;
          }
        }
        config['_name'] = 'Direct';
        results.add(config);
        if (config.containsKey('detour')) continue;
        final whitelistConfig = Map<String, dynamic>.from(config);
        whitelistConfig['_name'] = 'WL';
        whitelistConfig['_source_tag'] = _lagomWhitelistProxySourceTag;
        whitelistConfig['_group_only'] = true;
        whitelistConfig['detour'] = _lagomWhitelistDetourTag;
        results.add(whitelistConfig);
        continue;
      }

      if (!_isLagomWlSourceTag(sourceTag) || type != 'vless') {
        continue;
      }

      final dedupeKey = _lagomWlDedupeKey(config, sourceTag);
      if (!seenWlConfigs.add(dedupeKey)) {
        continue;
      }

      final baseName = _lagomUnfuckSourceTag(sourceTag);
      final count = (nameCounts[baseName] ?? 0) + 1;
      nameCounts[baseName] = count;
      config['_name'] = count == 1 ? baseName : '$baseName $count';
      config['_country_override'] = 'RU';
      results.add(config);
    }

    return results;
  }

  static String? _normalizeLagomProfileName(String? value) {
    final normalized = _normalizeName(value);
    if (normalized == null) {
      return null;
    }
    return normalized
        .replaceAll(
          RegExp(r'\s*\(\s*Глобальный\s*\)', caseSensitive: false),
          '',
        )
        .trim();
  }

  static List<Map<String, dynamic>> _normalizeLagomGroups(
    List<Map<String, dynamic>> normalizedConfigs,
    List<Map<String, dynamic>> parsedGroups,
  ) {
    final whitelistSourceTags = <String>[];
    final seenWhitelistSourceTags = <String>{};
    final proxyByScope = <String, Map<String, dynamic>>{};
    final proxyWhitelistScopes = <String>{};
    for (final config in normalizedConfigs) {
      final sourceTag = config['_source_tag']?.toString().trim() ?? '';
      final sourceScope = config['_source_scope']?.toString().trim() ?? '';
      if (sourceTag == 'proxy') {
        proxyByScope[sourceScope] = config;
      } else if (sourceTag == _lagomWhitelistProxySourceTag) {
        proxyWhitelistScopes.add(sourceScope);
      } else if (_isLagomWlSourceTag(sourceTag) &&
          seenWhitelistSourceTags.add(sourceTag)) {
        whitelistSourceTags.add(sourceTag);
      }
    }

    ParsedOutboundGroup? urlTestSource;
    for (final parsedGroup in parsedGroups) {
      final group = ParsedOutboundGroup.fromMap(parsedGroup);
      if (group.url?.trim().isNotEmpty == true ||
          group.intervalSeconds != null ||
          group.timeoutSeconds != null) {
        urlTestSource = group;
        break;
      }
    }

    final url = urlTestSource?.url;
    final interval = urlTestSource?.intervalSeconds;
    final timeout = urlTestSource?.timeoutSeconds;

    final groups = <Map<String, dynamic>>[];
    var serverGroupIndex = 0;
    for (final entry in proxyByScope.entries) {
      final sourceScope = entry.key;
      if (!proxyWhitelistScopes.contains(sourceScope)) {
        continue;
      }
      final config = entry.value;
      final name =
          _normalizeLagomProfileName(
            config['_source_profile_name']?.toString(),
          ) ??
          _normalizeLagomProfileName(config['_name']?.toString());
      final group = <String, dynamic>{
        'tag': 'lagom-server-$serverGroupIndex',
        'name': name?.isNotEmpty == true ? name : 'Lagom server',
        'type': 'urltest',
        if (sourceScope.isNotEmpty) 'source_scope': sourceScope,
        'outbounds': ['proxy', _lagomWhitelistProxySourceTag],
        'method': 'setback',
      };
      if (url != null) {
        group['url'] = url;
      }
      if (interval != null) {
        group['interval'] = interval;
      }
      if (timeout != null) {
        group['timeout'] = timeout;
      }
      groups.add(group);
      serverGroupIndex++;
    }

    if (whitelistSourceTags.length >= 2) {
      final group = <String, dynamic>{
        'tag': _lagomWhitelistDetourTag,
        'name': 'Whitelist',
        'type': 'urltest',
        'outbounds': whitelistSourceTags,
        'method': 'lowest',
      };
      if (url != null) {
        group['url'] = url;
      }
      if (interval != null) {
        group['interval'] = interval;
      }
      if (timeout != null) {
        group['timeout'] = timeout;
      }
      groups.add(group);
    }
    return groups;
  }

  static bool _isLagomWlSourceTag(String value) {
    final normalized = value.trim().toUpperCase();
    return normalized.startsWith('WL-') && normalized != 'WL-IN';
  }

  static String _lagomWlDedupeKey(
    Map<String, dynamic> config,
    String sourceTag,
  ) {
    final transport = config['transport'];
    return [
      sourceTag,
      config['server']?.toString() ?? '',
      config['server_port']?.toString() ?? '',
      config['uuid']?.toString() ?? '',
      transport is Map ? transport['type']?.toString() ?? '' : '',
    ].join('\n');
  }

  static String _lagomUnfuckSourceTag(String sourceTag) {
    final aliases = const {
      'vkc': 'vk cloud',
      'ya': 'yandex',
      'con': 'contell',
      'yad': 'yandex',
    };
    final parts = sourceTag
        .trim()
        .toLowerCase()
        .split('-')
        .where((part) => part.isNotEmpty && int.tryParse(part) == null)
        .map((part) => aliases[part] ?? part)
        .expand((part) => part.split(' '))
        .where((part) => part.isNotEmpty)
        .map(_formatLagomNamePart)
        .toList(growable: false);
    return parts.isEmpty ? sourceTag.trim() : parts.join(' ');
  }

  static String _formatLagomNamePart(String part) {
    return switch (part) {
      'wl' => 'WL',
      'vk' => 'VK',
      'cdn' => 'CDN',
      'sel' => 'SEL',
      _ => part.substring(0, 1).toUpperCase() + part.substring(1),
    };
  }

  static ({String name, String? countryCode}) _extractCountryFromName(
    String rawName,
  ) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      return (name: trimmed, countryCode: null);
    }

    final match = RegExp(
      r'([\u{1F1E6}-\u{1F1FF}]{2})',
      unicode: true,
    ).firstMatch(trimmed);
    if (match == null) {
      return (
        name: trimmed,
        countryCode: _countryCodeFromLeadingLocation(
          _stripLeadingDecorations(trimmed),
        ),
      );
    }

    final flag = match.group(1)!;
    final start = match.start;
    final end = match.end;
    final remainder = '${trimmed.substring(0, start)} ${trimmed.substring(end)}'
        .trim()
        .replaceAll(RegExp(r'\s{2,}'), ' ');
    final countryCode = _countryCodeFromFlag(flag);
    return (
      name: remainder.isNotEmpty ? remainder : trimmed,
      countryCode: countryCode,
    );
  }

  static String? _normalizeCountryCode(String? countryCode) {
    final normalized = countryCode?.trim().toUpperCase() ?? '';
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  static String _stripLeadingDecorations(String value) {
    var result = value.trim();
    while (result.isNotEmpty) {
      final changed = result
          .replaceFirst(RegExp(r'^[\s\-_.:/|]+'), '')
          .replaceFirst(
            RegExp(r'^[^\u{1F1E6}-\u{1F1FF}A-Za-zА-Яа-яЁё0-9]+', unicode: true),
            '',
          )
          .trimLeft();
      if (changed == result) {
        break;
      }
      result = changed;
    }
    return result;
  }

  static String? _countryCodeFromFlag(String flag) {
    final runes = flag.runes.toList(growable: false);
    if (runes.length != 2) {
      return null;
    }

    final first = runes[0] - 0x1F1E6;
    final second = runes[1] - 0x1F1E6;
    if (first < 0 || first > 25 || second < 0 || second > 25) {
      return null;
    }

    return String.fromCharCodes([65 + first, 65 + second]);
  }

  static String? _countryCodeFromLeadingLocation(String value) {
    final normalized = value.trim().toLowerCase().replaceAll(
      RegExp(r'^[\s\-_.:/|]+'),
      '',
    );
    for (final entry in _locationAliasesByLongestPrefix) {
      final key = entry.key;
      if (normalized == key ||
          normalized.startsWith('$key ') ||
          normalized.startsWith('$key-') ||
          normalized.startsWith('${key}_') ||
          normalized.startsWith('$key.') ||
          normalized.startsWith('$key/') ||
          normalized.startsWith('$key|') ||
          normalized.startsWith('$key:')) {
        return entry.value;
      }
    }
    return null;
  }

  static final List<MapEntry<String, String>> _locationAliasesByLongestPrefix =
      kLocationAliases.entries.toList(growable: false)
        ..sort((a, b) => b.key.length.compareTo(a.key.length));
}

Object? _basePayload(dynamic raw) =>
    raw is _PayloadWithRuntime ? raw.payload : raw;

String _payloadJson(dynamic raw) => raw is _PayloadWithRuntime
    ? jsonEncode(_decodePayloadMap(raw))
    : _decodeStoredPayload(raw);

String _outboundIdentityDigest(String key) =>
    sha256.convert(utf8.encode(key)).toString();

String? _payloadOutboundIdentity(Map<dynamic, dynamic> outbound) {
  final config = outbound['config'];
  if (config is! Map<String, dynamic>) return null;
  return _outboundIdentityDigest(SubscriptionStore._outboundKey(config));
}

Map<String, dynamic> _decodePayloadMap(dynamic raw) {
  final map =
      jsonDecode(_decodeStoredPayload(_basePayload(raw)))
          as Map<String, dynamic>;
  final outbounds = map['outbounds'];
  if (raw is _PayloadWithRuntime && outbounds is List) {
    for (final outbound in outbounds) {
      if (outbound is! Map<String, dynamic>) continue;
      final tag = outbound['tag'];
      final ping = raw.pings[tag];
      final location = raw.locations[tag];
      if (ping == null && location == null) continue;
      final identity = _payloadOutboundIdentity(outbound);
      if (identity == null) continue;
      final fields = <String, dynamic>{
        if (ping is List &&
            ping.length == 2 &&
            ping[1] is int &&
            ping[0] == identity)
          'latest_ping': ping[1],
        ...?_locationFields(location, identity),
      };
      if (fields.isEmpty) continue;
      final info = outbound['info'];
      if (info is Map<String, dynamic>) {
        info.addAll(fields);
      } else {
        outbound['info'] = fields;
      }
    }
  }
  return map;
}

Map<String, List<Object>> _validateLatestPingUpdates(
  dynamic raw,
  Map<String, ({String identity, int ping})> candidates,
) {
  try {
    final outbounds = _decodePayloadMap(raw)['outbounds'];
    if (outbounds is! List) return const {};
    final verified = <String, List<Object>>{};
    for (final outbound in outbounds) {
      if (outbound is! Map) continue;
      final tag = outbound['tag'];
      final candidate = candidates[tag];
      if (candidate == null ||
          candidate.identity != _payloadOutboundIdentity(outbound)) {
        continue;
      }
      final info = outbound['info'];
      if (info is Map && info['latest_ping'] == candidate.ping) continue;
      verified[tag as String] = [candidate.identity, candidate.ping];
    }
    return verified;
  } catch (_) {
    return const {};
  }
}

const _locationFieldNames = ['external_ip', 'country', 'exit_country'];

Map<String, String>? _locationFields(dynamic record, String identity) {
  if (record is! List ||
      record.length != 2 ||
      record[0] != identity ||
      record[1] is! Map) {
    return null;
  }
  final fields = record[1] as Map;
  return {
    for (final key in _locationFieldNames)
      if (fields[key] is String) key: fields[key] as String,
  };
}

Map<String, List<Object>> _validateLocationUpdates(
  dynamic raw,
  Map<String, Map<String, String>> candidates,
  Map<String, String> identities,
) {
  try {
    final outbounds = _decodePayloadMap(raw)['outbounds'];
    if (outbounds is! List) return const {};
    final verified = <String, List<Object>>{};
    for (final outbound in outbounds) {
      if (outbound is! Map) continue;
      final tag = outbound['tag'];
      final candidate = candidates[tag];
      final identity = identities[tag];
      if (candidate == null ||
          identity == null ||
          identity != _payloadOutboundIdentity(outbound)) {
        continue;
      }
      final info = outbound['info'];
      if (info is Map &&
          candidate.entries.every((e) => info[e.key] == e.value)) {
        continue;
      }
      verified[tag as String] = [identity, candidate];
    }
    return verified;
  } catch (_) {
    return const {};
  }
}

const _compressedPayloadPrefix = 'gzip-base64-v1:';

bool _isCompressedPayload(String value) =>
    value.startsWith(_compressedPayloadPrefix);

Uint8List _encodeStoredPayload(String json) {
  return Uint8List.fromList(gzip.encode(utf8.encode(json)));
}

String _decodeStoredPayload(dynamic value) {
  if (value is Uint8List) {
    return utf8.decode(gzip.decode(value));
  }
  if (value is List<int>) {
    return utf8.decode(gzip.decode(value));
  }
  if (value is String) {
    if (_isCompressedPayload(value)) {
      final encoded = value.substring(_compressedPayloadPrefix.length);
      return utf8.decode(gzip.decode(base64Decode(encoded)));
    }
    return value;
  }
  throw ArgumentError(
    'Unsupported payload storage format: ${value.runtimeType}',
  );
}

/// Compacts subscription metadata box when at least 10 obsolete entries have
/// accumulated and deleted entries match or exceed active entries.
bool shouldCompactMetadataBox(int entries, int deletedEntries) =>
    deletedEntries >= 10 && deletedEntries >= entries;
