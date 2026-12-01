import 'dart:io';

import 'package:flenv/src/host.dart';
import 'package:flenv/src/java_resolution.dart';
import 'package:flenv/src/java_resolver.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

const invalid = 'Java home supplied is invalid';

class Sandbox {
  Sandbox()
    : root = Directory.systemTemp
          .createTempSync('flenv_java_')
          .resolveSymbolicLinksSync() {
    copyFixture('mi_card', root);
    for (final jdk in [jdk11, jdk21]) {
      File(p.join(jdk, 'bin', 'java')).createSync(recursive: true);
    }
    Directory(emptyBin).createSync();
    environment['PATH'] = emptyBin;
  }

  final String root;
  final environment = <String, String>{};
  final probed = <String>[];

  String get project => p.join(root, 'mi_card');
  String get android => p.join(project, 'android');
  String get projectProperties => p.join(android, 'gradle.properties');
  String get homeDir => p.join(root, 'home');
  String get userProperties => p.join(homeDir, '.gradle', 'gradle.properties');
  String get emptyBin => p.join(root, 'empty-bin');
  String get jdk11 => p.join(root, 'jdk11');
  String get jdk21 => p.join(root, 'jdk21');

  late final Host host = Host(
    environment: environment,
    homeDir: homeDir,
    fvmVersionsDir: p.join(root, 'fvm', 'versions'),
    javaMajor: (home) {
      probed.add(home);
      return {jdk11: 11, jdk21: 21}[home];
    },
  );

  JavaResolution resolve([
    FlutterJavaInjection injection = const NoInjection(),
  ]) =>
      resolveGradleJava(projectRoot: project, host: host, injection: injection);

  String write(String path, String content) {
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
    return File(path).readAsStringSync();
  }

  String link(String path, String target) {
    Link(path).createSync(target, recursive: true);
    return Link(path).targetSync();
  }

  void delete() => Directory(root).deleteSync(recursive: true);
}

