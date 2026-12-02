import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _version = '0.3.9';
const _tagRef = 'refs/tags/$_version';

enum _Tag { missing, matching, different, annotated }

typedef _Publication = ({
  ProcessResult process,
  String builtSha,
  String previousSha,
  String tagCommit,
});

void main() {
  final bash = Platform.isWindows
      ? 'C:/Program Files/Git/bin/bash.exe'
      : '/bin/bash';
  final unavailable = !File(bash).existsSync();

  test(
    'new release targets the exact built commit despite a prefix tag',
    () async {
      final result = await _publish(bash, prefixTag: true);

      expect(result.process.exitCode, 0, reason: '${result.process.stderr}');
      expect(result.tagCommit, result.builtSha);
      expect(result.process.stdout, contains('<create> <$_version>'));
      expect(result.process.stdout, contains('<--verify-tag>'));
      expect(
        result.process.stdout,
        contains('<--target> <${result.builtSha}>'),
      );
    },
    skip: unavailable,
  );

  test('existing mismatched tag aborts without touching the release', () async {
    final result = await _publish(
      bash,
      tag: _Tag.different,
      existingRelease: true,
    );

    expect(result.process.exitCode, 1);
    expect(result.process.stdout, contains('Enable move_release_tag'));
    expect(result.process.stdout, isNot(contains('MUTATION')));
    expect(result.tagCommit, result.previousSha);
  }, skip: unavailable);

  test(
    'matching tag permits updating artifacts from the same commit',
    () async {
      final result = await _publish(
        bash,
        tag: _Tag.matching,
        existingRelease: true,
      );

      expect(result.process.exitCode, 0, reason: '${result.process.stderr}');
      expect(result.tagCommit, result.builtSha);
      expect(result.process.stdout, contains('<edit> <$_version>'));
      expect(result.process.stdout, contains('<upload> <$_version>'));
    },
    skip: unavailable,
  );

  test('existing draft without a tag also targets the built commit', () async {
    final result = await _publish(bash, existingRelease: true);

    expect(result.process.exitCode, 0, reason: '${result.process.stderr}');
    expect(result.tagCommit, result.builtSha);
    expect(result.process.stdout, contains('<edit> <$_version>'));
    expect(result.process.stdout, contains('<--target> <${result.builtSha}>'));
  }, skip: unavailable);

  test('tag lookup failure is not treated as a missing tag', () async {
    final result = await _publish(bash, failTagLookup: true);

    expect(result.process.exitCode, 69);
    expect(result.process.stderr, contains('test tag lookup failed'));
    expect(result.process.stdout, isNot(contains('MUTATION')));
    expect(result.tagCommit, isEmpty);
  }, skip: unavailable);

  test(
    'concurrent tag creation aborts before editing or uploading a release',
    () async {
      final result = await _publish(
        bash,
        existingRelease: true,
        concurrentTagUpdate: true,
      );

      expect(result.process.exitCode, isNot(0));
      expect(result.process.stderr, contains('stale info'));
      expect(result.process.stdout, isNot(contains('MUTATION')));
      expect(result.tagCommit, result.previousSha);
    },
    skip: unavailable,
  );

  test('explicit opt-in can move an annotated release tag', () async {
    final result = await _publish(
      bash,
      tag: _Tag.annotated,
      moveTag: true,
      existingRelease: true,
    );

    expect(result.process.exitCode, 0, reason: '${result.process.stderr}');
    expect(result.tagCommit, result.builtSha);
    expect(result.process.stdout, contains('<upload> <$_version>'));
  }, skip: unavailable);

  test('rechecks a matching tag before uploading APKs', () async {
    final result = await _publish(
      bash,
      tag: _Tag.matching,
      existingRelease: true,
      concurrentTagUpdate: true,
    );

    expect(result.process.exitCode, 1);
    expect(result.process.stdout, contains('no longer points to built commit'));
    expect(result.process.stdout, isNot(contains('MUTATION')));
    expect(result.tagCommit, result.previousSha);
  }, skip: unavailable);
}

Future<String> _git(Directory directory, List<String> arguments) async {
  final result = await Process.run('git', [
    '-c',
    'user.name=Release Test',
    '-c',
    'user.email=release@example.test',
    '-c',
    'commit.gpgsign=false',
    '-c',
    'tag.gpgSign=false',
    ...arguments,
  ], workingDirectory: directory.path);
  expect(result.exitCode, 0, reason: 'git $arguments: ${result.stderr}');
  return (result.stdout as String).trim();
}

String _runScript(String workflow, String stepName) {
  final stepStart = workflow.indexOf('      - name: $stepName\n');
  expect(stepStart, isNonNegative);
  final lines = workflow.substring(stepStart).split('\n');
  final nextStep = lines.indexWhere(
    (line) => line.startsWith('      - name: '),
    1,
  );
  final step = nextStep < 0 ? lines : lines.take(nextStep);
  final run = step.toList().indexOf('        run: |');
  expect(run, isNonNegative);
  return step
      .skip(run + 1)
      .takeWhile((line) => line.trim().isEmpty || line.startsWith('          '))
      .map((line) => line.length >= 10 ? line.substring(10) : '')
      .join('\n');
}

