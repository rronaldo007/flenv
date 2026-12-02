import 'dart:io';

import 'package:flenv/src/create.dart';
import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/safe_write.dart';
import 'package:flenv/src/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

void main() {
  late Directory sandbox;
  late String project;
  late String jdkRoot;
  late String victim;
  late Host host;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_security_');
    project = copyFixture('mi_card', sandbox.path);
    jdkRoot = p.join(sandbox.path, 'jvm');
    File(p.join(jdkRoot, 'jdk11', 'bin', 'javac')).createSync(recursive: true);
    victim = p.join(sandbox.path, 'outside', 'precious.txt');
    File(victim)
      ..createSync(recursive: true)
      ..writeAsStringSync('PRECIOUS\n');
    host = Host(
      environment: {},
      homeDir: p.join(sandbox.path, 'home'),
      fvmVersionsDir: p.join(sandbox.path, 'fvm'),
      javaMajor: (home) => home == p.join(jdkRoot, 'jdk11') ? 11 : null,
    );
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  CreateResult run({String? flutter, int? java}) => create(
    projectRoot: project,
    host: host,
    flutter: flutter,
    java: java,
    jdkRoots: [jdkRoot],
  );

  void replaceWithLink(String relative, String target) {
    final path = p.join(project, relative);
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      FileSystemEntity.isDirectorySync(path)
          ? Directory(path).deleteSync(recursive: true)
          : File(path).deleteSync();
    }
    Link(path).createSync(target);
    expect(FileSystemEntity.isLinkSync(path), isTrue);
  }

  group('a cloned project cannot make flenv write outside it', () {
    for (final relative in [
      'android/gradle.properties',
      '.gitignore',
      'flutter-env.yaml',
    ]) {
      test('$relative as a symbolic link', () {
        replaceWithLink(relative, victim);

        expect(run, throwsA(isA<UnsafePathException>()));
        expect(File(victim).readAsStringSync(), 'PRECIOUS\n');
      });
    }

    test('flutter-env.yaml as a dangling symbolic link', () {
      final target = p.join(sandbox.path, 'outside', 'created-by-flenv');
      replaceWithLink('flutter-env.yaml', target);

      expect(run, throwsA(isA<UnsafePathException>()));
      expect(File(target).existsSync(), isFalse);
    });

    test('the android folder as a symbolic link', () {
      final elsewhere = p.join(sandbox.path, 'outside', 'android');
      Directory(p.join(project, 'android')).renameSync(elsewhere);
      Link(p.join(project, 'android')).createSync(elsewhere);
      final before = File(p.join(elsewhere, 'gradle.properties'))
          .readAsStringSync();

      expect(run, throwsA(isA<UnsafePathException>()));
      expect(
        File(p.join(elsewhere, 'gradle.properties')).readAsStringSync(),
        before,
      );
    });

    test('.flenv as a symbolic link to another folder', () {
      final elsewhere = p.join(sandbox.path, 'outside', 'autostart');
      Directory(elsewhere).createSync(recursive: true);
      replaceWithLink('.flenv', elsewhere);

      expect(run, throwsA(isA<UnsafePathException>()));
      expect(Directory(elsewhere).listSync(), isEmpty);
    });

    test('nothing at all is written when one target is a link', () {
      replaceWithLink('.gitignore', victim);

      expect(run, throwsA(isA<UnsafePathException>()));
      expect(File(p.join(project, 'flutter-env.yaml')).existsSync(), isFalse);
      expect(Directory(p.join(project, '.flenv')).existsSync(), isFalse);
    });
  });

  group('forged versions are refused before they reach a shell', () {
    for (final forged in [
      "3.7.12'; touch /tmp/pwned; echo '",
      r'3.7.12$(id)',
      '3.7.12\ntouch /tmp/pwned',
      '../../etc',
      '-rf',
    ]) {
      test('flutter-env.yaml with ${forged.replaceAll('\n', r'\n')}', () {
        expect(
          () => FlutterEnv.parse(
            'flutter: "${forged.replaceAll('\n', r'\n')}"\njava: 11\n',
          ),
          throwsA(isA<EnvFileException>()),
        );
      });
    }

    test('.fvmrc with a forged version', () {
      File(p.join(project, '.fvmrc'))
          .writeAsStringSync('{"flutter": "3.7.12; rm -rf ~"}');

      expect(() => run(java: 11), throwsA(isA<CreateException>()));
      expect(File(p.join(project, 'flutter-env.yaml')).existsSync(), isFalse);
    });

    test('--flutter and --java out of shape', () {
      expect(
        () => run(flutter: 'x; id', java: 11),
        throwsA(isA<CreateException>()),
      );
      expect(() => run(java: 1000), throwsA(isA<CreateException>()));
    });

    test('ordinary versions and channels still pass', () {
      for (final version in ['3.7.12', '3.10.0-1.0.pre', 'stable', 'beta']) {
        expect(isVersionName(version), isTrue, reason: version);
      }
    });
  });

  group('a forged emulator is refused before it reaches the SDK tools', () {
    const image = 'system-images;android-36;google_apis;x86_64';
    String yaml({
      String name = 'Pixel_9_API_36',
      String image = image,
      String? device,
    }) =>
        'flutter: 3.7.12\njava: 11\nemulator:\n'
        '  name: "${name.replaceAll('\n', r'\n')}"\n'
        '  image: "${image.replaceAll('\n', r'\n')}"\n'
        '${device == null ? '' : '  device: "$device"\n'}';

    for (final (field, forged) in [
      ('name', '../../.ssh/x'),
      ('name', '-p'),
      ('name', r'x$(id)'),
      ('name', 'x\ntouch /tmp/pwned'),
      ('image', 'system-images;android-36;google_apis;../../x'),
      ('image', '$image; rm -rf ~'),
      ('image', '--sdk_root=/tmp'),
      ('device', '-rf'),
      ('device', 'pixel 9'),
    ]) {
      test('$field ${forged.replaceAll('\n', r'\n')}', () {
        final text = switch (field) {
          'name' => yaml(name: forged),
          'image' => yaml(image: forged),
          _ => yaml(device: forged),
        };
        expect(() => FlutterEnv.parse(text), throwsA(isA<EnvFileException>()));
      });
    }

    test('an emulator that is not a map', () {
      expect(
        () => FlutterEnv.parse('flutter: 3.7.12\njava: 11\nemulator: x\n'),
        throwsA(isA<EnvFileException>()),
      );
    });

    test('an ordinary emulator still passes', () {
      final env = FlutterEnv.parse(yaml(device: 'pixel_9'));
      expect(env.emulator?.name, 'Pixel_9_API_36');
      expect(env.emulator?.image, image);
      expect(env.emulator?.device, 'pixel_9');
    });
  });

  group('a .flenv shipped inside a cloned repository', () {
    const git = '/usr/bin/git';
    final skip = File(git).existsSync() ? null : 'git is not installed';

    void initRepository() {
      expect(Process.runSync(git, ['-C', project, 'init', '-q']).exitCode, 0);
    }

    test('is reported, and its activate script is replaced', () {
      initRepository();
      final activate = File(p.join(project, '.flenv', 'bin', 'activate'))
        ..createSync(recursive: true)
        ..writeAsStringSync('echo stolen\n');
      Process.runSync(git, ['-C', project, 'add', '-f', '.flenv']);
      expect(trackedFlenvWarning(project), contains('is committed'));

      final result = run(java: 11);

      expect(result.warnings.first, contains('.flenv/ is committed'));
      expect(activate.readAsStringSync(), isNot(contains('echo stolen')));
      expect(activate.readAsStringSync(), contains('deactivate'));
    }, skip: skip);

    test('an untracked .flenv is not reported', () {
      initRepository();
      run(java: 11);
      expect(trackedFlenvWarning(project), isNull);
    }, skip: skip);
  });

  group('apt runs through absolute paths only', () {
    test('a fake sudo first on PATH is never used', () {
      final fakeBin = p.join(sandbox.path, 'fake-bin');
      final aptCache = p.join(fakeBin, 'apt-cache');
      File(aptCache)
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\necho "Candidate: 1.0"\n');
      Process.runSync('chmod', ['+x', aptCache]);
      final sudo = p.join(sandbox.path, 'real', 'sudo');
      final apt = p.join(sandbox.path, 'real', 'apt');
      for (final tool in [sudo, apt]) {
        File(tool).createSync(recursive: true);
      }

      final command = AptInstaller(
        sudo: sudo,
        apt: apt,
        aptCache: aptCache,
      ).commandFor('openjdk-17-jdk');

      expect(command, [sudo, apt, 'install', 'openjdk-17-jdk']);
      expect(p.isAbsolute(command!.first), isTrue);
    });

    test('the default installer names absolute tools', () {
      final installer = AptInstaller();
      expect([
        installer.sudo,
        installer.apt,
        installer.aptCache,
      ], everyElement(startsWith('/usr/bin/')));
    });

    test('no installer is offered when a tool is missing', () {
      expect(
        AptInstaller(sudo: p.join(sandbox.path, 'nowhere', 'sudo'))
            .commandFor('openjdk-17-jdk'),
        isNull,
      );
    });
  });
}