void main() {
  late Sandbox box;

  setUp(() => box = Sandbox());
  tearDown(() => box.delete());

  group('Gradle would refuse or flenv cannot tell', () {
    test('relative org.gradle.java.home without its link is invalid', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.jvmargs=-Xmx1536M\norg.gradle.java.home=../.flenv/java\n',
      );
      final linkPath = p.join(box.project, '.flenv', 'java');
      expect(written, contains('org.gradle.java.home=../.flenv/java'));
      expect(
        FileSystemEntity.typeSync(linkPath, followLinks: false),
        FileSystemEntityType.notFound,
      );

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.declaredValue, '../.flenv/java');
      expect(result.javaHome, linkPath);
      expect(result.major, isNull);
      expect(result.problem, invalid);
      expect(box.probed, isEmpty);
    });

    test(
      'unknown injection without any property leaves the source unknown',
      () {
        expect(
          File(box.projectProperties).readAsStringSync(),
          isNot(contains('org.gradle.java.home')),
        );
        expect(File(box.userProperties).existsSync(), isFalse);

        final result = box.resolve(
          const UnknownInjection('flutter 3.7.12 not inspected'),
        );

        expect(result.source, isNull);
        expect(result.isKnown, isFalse);
        expect(result.problem, startsWith('unknown: '));
        expect(result.problem, contains('flutter 3.7.12 not inspected'));
        expect(box.probed, isEmpty);
      },
    );

    test('no java on PATH', () {
      expect(Directory(box.emptyBin).listSync(), isEmpty);
      expect(box.environment['PATH'], box.emptyBin);

      final result = box.resolve();

      expect(result.source, JavaSource.path);
      expect(result.javaHome, isNull);
      expect(result.problem, 'no java on PATH');
    });

    test('empty JAVA_HOME is ignored, as gradlew does', () {
      box.environment['JAVA_HOME'] = '';
      expect(box.host.environment['JAVA_HOME'], isEmpty);

      final result = box.resolve();

      expect(result.source, JavaSource.path);
      expect(result.problem, 'no java on PATH');
    });

    test('JAVA_HOME pointing to a missing directory is invalid', () {
      final missing = p.join(box.root, 'missing-jdk');
      box.environment['JAVA_HOME'] = missing;
      expect(Directory(missing).existsSync(), isFalse);

      final result = box.resolve();

      expect(result.source, JavaSource.javaHomeVariable);
      expect(result.declaredValue, missing);
      expect(result.javaHome, missing);
      expect(result.problem, invalid);
      expect(box.probed, isEmpty);
    });

    test('empty org.gradle.java.home does not resolve to android/', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=\n',
      );
      expect(written, 'org.gradle.java.home=\n');
      expect(Directory(box.android).existsSync(), isTrue);

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.declaredValue, '');
      expect(result.javaHome, isNull);
      expect(result.problem, invalid);
      expect(box.probed, isEmpty);
    });

    test('existing directory whose Java version cannot be read', () {
      final notJdk = p.join(box.root, 'not-a-jdk');
      Directory(notJdk).createSync();
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=$notJdk\n',
      );
      expect(written, contains(notJdk));

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.javaHome, notJdk);
      expect(result.major, isNull);
      expect(result.problem, isNotNull);
      expect(box.probed, [notJdk]);
    });

    test('java on PATH outside a bin directory is not guessed', () {
      final shim = File(p.join(box.root, 'shims', 'java'))
        ..createSync(recursive: true);
      box.environment['PATH'] = p.dirname(shim.path);
      expect(shim.existsSync(), isTrue);

      final result = box.resolve();

      expect(result.source, JavaSource.path);
      expect(result.javaHome, isNull);
      expect(result.problem, contains(shim.path));
      expect(box.probed, isEmpty);
    });

    test('GRADLE_OPTS that needs shell expansion is unknown', () {
      box.environment['GRADLE_OPTS'] = r'-Dorg.gradle.java.home=$HOME/jdk';
      box.write(box.projectProperties, 'org.gradle.java.home=${box.jdk11}\n');
      expect(box.host.environment['GRADLE_OPTS'], contains(r'$HOME'));

      final result = box.resolve();

      expect(result.source, isNull);
      expect(result.problem, startsWith('unknown: '));
      expect(box.probed, isEmpty);
    });

    test('GRADLE_OPTS with an unclosed quote is unknown', () {
      box.environment['GRADLE_OPTS'] = '"-Dorg.gradle.java.home=${box.jdk21}';
      expect(box.host.environment['GRADLE_OPTS'], startsWith('"'));

      final result = box.resolve();

      expect(result.source, isNull);
      expect(result.problem, startsWith('unknown: '));
    });
  });

  group('winning source', () {
    test('PATH: first java found, links followed to the real JDK', () {
      final usrBin = p.join(box.root, 'usr', 'bin');
      final target = box.link(
        p.join(usrBin, 'java'),
        p.join(box.jdk21, 'bin', 'java'),
      );
      box.environment['PATH'] = [
        box.emptyBin,
        usrBin,
        p.join(box.jdk11, 'bin'),
      ].join(':');
      expect(target, p.join(box.jdk21, 'bin', 'java'));
      expect(box.environment.containsKey('JAVA_HOME'), isFalse);

      final result = box.resolve();

      expect(result.source, JavaSource.path);
      expect(result.declaredValue, p.join(usrBin, 'java'));
      expect(result.javaHome, box.jdk21);
      expect(result.major, 21);
      expect(result.problem, isNull);
      expect(box.probed, [box.jdk21]);
    });

    test('JAVA_HOME beats PATH', () {
      box.environment['JAVA_HOME'] = box.jdk11;
      box.environment['PATH'] = p.join(box.jdk21, 'bin');
      expect(File(p.join(box.jdk21, 'bin', 'java')).existsSync(), isTrue);

      final result = box.resolve();

      expect(result.source, JavaSource.javaHomeVariable);
      expect(result.javaHome, box.jdk11);
      expect(result.major, 11);
      expect(result.problem, isNull);
    });

    test('relative org.gradle.java.home through the .flenv/java link', () {
      final linkPath = p.join(box.project, '.flenv', 'java');
      final target = box.link(linkPath, box.jdk11);
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=../.flenv/java\n',
      );
      expect(target, box.jdk11);
      expect(written, contains('org.gradle.java.home=../.flenv/java'));

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.declaredValue, '../.flenv/java');
      expect(result.javaHome, linkPath);
      expect(result.major, 11);
      expect(result.problem, isNull);
      expect(box.probed, [box.jdk11]);
    });

    test('absolute org.gradle.java.home in the mi_card properties', () {
      final original = File(box.projectProperties).readAsStringSync();
      final written = box.write(
        box.projectProperties,
        '$original\norg.gradle.java.home=${box.jdk11}\n',
      );
      expect(written, contains('android.useAndroidX=true'));
      expect(written, contains('org.gradle.java.home=${box.jdk11}'));

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.javaHome, box.jdk11);
      expect(result.major, 11);
      expect(result.problem, isNull);
    });

    test('user gradle.properties beats the project one', () {
      expect(box.host.gradleUserHome, p.join(box.homeDir, '.gradle'));
      final user = box.write(
        box.userProperties,
        'org.gradle.java.home=${box.jdk21}\n',
      );
      final project = box.write(
        box.projectProperties,
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(user, contains(box.jdk21));
      expect(project, contains(box.jdk11));

      final result = box.resolve();

      expect(result.source, JavaSource.userGradleProperties);
      expect(result.javaHome, box.jdk21);
      expect(result.major, 21);
    });

    test('GRADLE_USER_HOME moves the user gradle.properties', () {
      final userHome = p.join(box.root, 'gradle-user-home');
      box.environment['GRADLE_USER_HOME'] = userHome;
      expect(box.host.gradleUserHome, userHome);
      box.write(box.userProperties, 'org.gradle.java.home=${box.jdk11}\n');
      final moved = box.write(
        p.join(userHome, 'gradle.properties'),
        'org.gradle.java.home=${box.jdk21}\n',
      );
      expect(moved, contains(box.jdk21));

      final result = box.resolve();

      expect(result.source, JavaSource.userGradleProperties);
      expect(result.major, 21);
    });

    test('GRADLE_OPTS beats JAVA_OPTS', () {
      box.environment['GRADLE_OPTS'] =
          '-Xmx64m "-Dorg.gradle.java.home=${box.jdk21}"';
      box.environment['JAVA_OPTS'] = "-Dorg.gradle.java.home='${box.jdk11}'";
      box.write(box.userProperties, 'org.gradle.java.home=${box.jdk11}\n');
      expect(box.host.environment['GRADLE_OPTS'], contains(box.jdk21));
      expect(box.host.environment['JAVA_OPTS'], contains(box.jdk11));

      final result = box.resolve();

      expect(result.source, JavaSource.gradleOpts);
      expect(result.declaredValue, box.jdk21);
      expect(result.major, 21);
    });

    test('GRADLE_OPTS alone beats both properties files', () {
      box.environment['GRADLE_OPTS'] = '-Dorg.gradle.java.home=${box.jdk21}';
      final user = box.write(
        box.userProperties,
        'org.gradle.java.home=${box.jdk11}\n',
      );
      final project = box.write(
        box.projectProperties,
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(user, contains(box.jdk11));
      expect(project, contains(box.jdk11));
      expect(box.environment.containsKey('JAVA_OPTS'), isFalse);

      final result = box.resolve();

      expect(result.source, JavaSource.gradleOpts);
      expect(result.major, 21);
    });

    test('JAVA_OPTS beats the properties files', () {
      box.environment['JAVA_OPTS'] = "'-Dorg.gradle.java.home=${box.jdk21}'";
      final user = box.write(
        box.userProperties,
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(user, contains(box.jdk11));

      final result = box.resolve();

      expect(result.source, JavaSource.javaOpts);
      expect(result.declaredValue, box.jdk21);
      expect(result.major, 21);
    });

    test('quoted GRADLE_OPTS value keeps its spaces, last -D wins', () {
      final spaced = p.join(box.root, 'my jdk');
      box.link(spaced, box.jdk21);
      box.environment['GRADLE_OPTS'] =
          '-Dorg.gradle.java.home=${box.jdk11} '
          '"-Dorg.gradle.java.home=$spaced"';
      expect(Link(spaced).targetSync(), box.jdk21);

      final result = box.resolve();

      expect(result.source, JavaSource.gradleOpts);
      expect(result.javaHome, spaced);
      expect(result.major, 21);
      expect(box.probed, [box.jdk21]);
    });

    test('unknown injection loses to a project property', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(written, contains(box.jdk11));

      final result = box.resolve(
        const UnknownInjection('flutter 3.7.12 not inspected'),
      );

      expect(result.isKnown, isTrue);
      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.major, 11);
      expect(result.problem, isNull);
    });

    test('Java injected by flutter beats JAVA_HOME', () {
      box.environment['JAVA_HOME'] = box.jdk11;
      expect(
        File(box.projectProperties).readAsStringSync(),
        isNot(contains('org.gradle.java.home')),
      );

      final result = box.resolve(InjectedJavaHome(box.jdk21));

      expect(result.source, JavaSource.flutterInjected);
      expect(result.declaredValue, box.jdk21);
      expect(result.javaHome, box.jdk21);
      expect(result.major, 21);
    });
  });

  group('gradle.properties format', () {
    test('# and ! comment lines are ignored, even after the real line', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=${box.jdk11}\n'
        '# org.gradle.java.home=${box.jdk21}\n'
        '   ! org.gradle.java.home=${box.jdk21}\n'
        '\n',
      );
      expect(written, contains('# org.gradle.java.home=${box.jdk21}'));

      final result = box.resolve();

      expect(result.declaredValue, box.jdk11);
      expect(result.major, 11);
    });

    test('colon separator, blanks around key and value', () {
      final written = box.write(
        box.projectProperties,
        '   org.gradle.java.home :   ${box.jdk11}   \n',
      );
      expect(written, contains(' : '));

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.declaredValue, box.jdk11);
      expect(result.major, 11);
    });

    test('blank separator', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home ${box.jdk11}\n',
      );
      expect(written, isNot(contains('=')));

      final result = box.resolve();

      expect(result.declaredValue, box.jdk11);
      expect(result.major, 11);
    });

    test('last occurrence in a file wins', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=${box.jdk21}\n'
        'org.gradle.jvmargs=-Xmx1536M\n'
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(written, contains(box.jdk21));

      final result = box.resolve();

      expect(result.declaredValue, box.jdk11);
      expect(result.major, 11);
    });

    test('backslash continuation joins lines without leading blanks', () {
      final written = box.write(
        box.projectProperties,
        'org.gradle.java.home=${box.root}/jd\\\n'
        '      k11\n',
      );
      expect(written, endsWith('jd\\\n      k11\n'));

      final result = box.resolve();

      expect(result.declaredValue, box.jdk11);
      expect(result.major, 11);
    });

    test('an even number of trailing backslashes does not continue', () {
      final written = box.write(
        box.projectProperties,
        'some.key=value\\\\\n'
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(written, startsWith('some.key=value\\\\\n'));

      final result = box.resolve();

      expect(result.declaredValue, box.jdk11);
    });

    test('a comment line ending with a backslash does not continue', () {
      final written = box.write(
        box.projectProperties,
        '# note \\\n'
        'org.gradle.java.home=${box.jdk11}\n',
      );
      expect(written, startsWith('# note \\\n'));

      final result = box.resolve();

      expect(result.source, JavaSource.projectGradleProperties);
      expect(result.declaredValue, box.jdk11);
    });
  });
}
