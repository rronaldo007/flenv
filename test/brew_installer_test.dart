import 'dart:io';

import 'package:flenv/src/brew_installer.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/platform.dart';
import 'package:flenv/src/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

class AnsweringConsole implements Console {
  AnsweringConsole(this._answers);

  final List<String> _answers;
  final questions = <String>[];

  @override
  bool get interactive => true;

  @override
  void say(String line) {}

  @override
  String? ask(String question) {
    questions.add(question);
    return _answers.isEmpty ? null : _answers.removeAt(0);
  }
}

void main() {
  late Directory sandbox;
  late String appleSilicon;
  late String intel;

  /// A `brew` at [path] that, on `install openjdk@N`, lays out the keg the
  /// way Homebrew does under `<prefix>/opt`, then exits with [exitCode].
  String fakeBrew(String path, {int exitCode = 0}) {
    final prefix = p.dirname(p.dirname(path));
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('''#!/bin/sh
[ "\$1" = install ] || exit 2
home="$prefix/opt/\$2/libexec/openjdk.jdk/Contents/Home"
mkdir -p "\$home/bin" && touch "\$home/bin/java" "\$home/bin/javac"
echo "\$@" > "$prefix/brew-args"
exit $exitCode
''');
    expect(Process.runSync('chmod', ['+x', path]).exitCode, 0);
    return path;
  }

  BrewInstaller installer() =>
      BrewInstaller(appleSiliconBrew: appleSilicon, intelBrew: intel);

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_brew_');
    appleSilicon = p.join(sandbox.path, 'opt', 'homebrew', 'bin', 'brew');
    intel = p.join(sandbox.path, 'usr', 'local', 'bin', 'brew');
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  test('the Homebrew paths are absolute, PATH is never read', () {
    final brew = BrewInstaller();
    expect(brew.appleSiliconBrew, '/opt/homebrew/bin/brew');
    expect(brew.intelBrew, '/usr/local/bin/brew');
  });

  test('no brew at either path: nothing to offer', () {
    expect(installer().commandForJdk(17), isNull);
    expect(installer().brew, isNull);
  });

  test('Apple silicon brew', () {
    fakeBrew(appleSilicon);
    expect(installer().commandForJdk(17), [
      appleSilicon,
      'install',
      'openjdk@17',
    ]);
  });

  test('Intel brew', () {
    fakeBrew(intel);
    expect(installer().commandForJdk(21), [intel, 'install', 'openjdk@21']);
  });

  test('both brews: the Apple silicon one is used', () {
    fakeBrew(appleSilicon);
    fakeBrew(intel);
    expect(installer().commandForJdk(11), [
      appleSilicon,
      'install',
      'openjdk@11',
    ]);
  });

  test('brew installed as a link, as Homebrew does, is found', () {
    final real = fakeBrew(p.join(sandbox.path, 'Homebrew', 'bin', 'brew'));
    Link(appleSilicon).createSync(real, recursive: true);
    expect(installer().commandForJdk(17)?.first, appleSilicon);
  });

  test('Java 8: Intel only', () {
    fakeBrew(appleSilicon);
    expect(installer().commandForJdk(8), isNull);

    File(appleSilicon).deleteSync();
    fakeBrew(intel);
    expect(installer().commandForJdk(8), [intel, 'install', 'openjdk@8']);
  });

  test('a version without an openjdk@ formula: nothing to offer', () {
    fakeBrew(appleSilicon);
    fakeBrew(intel);
    for (final major in [7, 9, 10, 16, 22, 23, 24, 26, 27, 99]) {
      expect(installer().commandForJdk(major), isNull, reason: '$major');
    }
  });

  test('no command uses sudo or anything but the brew found', () {
    for (final brew in [appleSilicon, intel]) {
      fakeBrew(brew);
      for (var major = 6; major <= 30; major++) {
        final command = installer().commandForJdk(major);
        if (command == null) continue;
        expect(command, [brew, 'install', 'openjdk@$major']);
        expect(command.any((word) => word.contains('sudo')), isFalse);
        expect(p.isAbsolute(command.first), isTrue);
      }
      File(brew).deleteSync();
    }
  });

  test('run returns the exit code of brew', () async {
    fakeBrew(intel, exitCode: 3);
    final command = installer().commandForJdk(17)!;
    expect(await installer().run(command), 3);
    expect(
      File(p.join(sandbox.path, 'usr', 'local', 'brew-args'))
          .readAsStringSync(),
      'install openjdk@17\n',
    );
  });

  test(
    'flenv create on a Mac: asks, installs with brew, links the keg',
    () async {
      fakeBrew(appleSilicon);
      final prefix = p.join(sandbox.path, 'opt', 'homebrew');
      final home = p.join(
        prefix,
        'opt',
        'openjdk@17',
        'libexec',
        'openjdk.jdk',
        'Contents',
        'Home',
      );
      final host = Host(
        environment: {},
        homeDir: p.join(sandbox.path, 'Users', 'ana'),
        fvmVersionsDir: p.join(sandbox.path, 'fvm'),
        javaMajor: (h) => h == home ? 17 : null,
        operatingSystem: 'macos',
      );
      final project = copyFixture('mi_card', sandbox.path);
      final console = AnsweringConsole(['y']);

      final result = await createInteractively(
        projectRoot: project,
        host: host,
        console: console,
        installer: installer(),
        java: 17,
        jdkRoots: jdkRootsFor(
          host,
          systemRoot: p.join(
            sandbox.path,
            'Library',
            'Java',
            'JavaVirtualMachines',
          ),
          brewPrefixes: [prefix, p.join(sandbox.path, 'usr', 'local')],
        ),
      );

      expect(
        console.questions.single,
        'Run "$appleSilicon install openjdk@17" now? [y/N] ',
      );
      expect(result.link.jdk, home);
      expect(Link(p.join(project, '.flenv', 'java')).targetSync(), home);
    },
  );
}
