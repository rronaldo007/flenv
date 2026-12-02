import 'dart:io';

import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/link.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

void main() {
  late Directory sandbox;
  late String project;
  late String jdkRoot;
  late Host host;
  const env = FlutterEnv(flutter: '3.7.12', java: 11);

  Map<String, int> majors(String root) => {
    p.join(root, 'java-1.11.0-openjdk-amd64'): 11,
    p.join(root, 'java-11-openjdk-amd64'): 11,
    p.join(root, 'java-17-misnamed'): 21,
    p.join(root, 'java-21-openjdk-amd64'): 21,
  };

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_link_');
    project = p.join(sandbox.path, 'mi_card');
    jdkRoot = p.join(sandbox.path, 'jvm');
    Directory(p.join(project, 'android')).createSync(recursive: true);
    File(
      p.join(
        'test',
        'fixtures',
        'mi_card',
        'android',
        'gradle.properties$fixtureSuffix',
      ),
    ).copySync(p.join(project, 'android', 'gradle.properties'));
    for (final name in [
      'java-11-openjdk-amd64',
      'java-17-misnamed',
      'java-21-openjdk-amd64',
    ]) {
      File(p.join(jdkRoot, name, 'bin', 'javac')).createSync(recursive: true);
    }
    Link(p.join(jdkRoot, 'java-1.11.0-openjdk-amd64'))
        .createSync(p.join(jdkRoot, 'java-11-openjdk-amd64'));
    final known = majors(jdkRoot);
    host = Host(
      environment: {},
      homeDir: p.join(sandbox.path, 'home'),
      fvmVersionsDir: p.join(sandbox.path, 'fvm'),
      javaMajor: (home) => known[home],
    );
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  String properties() =>
      File(p.join(project, 'android', 'gradle.properties')).readAsStringSync();

  test('refuses a project without android/gradle.properties', () {
    File(p.join(project, 'android', 'gradle.properties')).deleteSync();
    expect(
      () =>
          link(projectRoot: project, env: env, host: host, jdkRoots: [jdkRoot]),
      throwsA(isA<LinkException>()),
    );
  });

  test('skips a runtime without javac and says so', () {
    File(p.join(jdkRoot, 'java-17-misnamed', 'bin', 'javac')).deleteSync();
    expect(
      File(p.join(jdkRoot, 'java-21-openjdk-amd64', 'bin', 'javac'))
          .existsSync(),
      isTrue,
    );
    final search = searchJdk(21, host, [jdkRoot]);
    expect(search.jdk, p.join(jdkRoot, 'java-21-openjdk-amd64'));

    File(p.join(jdkRoot, 'java-21-openjdk-amd64', 'bin', 'javac')).deleteSync();
    final none = searchJdk(21, host, [jdkRoot]);
    expect(none.jdk, isNull);
    expect(none.runtimeOnly, p.join(jdkRoot, 'java-17-misnamed'));
    expect(
      missingJdkMessage(21, none, [jdkRoot], host),
      contains('runtime is installed'),
    );
    expect(
      missingJdkMessage(21, none, [jdkRoot], host),
      contains('sudo apt install openjdk-21-jdk'),
    );
  });

  test('refuses when no JDK of the wanted major exists', () {
    expect(
      () => link(
        projectRoot: project,
        env: const FlutterEnv(flutter: '3.7.12', java: 8),
        host: host,
        jdkRoots: [jdkRoot],
      ),
      throwsA(
        isA<LinkException>().having(
          (e) => e.message,
          'message',
          contains('openjdk-8-jdk'),
        ),
      ),
    );
  });

  test('refuses to replace a real .flenv/java directory', () {
    Directory(p.join(project, '.flenv', 'java')).createSync(recursive: true);
    expect(
      () =>
          link(projectRoot: project, env: env, host: host, jdkRoots: [jdkRoot]),
      throwsA(isA<LinkException>()),
    );
  });

  test('picks the JDK by its probed major, not by its name', () {
    final jdk = findJdk(21, host, [jdkRoot]);
    expect(jdk, p.join(jdkRoot, 'java-17-misnamed'));
  });

  test('replaces an absolute java home line instead of adding a second one', () {
    final file = File(p.join(project, 'android', 'gradle.properties'));
    file.writeAsStringSync(
      '${file.readAsStringSync()}org.gradle.java.home=/usr/lib/jvm/java-11-openjdk-amd64\n',
    );
    expect(properties(), contains('org.gradle.java.home=/usr/lib/jvm'));

    link(projectRoot: project, env: env, host: host, jdkRoots: [jdkRoot]);

    final lines = properties()
        .split('\n')
        .where((l) => l.startsWith('org.gradle.java.home'));
    expect(lines, ['org.gradle.java.home=../.flenv/java']);
    expect(properties(), contains('org.gradle.jvmargs=-Xmx1536M'));
  });

  test('links .flenv/java, writes the line and ignores .flenv/', () {
    expect(properties(), isNot(contains('org.gradle.java.home')));

    final result = link(
      projectRoot: project,
      env: env,
      host: host,
      jdkRoots: [jdkRoot],
    );

    final java = Link(p.join(project, '.flenv', 'java'));
    expect(java.targetSync(), result.jdk);
    expect(host.javaMajor(result.jdk), 11);
    expect(properties(), endsWith('org.gradle.java.home=../.flenv/java\n'));
    expect(
      File(p.join(project, '.gitignore')).readAsLinesSync(),
      contains('.flenv/'),
    );
    expect(result.changed, [
      '.flenv/java',
      'android/gradle.properties',
      '.gitignore',
    ]);
  });

  test('changes nothing on a second run', () {
    File(p.join(project, '.gitignore')).writeAsStringSync('build/\n');
    link(projectRoot: project, env: env, host: host, jdkRoots: [jdkRoot]);
    final before = properties();
    final ignoreBefore = File(p.join(project, '.gitignore')).readAsStringSync();
    expect(ignoreBefore, 'build/\n.flenv/\n');

    final second = link(
      projectRoot: project,
      env: env,
      host: host,
      jdkRoots: [jdkRoot],
    );

    expect(second.changed, isEmpty);
    expect(properties(), before);
    expect(
      File(p.join(project, '.gitignore')).readAsStringSync(),
      ignoreBefore,
    );
  });

  test('adds .flenv/ on its own line when .gitignore has no final newline', () {
    File(p.join(project, '.gitignore')).writeAsStringSync('build/');
    link(projectRoot: project, env: env, host: host, jdkRoots: [jdkRoot]);
    expect(
      File(p.join(project, '.gitignore')).readAsStringSync(),
      'build/\n.flenv/\n',
    );
  });

  test('warns when a stronger source sets the java home', () {
    final userProperties =
        File(p.join(host.gradleUserHome, 'gradle.properties'))
          ..createSync(recursive: true)
          ..writeAsStringSync(
            '# org.gradle.java.home=/commented\norg.gradle.java.home=/opt/jdk\n',
          );
    expect(
      userProperties.readAsStringSync(),
      contains('\norg.gradle.java.home=/opt/jdk'),
    );
    final hostWithOpts = Host(
      environment: {'GRADLE_OPTS': '-Dorg.gradle.java.home=/opt/other'},
      homeDir: host.homeDir,
      fvmVersionsDir: host.fvmVersionsDir,
      javaMajor: host.javaMajor,
    );

    final result = link(
      projectRoot: project,
      env: env,
      host: hostWithOpts,
      jdkRoots: [jdkRoot],
    );

    expect(result.warnings, hasLength(2));
    expect(result.warnings.first, startsWith('GRADLE_OPTS'));
  });

  test('a commented java home line is not a warning', () {
    File(p.join(host.gradleUserHome, 'gradle.properties'))
      ..createSync(recursive: true)
      ..writeAsStringSync('# org.gradle.java.home=/commented\n');
    final result = link(
      projectRoot: project,
      env: env,
      host: host,
      jdkRoots: [jdkRoot],
    );
    expect(result.warnings, isEmpty);
  });
}
