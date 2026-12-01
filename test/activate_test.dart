import 'dart:io';

import 'package:flenv/src/activate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _probe = r'''
export PATH=/usr/bin:/bin
PS1='$ '
source "$P/.flenv/bin/activate"
echo "A|$JAVA_HOME|$PS1|$(command -v java)|$(command -v flutter)|$FLENV_PROJECT"
source "$P/.flenv/bin/activate"
echo "B|$PS1|$PATH"
deactivate
echo "C|${JAVA_HOME-unset}|$PS1|$PATH|$(type deactivate >/dev/null 2>&1 && echo has || echo none)"
''';

String? _shell(String name) {
  for (final dir in ['/usr/bin', '/bin', '/usr/local/bin']) {
    final path = p.join(dir, name);
    if (File(path).existsSync()) return path;
  }
  return null;
}

void main() {
  late Directory sandbox;
  late String project;
  late String sdk;

  void fakeExecutable(String path) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\necho fake\n');
    Process.runSync('chmod', ['+x', path]);
  }

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_activate_');
    project = p.join(sandbox.path, "my app's");
    sdk = p.join(sandbox.path, 'fvm', 'versions', '3.7.12');
    fakeExecutable(p.join(project, '.flenv', 'java', 'bin', 'java'));
    fakeExecutable(p.join(sdk, 'bin', 'flutter'));
    writeActivate(
      project,
      activateScript(projectRoot: project, flutterSdk: sdk),
    );
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  Map<String, String> lines(ProcessResult result) {
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return {
      for (final line in '${result.stdout}'.trim().split('\n'))
        line.substring(0, 1): line.substring(2),
    };
  }

  for (final shell in ['bash', 'zsh']) {
    final path = _shell(shell);
    final skip = path == null ? '$shell is not installed' : null;
    final args = shell == 'bash'
        ? ['--norc', '--noprofile', '-c']
        : ['-f', '-c'];

    group(shell, () {
      test('refuses to activate over a Python virtual environment', () {
        final result = Process.runSync(
          path!,
          [
            ...args,
            r'export VIRTUAL_ENV=/venv; source "$P/.flenv/bin/activate"; '
                r'echo "status $? ${JAVA_HOME-unset}"',
          ],
          environment: {'P': project},
          includeParentEnvironment: false,
        );
        expect('${result.stdout}', contains('status 1 unset'));
        expect('${result.stderr}', contains('run deactivate first'));
      }, skip: skip);

      test('activates, shows (flenv), and deactivate restores everything', () {
        final out = lines(
          Process.runSync(
            path!,
            [...args, 'export JAVA_HOME=/old/jdk\n$_probe'],
            environment: {'P': project},
            includeParentEnvironment: false,
          ),
        );

        expect(out['A']!.split('|'), [
          p.join(project, '.flenv', 'java'),
          r'(flenv) $ ',
          p.join(project, '.flenv', 'java', 'bin', 'java'),
          p.join(sdk, 'bin', 'flutter'),
          project,
        ]);
        final again = out['B']!.split('|');
        expect(again[0], r'(flenv) $ ');
        expect('.flenv/java/bin'.allMatches(again[1]), hasLength(1));
        expect(out['C']!.split('|'), [
          '/old/jdk',
          r'$ ',
          '/usr/bin:/bin',
          'none',
        ]);
      }, skip: skip);

      test('unsets JAVA_HOME on deactivate when it was not set before', () {
        final out = lines(
          Process.runSync(
            path!,
            [...args, _probe],
            environment: {'P': project},
            includeParentEnvironment: false,
          ),
        );
        expect(out['C']!.split('|').first, 'unset');
      }, skip: skip);

      test('leaves the prompt alone with FLENV_DISABLE_PROMPT', () {
        final out = lines(
          Process.runSync(
            path!,
            [...args, 'export FLENV_DISABLE_PROMPT=1\n$_probe'],
            environment: {'P': project},
            includeParentEnvironment: false,
          ),
        );
        expect(out['A']!.split('|')[1], r'$ ');
      }, skip: skip);
    });
  }

  test('writeActivate reports no change when the script is identical', () {
    final script = activateScript(projectRoot: project, flutterSdk: sdk);
    expect(writeActivate(project, script), isFalse);
    expect(writeActivate(project, '$script\n'), isTrue);
  });
}
