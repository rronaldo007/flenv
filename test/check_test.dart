import 'dart:io';

import 'package:flenv/src/check.dart';
import 'package:flenv/src/create.dart';
import 'package:flenv/src/host.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

void main() {
  late Directory sandbox;
  late String project;
  late String jdkRoot;
  late Host host;

  Host hostWith(Map<String, String> environment) {
    final majors = {
      for (final (name, major) in [('jdk11', 11), ('jdk17', 17)])
        p.join(jdkRoot, name): major,
    };
    return Host(
      environment: environment,
      homeDir: p.join(sandbox.path, 'home'),
      fvmVersionsDir: p.join(sandbox.path, 'fvm'),
      javaMajor: (home) => majors[home],
    );
  }

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_check_');
    project = copyFixture('mi_card', sandbox.path);
    jdkRoot = p.join(sandbox.path, 'jvm');
    for (final jdk in ['jdk11', 'jdk17']) {
      File(p.join(jdkRoot, jdk, 'bin', 'javac')).createSync(recursive: true);
    }
    File(
        p.join(
          sandbox.path,
          'fvm',
          '3.7.12',
          'bin',
          'cache',
          'dart-sdk',
          'version',
        ),
      )
      ..createSync(recursive: true)
      ..writeAsStringSync('2.19.6\n');
    host = hostWith({});
    create(projectRoot: project, host: host, jdkRoots: [jdkRoot]);
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  CheckReport run() => check(projectRoot: project, host: host);

  CheckLine line(CheckReport report, String layer) =>
      report.lines.firstWhere((l) => l.layer == layer);

  void expectFail(String layer, String fix) {
    final report = run();
    expect(report.passed, isFalse);
    final failed = line(report, layer);
    expect(failed.status, Status.fail, reason: failed.detail);
    expect(failed.fix, contains(fix));
  }

  group('fails, with the fix', () {
    test('without flutter-env.yaml', () {
      File(p.join(project, 'flutter-env.yaml')).deleteSync();
      expectFail('env', 'flenv create');
    });

    test('without the .flenv/java link', () {
      Link(p.join(project, '.flenv', 'java')).deleteSync();
      expectFail('java', 'flenv create');
    });

    test('when the linked Java has no compiler', () {
      File(p.join(jdkRoot, 'jdk11', 'bin', 'javac')).deleteSync();
      expectFail('java', 'sudo apt install openjdk-11-jdk');
    });

    test('when the linked Java is not the declared one', () {
      final yaml = File(p.join(project, 'flutter-env.yaml'));
      yaml.writeAsStringSync(
        yaml.readAsStringSync().replaceAll('java: 11', 'java: 17'),
      );
      expectFail('java', 'flenv create');
    });

    test('when android/gradle.properties lost the line', () {
      final properties = File(p.join(project, 'android', 'gradle.properties'));
      properties.writeAsStringSync(
        properties
            .readAsLinesSync()
            .where((l) => !l.startsWith('org.gradle.java.home'))
            .join('\n'),
      );
      expectFail('gradle', 'flenv create');
    });

    test('when a global gradle.properties overrides the project', () {
      File(p.join(host.gradleUserHome, 'gradle.properties'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          'org.gradle.java.home=${p.join(jdkRoot, 'jdk17')}\n',
        );
      expectFail('gradle', 'remove org.gradle.java.home from');
    });

    test('when the declared Java is outside the Gradle and AGP window', () {
      final yaml = File(p.join(project, 'flutter-env.yaml'));
      yaml.writeAsStringSync(
        yaml.readAsStringSync().replaceAll('java: 11', 'java: 17'),
      );
      expectFail('window', 'between 11 and 16');
    });

    test('when the declared Flutter ships a Dart the pubspec refuses', () {
      final pubspec = File(p.join(project, 'pubspec.yaml'));
      pubspec.writeAsStringSync(
        pubspec.readAsStringSync().replaceAll('">=2.1.0 <3.0.0"', '^3.0.0'),
      );
      expectFail('dart', 'environment.sdk');
    });

    test('when the declared Flutter is not installed by fvm', () {
      Directory(p.join(sandbox.path, 'fvm', '3.7.12'))
          .deleteSync(recursive: true);
      expectFail('flutter', 'fvm install 3.7.12');
    });

    test('when .fvmrc disagrees with flutter-env.yaml', () {
      File(p.join(project, '.fvmrc'))
          .writeAsStringSync('{"flutter": "3.50.0"}');
      expectFail('fvm', 'fvm use 3.7.12');
    });
  });

  group('a channel declared in flutter-env.yaml', () {
    test('is a warning, with the real version and the fix', () {
      final stable = p.join(sandbox.path, 'fvm', 'stable');
      File(p.join(stable, 'bin', 'cache', 'flutter.version.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{"frameworkVersion": "3.50.0"}');
      final yaml = File(p.join(project, 'flutter-env.yaml'));
      yaml.writeAsStringSync(
        yaml.readAsStringSync().replaceAll(
          'flutter: 3.7.12',
          'flutter: stable',
        ),
      );
      expect(yaml.readAsStringSync(), contains('flutter: stable'));

      final flutter = line(run(), 'flutter');

      expect(flutter.status, Status.warn);
      expect(flutter.detail, contains('"stable" (3.50.0 today)'));
      expect(
        flutter.fix,
        'set flutter: 3.50.0 in flutter-env.yaml, '
        'then fvm use 3.50.0',
      );
    });

    test('a fixed version stays ok', () {
      final flutter = line(run(), 'flutter');
      expect(flutter.status, Status.ok);
      expect(flutter.detail, '3.7.12 installed by fvm');
    });
  });

  group('widget templates', () {
    test('warns below Dart language 2.17, with the command', () {
      final ide = line(run(), 'ide');
      expect(ide.status, Status.warn);
      expect(ide.detail, contains('Dart language 2.1'));
      expect(ide.fix, 'flenv templates');
    });

    test('says nothing from 2.17', () {
      final pubspec = File(p.join(project, 'pubspec.yaml'));
      pubspec.writeAsStringSync(
        pubspec.readAsStringSync().replaceFirst(
          '">=2.1.0 <3.0.0"',
          '">=2.17.0 <3.0.0"',
        ),
      );
      expect(run().lines.map((l) => l.layer), isNot(contains('ide')));
    });
  });

  test('says when it skips a layer it cannot read', () {
    final settings = File(p.join(project, 'android', 'settings.gradle'));
    File(
      p.join(project, 'android', 'build.gradle'),
    ).writeAsStringSync('buildscript { dependencies { classpath "\$agp" } }\n');
    settings.writeAsStringSync(
      'plugins {\n  alias(libs.plugins.android.application)\n}\n',
    );

    final window = line(run(), 'window');

    expect(window.status, Status.skip);
    expect(window.detail, contains('version catalog'));
  });

  test('passes on a project set up by flenv create', () {
    final report = run();
    expect(
      report.passed,
      isTrue,
      reason: report.lines.map((l) => '${l.layer}: ${l.detail}').join('\n'),
    );
    expect(
      report.lines.map((l) => l.layer),
      containsAll(['flutter', 'fvm', 'dart', 'java', 'gradle', 'window']),
    );
  });

  test('writes nothing', () {
    String state() {
      final entries =
          Directory(project).listSync(recursive: true, followLinks: false).map((
            e,
          ) {
            final stat = e.statSync();
            return '${e.path} ${stat.size} ${stat.modified.microsecondsSinceEpoch}';
          }).toList()..sort();
      return entries.join('\n');
    }

    final before = state();
    final report = run();
    expect(report.lines, isNotEmpty);
    expect(state(), before);
  });
}
