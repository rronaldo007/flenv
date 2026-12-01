import 'dart:io';

import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/recommendations.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

const _checker = '''
object DependencyVersionChecker {
    @VisibleForTesting internal val warnGradleVersion: Version = Version(9, 5, 0)
    @VisibleForTesting internal val errorGradleVersion: Version = Version(9, 3, 1)
    @VisibleForTesting internal val warnJavaVersion: JavaVersion = JavaVersion.VERSION_17
    @VisibleForTesting internal val errorJavaVersion: JavaVersion = JavaVersion.VERSION_17
    @VisibleForTesting internal val warnAGPVersion: AndroidPluginVersion = AndroidPluginVersion(9, 3, 1)
    @VisibleForTesting internal val errorAGPVersion: AndroidPluginVersion = AndroidPluginVersion(9, 1, 1)
    @VisibleForTesting internal val warnKGPVersion: Version = Version(2, 4, 20)
    @VisibleForTesting internal val errorKGPVersion: Version = Version(2, 4, 10)
}
''';

void main() {
  late Directory sandbox;
  late Host host;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_advice_');
    host = Host(
      environment: {},
      homeDir: p.join(sandbox.path, 'home'),
      fvmVersionsDir: p.join(sandbox.path, 'fvm'),
      javaMajor: (_) => null,
    );
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  String sdk(String version, {String? dart, bool checker = false}) {
    final root = p.join(host.fvmVersionsDir, version);
    if (dart != null) {
      File(p.join(root, 'bin', 'cache', 'dart-sdk', 'version'))
        ..createSync(recursive: true)
        ..writeAsStringSync('$dart\n');
    }
    if (checker) {
      File(
          p.join(
            root,
            'packages',
            'flutter_tools',
            'gradle',
            'src',
            'main',
            'kotlin',
            'DependencyVersionChecker.kt',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync(_checker);
    }
    return root;
  }

  void edit(String project, String relative, String from, String to) {
    final file = File(p.join(project, relative));
    final content = file.readAsStringSync();
    expect(content, contains(from));
    file.writeAsStringSync(content.replaceAll(from, to));
  }

  List<String> advise(String project, FlutterEnv env, String flutterSdk) =>
      recommendations(
        projectRoot: project,
        env: env,
        host: host,
        flutterSdk: flutterSdk,
      );

  group('coherent with the declared Flutter', () {
    test('a Flutter without a checker gets no tool advice, even for old '
        'Gradle', () {
      final project = copyFixture('mi_card', sandbox.path);
      final flutterSdk = sdk('3.7.12', dart: '2.19.6');

      final advice = advise(
        project,
        const FlutterEnv(flutter: '3.7.12', java: 11),
        flutterSdk,
      );

      expect(advice, isEmpty);
    });

    test('a project at Flutter\'s own versions gets no advice', () {
      final project = copyFixture('template_kts', sandbox.path);
      final flutterSdk = sdk('3.50.0', dart: '3.14.0', checker: true);

      expect(
        advise(
          project,
          const FlutterEnv(flutter: '3.50.0', java: 17),
          flutterSdk,
        ),
        isEmpty,
      );
    });
  });

  group('Flutter thresholds', () {
    late String project;
    late String flutterSdk;
    const env = FlutterEnv(flutter: '3.50.0', java: 17);

    setUp(() {
      project = copyFixture('template_kts', sandbox.path);
      flutterSdk = sdk('3.50.0', dart: '3.14.0', checker: true);
    });

    test('Gradle under the error threshold is refused', () {
      edit(
        project,
        'android/gradle/wrapper/gradle-wrapper.properties',
        'gradle-9.5.0-all.zip',
        'gradle-9.0.0-all.zip',
      );
      expect(
        advise(project, env, flutterSdk),
        contains(
          startsWith(
            'Flutter 3.50.0 refuses Gradle 9.0.0: upgrade it to 9.3.1',
          ),
        ),
      );
    });

    test('Gradle, AGP and Kotlin under the warning thresholds', () {
      edit(
        project,
        'android/gradle/wrapper/gradle-wrapper.properties',
        'gradle-9.5.0-all.zip',
        'gradle-9.3.1-all.zip',
      );
      edit(
        project,
        'android/settings.gradle.kts',
        'version "9.3.1"',
        'version "9.1.1"',
      );
      edit(
        project,
        'android/settings.gradle.kts',
        'version "2.4.20"',
        'version "2.4.10"',
      );

      final advice = advise(project, env, flutterSdk);

      expect(advice, hasLength(3));
      expect(
        advice[0],
        startsWith('Flutter 3.50.0 will soon drop Gradle 9.3.1'),
      );
      expect(advice[1], contains('Android Gradle Plugin 9.1.1'));
      expect(
        advice[1],
        contains('9.3.1 or newer in android/settings.gradle.kts'),
      );
      expect(advice[2], contains('Kotlin Gradle plugin 2.4.10'));
    });

    test(
      'Kotlin raised by Flutter\'s own Gradle plugin is judged as raised',
      () {
        edit(
          project,
          'android/settings.gradle.kts',
          'version "2.4.20"',
          'version "2.4.0"',
        );
        File(
            p.join(
              flutterSdk,
              'packages',
              'flutter_tools',
              'gradle',
              'build.gradle.kts',
            ),
          )
          ..createSync(recursive: true)
          ..writeAsStringSync(
            'dependencies {\n'
            '    implementation("org.jetbrains.kotlin:kotlin-gradle-plugin:'
            '2.4.10")\n}\n',
          );

        final advice = advise(project, env, flutterSdk);

        expect(advice, hasLength(1));
        expect(
          advice.single,
          startsWith(
            'Flutter 3.50.0 will soon drop Kotlin Gradle plugin 2.4.10',
          ),
        );
        expect(advice.single, contains('it declares 2.4.0, raised to 2.4.10'));
      },
    );

    test('without Flutter\'s Gradle script, the declared Kotlin is judged', () {
      edit(
        project,
        'android/settings.gradle.kts',
        'version "2.4.20"',
        'version "2.4.0"',
      );
      expect(
        advise(project, env, flutterSdk),
        contains(
          startsWith('Flutter 3.50.0 refuses Kotlin Gradle plugin 2.4.0'),
        ),
      );
    });

    test('a Java under Flutter\'s minimum', () {
      expect(
        advise(
          project,
          const FlutterEnv(flutter: '3.50.0', java: 11),
          flutterSdk,
        ),
        contains(
          'Flutter 3.50.0 refuses Java 11: set java: 17 in '
          'flutter-env.yaml',
        ),
      );
    });
  });

  group('Dart and Java of the project', () {
    test('a pubspec that the declared Flutter\'s Dart does not satisfy', () {
      final project = copyFixture('template_kts', sandbox.path);
      final flutterSdk = sdk('3.47.9', dart: '3.13.7');

      expect(
        advise(
          project,
          const FlutterEnv(flutter: '3.47.9', java: 17),
          flutterSdk,
        ),
        contains(
          startsWith(
            'pubspec.yaml asks for Dart ^3.14.0, but Flutter 3.47.9 ships '
            'Dart 3.13.7',
          ),
        ),
      );
    });

    test('a compile target above the declared Java', () {
      final project = copyFixture('mi_card', sandbox.path);
      final appGradle = File(p.join(project, 'android', 'app', 'build.gradle'));
      appGradle.writeAsStringSync(
        '${appGradle.readAsStringSync()}\n'
        'android { compileOptions { sourceCompatibility '
        'JavaVersion.VERSION_17 } }\n',
      );

      expect(
        advise(
          project,
          const FlutterEnv(flutter: '3.7.12', java: 11),
          sdk('3.7.12', dart: '2.19.6'),
        ),
        contains(
          'android/app/build.gradle compiles to Java 17, but '
          'flutter-env.yaml uses Java 11: set java: 17',
        ),
      );
    });
  });

  group('Starship', () {
    Host withEnvironment(Map<String, String> environment) => Host(
      environment: environment,
      homeDir: host.homeDir,
      fvmVersionsDir: host.fvmVersionsDir,
      javaMajor: host.javaMajor,
    );

    test('detected without FLENV_DISABLE_PROMPT', () {
      final project = copyFixture('mi_card', sandbox.path);
      host = withEnvironment({'STARSHIP_SHELL': 'zsh'});
      expect(
        advise(
          project,
          const FlutterEnv(flutter: '3.7.12', java: 11),
          sdk('3.7.12', dart: '2.19.6'),
        ),
        contains(startsWith('Starship detected')),
      );
    });

    test('quiet once FLENV_DISABLE_PROMPT is set', () {
      final project = copyFixture('mi_card', sandbox.path);
      host = withEnvironment({
        'STARSHIP_SHELL': 'zsh',
        'FLENV_DISABLE_PROMPT': '1',
      });
      expect(
        advise(
          project,
          const FlutterEnv(flutter: '3.7.12', java: 11),
          sdk('3.7.12', dart: '2.19.6'),
        ),
        isEmpty,
      );
    });
  });
}
