import 'dart:io';

import 'package:flenv/src/create.dart';
import 'package:flenv/src/finding.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/tables.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

import 'support/fixture.dart';

void main() {
  late Directory sandbox;
  late String project;
  late String jdkRoot;
  late Host host;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_create_');
    project = copyFixture('mi_card', sandbox.path);
    jdkRoot = p.join(sandbox.path, 'jvm');
    final majors = <String, int>{};
    for (final (name, major) in [('jdk11', 11), ('jdk17', 17), ('jdk21', 21)]) {
      File(p.join(jdkRoot, name, 'bin', 'javac')).createSync(recursive: true);
      majors[p.join(jdkRoot, name)] = major;
    }
    host = Host(
      environment: {},
      homeDir: p.join(sandbox.path, 'home'),
      fvmVersionsDir: p.join(sandbox.path, 'fvm'),
      javaMajor: (home) => majors[home],
    );
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  File envFile() => File(p.join(project, 'flutter-env.yaml'));

  CreateResult run({String? flutter, int? java}) => create(
    projectRoot: project,
    host: host,
    flutter: flutter,
    java: java,
    jdkRoots: [jdkRoot],
  );

  group('refuses', () {
    test('a project without .fvmrc and without --flutter', () {
      File(p.join(project, '.fvmrc')).deleteSync();
      expect(
        run,
        throwsA(
          isA<CreateException>().having(
            (e) => e.message,
            'message',
            contains('fvm use'),
          ),
        ),
      );
      expect(envFile().existsSync(), isFalse);
    });

    test('a Gradle version outside the table, asking for --java', () {
      final wrapper = File(
        p.join(
          project,
          'android',
          'gradle',
          'wrapper',
          'gradle-wrapper.properties',
        ),
      );
      wrapper.writeAsStringSync(
        wrapper.readAsStringSync().replaceAll(
          'gradle-7.0.2-all.zip',
          'gradle-10.0-all.zip',
        ),
      );
      expect(wrapper.readAsStringSync(), contains('gradle-10.0-all.zip'));
      expect(
        run,
        throwsA(
          isA<CreateException>().having(
            (e) => e.message,
            'message',
            contains('--java'),
          ),
        ),
      );
      expect(envFile().existsSync(), isFalse);
    });

    test('a project without android/gradle.properties, writing nothing', () {
      File(p.join(project, 'android', 'gradle.properties')).deleteSync();
      expect(run, throwsA(isA<CreateException>()));
      expect(envFile().existsSync(), isFalse);
    });

    test('flags when flutter-env.yaml already exists', () {
      envFile().writeAsStringSync('flutter: 3.7.12\njava: 11\n');
      expect(() => run(java: 17), throwsA(isA<CreateException>()));
    });
  });

  test(
    'keeps an existing flutter-env.yaml even when the project says otherwise',
    () {
      envFile().writeAsStringSync('flutter: 3.7.12\njava: 17\n');

      final result = run();

      expect(envFile().readAsStringSync(), 'flutter: 3.7.12\njava: 17\n');
      expect(result.written, isNull);
      expect(result.link.jdk, p.join(jdkRoot, 'jdk17'));
    },
  );

  test(
    'writes flutter-env.yaml from .fvmrc and the Gradle files, then links',
    () {
      expect(envFile().existsSync(), isFalse);

      final result = run();

      expect(envFile().readAsStringSync(), 'flutter: 3.7.12\njava: 11\n');
      expect(result.written, [
        'flutter 3.7.12: from .fvmrc',
        'java 11: Gradle 7.0.2 runs on Java 8 to 16, '
            'Android Gradle Plugin 7.0.1 needs Java 11 or newer; '
            'lowest LTS that fits',
      ]);
      expect(result.link.jdk, p.join(jdkRoot, 'jdk11'));
      expect(result.changed, [
        'flutter-env.yaml',
        '.flenv/java',
        'android/gradle.properties',
        '.gitignore',
        '.flenv/bin/activate',
      ]);
      expect(result.warnings, [
        'Flutter 3.7.12 is not installed: run "fvm install 3.7.12"',
      ]);
    },
  );

  test('refuses a flutter version that leaves the fvm directory', () {
    expect(
      () => run(flutter: '../../etc', java: 11),
      throwsA(isA<CreateException>()),
    );
    expect(envFile().existsSync(), isFalse);
  });

  test('no warning when the declared Flutter is installed', () {
    Directory(p.join(host.fvmVersionsDir, '3.7.12', 'bin'))
        .createSync(recursive: true);
    expect(run().warnings, isEmpty);
  });

  test('changes nothing on a second run', () {
    run();
    final second = run();
    expect(second.changed, isEmpty);
  });

  test('uses --flutter and --java when creating', () {
    final result = run(flutter: '3.10.6', java: 17);
    expect(envFile().readAsStringSync(), 'flutter: 3.10.6\njava: 17\n');
    expect(result.written, ['flutter 3.10.6: given', 'java 17: given']);
  });

  group('a channel in .fvmrc', () {
    void channel(String name) =>
        File(p.join(project, '.fvmrc'))
            .writeAsStringSync('{\n  "flutter": "$name"\n}');

    test('refuses a channel that fvm has not installed', () {
      channel('stable');
      expect(
        () => run(java: 11),
        throwsA(
          isA<CreateException>().having(
            (e) => e.message,
            'message',
            contains('fvm install stable'),
          ),
        ),
      );
      expect(envFile().existsSync(), isFalse);
    });

    test('writes the real version of stable and recommends pinning it', () {
      channel('stable');
      File(
          p.join(
            host.fvmVersionsDir,
            'stable',
            'bin',
            'cache',
            'flutter.version.json',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync('{"frameworkVersion": "3.50.0"}');

      final result = run(java: 11);

      expect(envFile().readAsStringSync(), 'flutter: 3.50.0\njava: 11\n');
      expect(
        result.written!.first,
        'flutter 3.50.0: from .fvmrc ("stable" today)',
      );
      expect(result.warnings, contains(contains('fvm use 3.50.0')));
    });
  });

  group('javaForProject', () {
    Finding<int> pick(String gradle, String agp) =>
        javaForProject(gradle: Version.parse(gradle), agp: Version.parse(agp));

    test('is unknown outside the sourced table', () {
      expect(pick('10.0.0', '9.1.1'), isA<Unknown<int>>());
      expect(pick('6.9.0', '7.0.1'), isA<Unknown<int>>());
      expect(pick('9.3.1', '10.0.0'), isA<Unknown<int>>());
    });

    test('is unknown when Gradle and the plugin share no LTS', () {
      final none = pick('7.0.2', '8.1.0');
      expect(none, isA<Unknown<int>>());
      expect((none as Unknown<int>).reason, contains('no LTS'));
    });

    test('picks the lowest LTS inside the window', () {
      expect((pick('7.0.2', '7.0.1') as Known<int>).value, 11);
      expect((pick('7.5.0', '7.2.0') as Known<int>).value, 11);
      expect((pick('8.4.0', '7.0.1') as Known<int>).value, 11);
      expect((pick('9.3.1', '9.1.1') as Known<int>).value, 17);
      expect((pick('9.5.0', '9.3.1') as Known<int>).value, 17);
    });
  });
}
