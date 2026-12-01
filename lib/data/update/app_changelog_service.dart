import 'dart:convert';
import 'dart:io';

import 'package:meow_client/core/network/vpn_aware_remote_download.dart';

typedef ChangelogDownload =
    Future<RemoteDownloadResult> Function(
      Uri source,
      Map<String, String> headers,
    );

class AppChangelogService {
  AppChangelogService({
    required Uri source,
    required Future<Object?> Function() readCache,
    required Future<void> Function(Map<String, Object?>) writeCache,
    ChangelogDownload? download,
    DateTime Function()? now,
  }) : _source = source,
       _readCache = readCache,
       _writeCache = writeCache,
       _download = download ?? _fetch,
       _now = now ?? DateTime.now;

  static const refreshInterval = Duration(hours: 24);
  static const _failureRetryInterval = Duration(minutes: 10);
  static const _maxBytes = 1024 * 1024;
  static final _versionHeading = RegExp(
    r'^## \[([^\]]+)\][^\r\n]*',
    multiLine: true,
  );

  final Uri _source;
  final Future<Object?> Function() _readCache;
  final Future<void> Function(Map<String, Object?>) _writeCache;
  final ChangelogDownload _download;
  final DateTime Function() _now;
  late final Future<void> _loaded = _load();
  _CachedChangelog? _cache;
  Future<void>? _refreshInFlight;
  DateTime? _lastFailure;

  Future<String> cachedNotes(String version) async {
    await _loaded;
    return installedReleaseNotes(_cache?.markdown ?? '', version);
  }

  /// A refresh is optional for the updater. Keep the last good text when
  /// GitHub is unavailable or sends a response that has no version headings.
  Future<void> refresh({String? channel, String? releaseTag}) =>
      _refreshInFlight ??= _refresh(channel, releaseTag).whenComplete(() {
        _refreshInFlight = null;
      });

  Future<void> _load() async {
    try {
      final stored = await _readCache();
      if (stored is! Map ||
          stored['markdown'] is! String ||
          stored['checkedAt'] is! int) {
        return;
      }
      final markdown = stored['markdown'] as String;
      if (markdown.length > _maxBytes || !_versionHeading.hasMatch(markdown)) {
        return;
      }
      final releases = stored['releases'];
      _cache = _CachedChangelog(
        markdown: markdown,
        checkedAt: DateTime.fromMillisecondsSinceEpoch(
          stored['checkedAt'] as int,
        ),
        etag: stored['etag'] is String ? stored['etag'] as String : null,
        releases: {
          if (releases is Map)
            for (final entry in releases.entries)
              if (entry.key is String && entry.value is String)
                entry.key as String: entry.value as String,
        },
      );
    } catch (_) {
      // The bundled notes remain available, including before storage opens.
    }
  }

  Future<void> _refresh(String? channel, String? releaseTag) async {
    await _loaded;
    final previous = _cache;
    final now = _now();
    final knownRelease =
        channel != null && releaseTag != null && releaseTag.isNotEmpty;
    final changedRelease =
        knownRelease && previous?.releases[channel] != releaseTag;
    if (previous != null &&
        !changedRelease &&
        _recent(now, previous.checkedAt, refreshInterval)) {
      return;
    }
    if (_lastFailure case final failedAt?
        when _recent(now, failedAt, _failureRetryInterval)) {
      return;
    }

    try {
      final result = await _download(_source, {
        'Accept': 'text/plain',
        'If-None-Match': ?previous?.etag,
      });
      final notModified = result.statusCode == HttpStatus.notModified;
      final String markdown;
      if (notModified && previous != null) {
        markdown = previous.markdown;
      } else if (result.statusCode == HttpStatus.ok && result.bytes != null) {
        final bytes = result.bytes!;
        if (bytes.length > _maxBytes) {
          throw const FormatException('Changelog too large');
        }
        markdown = utf8.decode(bytes);
        if (!_versionHeading.hasMatch(markdown)) {
          throw const FormatException('Changelog has no version headings');
        }
      } else {
        throw const FormatException('Changelog response is unavailable');
      }
      final entry = _CachedChangelog(
        markdown: markdown,
        checkedAt: _now(),
        etag: result.headers['etag'] ?? (notModified ? previous?.etag : null),
        releases: {
          ...?previous?.releases,
          if (knownRelease) channel: releaseTag,
        },
      );
      _cache = entry;
      _lastFailure = null;
      try {
        await _writeCache(entry.toMap());
      } catch (_) {
        // Keep the new text in memory if persistence failed.
      }
    } catch (_) {
      _lastFailure = _now();
    }
  }

  static bool _recent(DateTime now, DateTime then, Duration interval) {
    final age = now.difference(then);
    return !age.isNegative && age < interval;
  }

  static Future<RemoteDownloadResult> _fetch(
    Uri source,
    Map<String, String> headers,
  ) => VpnAwareRemoteDownloader.instance.fetchBytes(
    uri: source,
    headers: headers,
    maximumBytes: _maxBytes,
    acceptedStatusCodes: const {HttpStatus.ok, HttpStatus.notModified},
  );

  static String installedReleaseNotes(String changelog, String version) {
    String releaseTag(String value) =>
        value.trim().replaceFirst(RegExp(r'^[vV](?=\d)'), '').split('+').first;

    final requested = releaseTag(version);
    if (requested.isEmpty) return '';
    int? start;
    for (final heading in _versionHeading.allMatches(changelog)) {
      if (start != null) {
        return changelog.substring(start, heading.start).trim();
      }
      if (releaseTag(heading[1]!) == requested) start = heading.end;
    }
    return start == null ? '' : changelog.substring(start).trim();
  }
}

class _CachedChangelog {
  const _CachedChangelog({
    required this.markdown,
    required this.checkedAt,
    required this.etag,
    required this.releases,
  });

  final String markdown;
  final DateTime checkedAt;
  final String? etag;
  final Map<String, String> releases;

  Map<String, Object?> toMap() => {
    'markdown': markdown,
    'checkedAt': checkedAt.millisecondsSinceEpoch,
    'etag': etag,
    'releases': releases,
  };
}
