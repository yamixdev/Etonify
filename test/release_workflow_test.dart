import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test(
    'Android release workflow uses updater-compatible tags and APK names',
    () {
      final workflow = File(
        '.github/workflows/android-release.yml',
      ).readAsStringSync();

      expect(workflow, contains(r'raw="${raw#v}"'));
      expect(workflow, contains(r'TAG_NAME=${raw}'));
      expect(workflow, contains(r'RELEASE_TITLE=v${raw}'));
      expect(workflow, contains(r'etonify-v${RELEASE_VERSION}-universal.apk'));
      expect(workflow, contains(r'etonify-v${RELEASE_VERSION}-arm64-v8a.apk'));
      expect(
        workflow,
        contains(r'etonify-v${RELEASE_VERSION}-armeabi-v7a.apk'),
      );
      expect(workflow, contains('--target-platform android-arm,android-arm64'));
      expect(workflow, isNot(contains('x86')));
      expect(workflow, contains('--draft'));
      expect(workflow, contains('python3 scripts/verify_libbox.py'));
    },
  );

  test('Flutter workflows use the release SDK version', () {
    for (final path in const [
      '.github/workflows/ci.yml',
      '.github/workflows/android-release.yml',
      '.github/workflows/windows-ci.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      expect(workflow, contains('FLUTTER_VERSION: "3.50.4"'), reason: path);
    }
  });

  test('each workflow step uses the pinned action revision', () {
    const actions = {
      'actions/checkout': '3d3c42e5aac5ba805825da76410c181273ba90b1',
      'actions/setup-java': 'd1374f8ac74474200d16ef8ecee22c7ae7a51880',
      'actions/setup-go': 'd8cbb8045d7f43706b9177cceb36c1f91a6644d5',
      'nttld/setup-ndk': 'aacaf74664d0f8e1b070a865acb47ee25007386d',
      'subosito/flutter-action': '65e5822761c45b7f5db6a348c78e39e77e3ff2dc',
      'actions/upload-artifact': 'cf430e030ddbb5b0abf93d22962f4752f3646cd9',
    };

    for (final file in Directory(
      '.github/workflows',
    ).listSync().whereType<File>()) {
      if (!file.path.endsWith('.yml') && !file.path.endsWith('.yaml')) continue;
      final workflow = loadYaml(file.readAsStringSync()) as YamlMap;
      final jobs = workflow['jobs'] as YamlMap;
      final seen = <String>{};
      for (final job in jobs.values.cast<YamlMap>()) {
        final steps = job['steps'] as YamlList?;
        if (steps == null) continue;
        for (final step in steps.cast<YamlMap>()) {
          final uses = step['uses'] as String?;
          if (uses == null || uses.startsWith('./')) continue;
          final action = uses.split('@').first;
          final sha = actions[action];
          final location = '${file.path}:${step.span.start.line + 1}';
          expect(sha, isNotNull, reason: '$location: missing pin for $action');
          expect(uses, '$action@$sha', reason: location);
          seen.add(action);
          if (action == 'actions/setup-java') {
            final inputs = step['with'] as YamlMap?;
            expect(inputs?['problem-matcher'], isTrue, reason: location);
          }
        }
      }
      if (file.path.endsWith('android-release.yml')) {
        expect(seen, containsAll(['actions/checkout', 'actions/setup-java']));
      }
    }
  });

  test('core sync workflow uses the release Go toolchain', () {
    final workflow = File(
      '.github/workflows/sync-etonify-core.yml',
    ).readAsStringSync();
    expect(workflow, contains('GO_VERSION: "1.27.1"'));
  });

  test('Pigeon generation normalizes the generated Dart file', () {
    for (final path in const [
      '.github/workflows/ci.yml',
      '.github/workflows/android-release.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      final generate = workflow.indexOf(
        'dart run pigeon --input pigeons/singbox_api.dart',
      );
      final format = workflow.indexOf(
        'dart format lib/singbox/singbox_api.g.dart',
      );
      expect(generate, greaterThanOrEqualTo(0), reason: path);
      expect(format, greaterThan(generate), reason: path);
    }
  });

  test('Debug-signed beta release workflow is removed', () {
    expect(
      File('.github/workflows/android-beta-apk.yml').existsSync(),
      isFalse,
    );
  });
}
