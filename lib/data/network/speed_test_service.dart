import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:meow_client/core/platform/android_files_dir.dart';

enum SpeedTestPhase { latency, download, upload, done }

class SpeedTestSample {
  const SpeedTestSample({
    required this.phase,
    this.download,
    this.upload,
    this.ping,
    this.downloadRpm,
    this.uploadRpm,
  });

  factory SpeedTestSample.fromMap(Map<Object?, Object?> data) {
    final phase = data['phase'];
    if (phase is! int || phase < 0 || phase >= SpeedTestPhase.values.length) {
      throw const FormatException('Invalid speed test phase');
    }
    final ping = data['ping'];
    return SpeedTestSample(
      phase: SpeedTestPhase.values[phase],
      download: _positiveInt(data['download']),
      upload: _positiveInt(data['upload']),
      ping: ping is int && ping >= 0 ? ping : null,
      downloadRpm: _positiveInt(data['downloadRpm']),
      uploadRpm: _positiveInt(data['uploadRpm']),
    );
  }

  final SpeedTestPhase phase;
  final int? download;
  final int? upload;
  final int? ping;
  final int? downloadRpm;
  final int? uploadRpm;

  bool get complete =>
      phase == SpeedTestPhase.done && download != null && upload != null;

  static int? _positiveInt(Object? value) =>
      value is int && value > 0 ? value : null;

  Map<String, Object?> toMap() => {
    'phase': phase.index,
    'download': download,
    'upload': upload,
    'ping': ping,
    'downloadRpm': downloadRpm,
    'uploadRpm': uploadRpm,
  };
}

class SpeedTestRecord {
  const SpeedTestRecord(this.at, this.proxyName, this.sample);

  factory SpeedTestRecord.fromMap(Map<String, dynamic> data) {
    final time = data['at'];
    final name = data['proxy'];
    final sample = SpeedTestSample.fromMap(data);
    if (time is! String || name is! String || !sample.complete) {
      throw const FormatException('Invalid speed test record');
    }
    return SpeedTestRecord(DateTime.parse(time), name, sample);
  }

  final DateTime at;
  final String proxyName;
  final SpeedTestSample sample;

  Map<String, Object?> toMap() => {
    ...sample.toMap(),
    'at': at.toUtc().toIso8601String(),
    'proxy': proxyName,
  };
}

class SpeedTestService {
  const SpeedTestService();

  static Future<void> _historyWrites = Future<void>.value();

  Stream<SpeedTestSample> measure() =>
      const EventChannel('meow_client/speed_test')
          .receiveBroadcastStream()
          .map(
            (event) => SpeedTestSample.fromMap(event as Map<Object?, Object?>),
          )
          .timeout(const Duration(seconds: 35));

  Future<File> _historyFile() async {
    final directory = Directory(await AndroidFilesDir.ensureInitialized());
    return File.fromUri(directory.uri.resolve('speed_test_history.json'));
  }

  Future<List<SpeedTestRecord>> loadHistory() async {
    await _historyWrites;
    final file = await _historyFile();
    if (!await file.exists()) return [];
    try {
      final records = jsonDecode(await file.readAsString());
      if (records is! List) return [];
      return [
        for (final record in records.take(50).whereType<Map<String, dynamic>>())
          ?_decodeRecord(record),
      ];
    } on FormatException {
      return [];
    }
  }

  static SpeedTestRecord? _decodeRecord(Map<String, dynamic> data) {
    try {
      return SpeedTestRecord.fromMap(data);
    } on FormatException {
      return null;
    }
  }

  Future<void> saveHistory(List<SpeedTestRecord> records) {
    final write = _historyWrites.then((_) => _writeHistory(records));
    _historyWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<void> _writeHistory(List<SpeedTestRecord> records) async {
    final file = await _historyFile();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode(records.take(50).map((record) => record.toMap()).toList()),
      flush: true,
    );
    await temp.rename(file.path);
  }
}