Future<_Publication> _publish(
  String bash, {
  _Tag tag = _Tag.missing,
  bool prefixTag = false,
  bool existingRelease = false,
  bool moveTag = false,
  bool failTagLookup = false,
  bool concurrentTagUpdate = false,
}) async {
  final workspace = Directory.systemTemp.createTempSync('release-publish-');
  addTearDown(() => workspace.deleteSync(recursive: true));
  final checkout = Directory('${workspace.path}/checkout')..createSync();
  final remote = Directory('${workspace.path}/remote.git')..createSync();
  Directory('${checkout.path}/build/release-apks').createSync(recursive: true);
  for (final name in ['test.apk', 'etonify-update.json']) {
    File('${checkout.path}/build/release-apks/$name').createSync();
  }
  await _git(checkout, ['init', '-q', '--template=']);
  await _git(remote, ['init', '-q', '--bare', '--template=']);
  await _git(checkout, ['remote', 'add', 'origin', '../remote.git']);
  await _git(checkout, ['commit', '-qm', 'previous', '--allow-empty']);
  final previousSha = await _git(checkout, ['rev-parse', 'HEAD']);
  await _git(checkout, ['commit', '-qm', 'APK source', '--allow-empty']);
  final builtSha = await _git(checkout, ['rev-parse', 'HEAD']);
  await _git(checkout, ['push', '-q', 'origin', 'HEAD:refs/heads/master']);
  if (prefixTag) {
    await _git(checkout, ['push', '-q', 'origin', '$previousSha:${_tagRef}0']);
  }
  if (tag != _Tag.missing) {
    final target = tag == _Tag.matching ? builtSha : previousSha;
    await _git(checkout, [
      'tag',
      if (tag == _Tag.annotated) ...['-a', '-m', 'Previous release'],
      _version,
      target,
    ]);
    await _git(checkout, ['push', '-q', 'origin', _tagRef]);
  }

  final workflow = File(
    '.github/workflows/android-release.yml',
  ).readAsStringSync().replaceAll('\r\n', '\n');
  final preflight = _runScript(workflow, 'Check release tag');
  final publish = _runScript(workflow, 'Create or update draft GitHub Release');
  final result = await Process.run(
    bash,
    [
      '-e',
      '-o',
      'pipefail',
      '-c',
      '''
git() {
  if [[ "\$1" == ls-remote && "\$FAIL_TAG_LOOKUP" == true ]]; then
    echo 'test tag lookup failed' >&2
    return 69
  fi
  command git "\$@"
}
gh() {
  if [[ "\$1 \$2" == 'release view' ]]; then
    [[ "\$EXISTING_RELEASE" == true ]]
    return
  fi
  if [[ "\$1" != release || ! "\$2" =~ ^(create|edit|upload)\$ ]]; then
    echo 'unexpected gh command' >&2
    return 2
  fi
  printf 'MUTATION'
  printf ' <%s>' "\$@"
  printf '\\n'
}

# Run the workflow's actual preflight and pass its outputs to the publish step.
$preflight
source "\$GITHUB_OUTPUT"
EXPECTED_TAG_OBJECT="\$object"
EXPECTED_TAG_COMMIT="\$commit"
if [[ "\$CONCURRENT_TAG_UPDATE" == true ]]; then
  command git --git-dir=../remote.git update-ref "refs/tags/\$TAG_NAME" "\$PREVIOUS_SHA"
fi
$publish
''',
    ],
    workingDirectory: checkout.path,
    environment: {
      'GITHUB_SHA': builtSha,
      'GITHUB_OUTPUT': 'tag-check.out',
      'TAG_NAME': _version,
      'RELEASE_VERSION': _version,
      'RELEASE_TITLE': 'v$_version',
      'PREVIOUS_SHA': previousSha,
      'EXISTING_RELEASE': '$existingRelease',
      'MOVE_RELEASE_TAG': '$moveTag',
      'FAIL_TAG_LOOKUP': '$failTagLookup',
      'CONCURRENT_TAG_UPDATE': '$concurrentTagUpdate',
      'LC_ALL': 'C',
    },
  );
  final tags = await _git(remote, [
    'for-each-ref',
    '--format=%(refname) %(objectname) %(*objectname)',
    _tagRef,
  ]);
  final exact = tags.split('\n').where((line) => line.startsWith('$_tagRef '));
  return (
    process: result,
    builtSha: builtSha,
    previousSha: previousSha,
    tagCommit: exact.isEmpty ? '' : exact.single.trim().split(' ').last,
  );
}
