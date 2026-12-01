import 'dart:io';

import 'package:flenv/src/finding.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/project_versions.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

import 'support/fixture.dart' as support;

const wrapper = 'android/gradle/wrapper/gradle-wrapper.properties';
const notInstalled =
    'is not installed by fvm, or its Dart SDK was never downloaded';

Directory tempDir() {
  final dir = Directory.systemTemp.createTempSync('flenv_versions_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

String copyFixture() => support.copyFixture('mi_card', tempDir().path);

File projectFile(String root, String relative) =>
    File(p.joinAll([root, ...relative.split('/')]));

File writeFile(String root, String relative, String content) {
  final file = projectFile(root, relative);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
  return file;
}

String fakeFvmVersions() {
  final versions = p.join(tempDir().path, 'fvm', 'versions');
  writeFile(versions, '3.7.12/bin/cache/dart-sdk/version', '2.19.6\n');
  writeFile(versions, '3.50.0/bin/cache/dart-sdk/version', '3.14.0\n');
  return versions;
}

Host fakeHost(String fvmVersionsDir) => Host(
  environment: const {},
  homeDir: p.dirname(p.dirname(fvmVersionsDir)),
  fvmVersionsDir: fvmVersionsDir,
  javaMajor: (_) => null,
);

Matcher isUnknown(Object reason) =>
    isA<Unknown>().having((f) => f.reason, 'reason', reason);

Matcher isKnown(Object value, String origin) => isA<Known>()
    .having((f) => f.value, 'value', value)
    .having((f) => f.origin, 'origin', origin);

void main() {
  group('unknown', () {
    test('project without android/', () {
      final root = copyFixture();
      Directory(p.join(root, 'android')).deleteSync(recursive: true);
      expect(projectFile(root, 'pubspec.yaml').existsSync(), isTrue);
      expect(Directory(p.join(root, 'android')).existsSync(), isFalse);

      expect(gradleWrapperVersion(root), isUnknown('$wrapper not found'));
      expect(
        androidGradlePluginVersion(root),
        isUnknown(
          'neither android/build.gradle(.kts) nor android/settings.gradle(.kts) was found',
        ),
      );
    });

    test('wrapper without distributionUrl', () {
      final root = copyFixture();
      final file = writeFile(
        root,
        wrapper,
        'distributionBase=GRADLE_USER_HOME\ndistributionPath=wrapper/dists\n',
      );
      expect(file.readAsStringSync(), contains('distributionBase='));
      expect(file.readAsStringSync(), isNot(contains('distributionUrl')));

      expect(
        gradleWrapperVersion(root),
        isUnknown('$wrapper has no distributionUrl'),
      );
    });

    test('wrapper whose distributionUrl is commented out', () {
      final root = copyFixture();
      final file = writeFile(
        root,
        wrapper,
        '#distributionUrl=https\\://services.gradle.org/distributions/'
        'gradle-7.5-all.zip\n',
      );
      final lines = file.readAsLinesSync().where(
        (line) => line.contains('distributionUrl'),
      );
      expect(lines, hasLength(1));
      expect(lines.single, startsWith('#'));

      expect(
        gradleWrapperVersion(root),
        isUnknown('$wrapper has no distributionUrl'),
      );
    });

    test('wrapper on 8.0-rc-1', () {
      final root = copyFixture();
      final file = writeFile(
        root,
        wrapper,
        r'distributionUrl=https\://services.gradle.org/distributions/'
        'gradle-8.0-rc-1-all.zip\n',
      );
      expect(file.readAsStringSync(), contains('gradle-8.0-rc-1-all.zip'));

      expect(gradleWrapperVersion(root), isUnknown(contains('"8.0-rc-1"')));
    });

    test('AGP classpath in a variable', () {
      final root = copyFixture();
      final file = projectFile(root, 'android/build.gradle');
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst(
          "'com.android.tools.build:gradle:7.0.1'",
          r'"com.android.tools.build:gradle:$agpVersion"',
        ),
      );
      expect(
        file.readAsStringSync(),
        contains(r'classpath "com.android.tools.build:gradle:$agpVersion"'),
      );

      expect(
        androidGradlePluginVersion(root),
        isUnknown(contains(r'variable ($agpVersion)')),
      );
    });

    test('AGP plugin version in a variable', () {
      final root = tempDir().path;
      final file = writeFile(
        root,
        'android/settings.gradle',
        'plugins {\n'
            r'    id "com.android.application" version "${agpVersion}" apply false'
            '\n}\n',
      );
      expect(file.readAsStringSync(), contains(r'version "${agpVersion}"'));

      expect(
        androidGradlePluginVersion(root),
        isUnknown(contains(r'variable (${agpVersion})')),
      );
    });

    test('AGP declared twice with different versions', () {
      final root = tempDir().path;
      final file = writeFile(
        root,
        'android/build.gradle',
        "classpath 'com.android.tools.build:gradle:7.0.1'\n"
            "classpath 'com.android.tools.build:gradle:7.2.0'\n",
      );
      expect(file.readAsLinesSync(), hasLength(2));

      expect(
        androidGradlePluginVersion(root),
        isUnknown(contains('7.0.1, 7.2.0')),
      );
    });

    test('AGP declared nowhere', () {
      final root = copyFixture();
      final file = projectFile(root, 'android/build.gradle');
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst(
          "classpath 'com.android.tools.build:gradle:7.0.1'",
          '',
        ),
      );
      expect(file.readAsStringSync(), isNot(contains('tools.build:gradle')));
      expect(
        projectFile(root, 'android/settings.gradle').readAsStringSync(),
        isNot(contains('com.android.application')),
      );

      expect(
        androidGradlePluginVersion(root),
        isUnknown(startsWith('no Android Gradle Plugin version')),
      );
    });

    test('Kotlin DSL whose plugin version comes from a version catalog', () {
      final root = support.copyFixture('template_kts', tempDir().path);
      final settings = writeFile(
        root,
        'android/settings.gradle.kts',
        'plugins {\n'
            '    alias(libs.plugins.android.application) apply false\n'
            '}\n',
      );
      expect(settings.readAsStringSync(), contains('alias(libs.plugins'));

      expect(
        androidGradlePluginVersion(root),
        isUnknown(contains('version catalog')),
      );
    });

    test('Kotlin DSL with the plugin version in a variable', () {
      final root = support.copyFixture('template_kts', tempDir().path);
      writeFile(
        root,
        'android/settings.gradle.kts',
        'plugins {\n'
            '    id("com.android.application") version "\$agpVersion" apply false\n'
            '}\n',
      );

      expect(
        androidGradlePluginVersion(root),
        isUnknown(contains('is a variable')),
      );
    });

    test('pubspec without environment', () {
      final root = copyFixture();
      final file = writeFile(root, 'pubspec.yaml', 'name: mi_card\n');
      expect(file.readAsStringSync(), isNot(contains('environment')));

      expect(
        pubspecSdkConstraint(root),
        isUnknown('pubspec.yaml has no environment section'),
      );
    });

    test('pubspec with an unreadable sdk constraint', () {
      final root = copyFixture();
      final file = writeFile(
        root,
        'pubspec.yaml',
        'name: mi_card\nenvironment:\n  sdk: "two point one"\n',
      );
      expect(file.readAsStringSync(), contains('sdk: "two point one"'));

      expect(pubspecSdkConstraint(root), isUnknown(contains('two point one')));
    });

    test('Flutter missing from the fvm directory', () {
      final versions = fakeFvmVersions();
      expect(Directory(p.join(versions, '3.7.12')).existsSync(), isTrue);
      expect(Directory(p.join(versions, '3.10.0')).existsSync(), isFalse);

      expect(
        bundledDartVersion('3.10.0', fakeHost(versions)),
        isUnknown('Flutter 3.10.0 $notInstalled'),
      );
    });

    test('Flutter installed but its Dart SDK never downloaded', () {
      final versions = fakeFvmVersions();
      writeFile(versions, '3.13.0/bin/flutter', '#!/bin/sh\n');
      expect(
        File(p.join(versions, '3.13.0', 'bin', 'flutter')).existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(versions, '3.13.0', 'bin', 'cache')).existsSync(),
        isFalse,
      );

      expect(
        bundledDartVersion('3.13.0', fakeHost(versions)),
        isUnknown('Flutter 3.13.0 $notInstalled'),
      );
    });

    test('Flutter version escaping the fvm directory', () {
      final versions = fakeFvmVersions();
      final outside = p.join(p.dirname(p.dirname(versions)), 'outside');
      writeFile(outside, 'bin/cache/dart-sdk/version', '9.9.9\n');
      final escaping = p.join('..', '..', 'outside');
      expect(
        File(p.join(versions, escaping, 'bin', 'cache', 'dart-sdk', 'version'))
            .readAsStringSync(),
        '9.9.9\n',
      );

      for (final version in [escaping, outside]) {
        expect(
          bundledDartVersion(version, fakeHost(versions)),
          isUnknown(contains('does not name a directory inside')),
        );
      }
    });

    test('project without .fvmrc nor .fvm/fvm_config.json', () {
      final root = copyFixture();
      projectFile(root, '.fvmrc').deleteSync();
      expect(projectFile(root, '.fvmrc').existsSync(), isFalse);
      expect(projectFile(root, '.fvm/fvm_config.json').existsSync(), isFalse);
      expect(projectFile(root, 'pubspec.yaml').existsSync(), isTrue);

      expect(
        fvmFlutterVersion(root),
        isUnknown('neither .fvmrc nor .fvm/fvm_config.json was found'),
      );
    });

    test('.fvmrc without flutter is not overridden by the legacy file', () {
      final root = copyFixture();
      writeFile(root, '.fvmrc', '{}');
      writeFile(
        root,
        '.fvm/fvm_config.json',
        '{"flutterSdkVersion": "3.7.12"}',
      );
      expect(projectFile(root, '.fvmrc').readAsStringSync(), '{}');
      expect(
        projectFile(root, '.fvm/fvm_config.json').readAsStringSync(),
        contains('"flutterSdkVersion": "3.7.12"'),
      );

      expect(
        fvmFlutterVersion(root),
        isUnknown('.fvmrc has no "flutter" string'),
      );
    });
  });

  group('Kotlin DSL', () {
    test('Flutter 3.50 template: settings.gradle.kts and wrapper', () {
      final root = support.copyFixture('template_kts', tempDir().path);
      expect(
        projectFile(root, 'android/settings.gradle').existsSync(),
        isFalse,
      );

      expect(
        androidGradlePluginVersion(root),
        isKnown(Version(9, 3, 1), 'android/settings.gradle.kts'),
      );
      expect(gradleWrapperVersion(root), isKnown(Version(9, 5, 0), wrapper));
    });

    test('older Kotlin DSL: classpath in build.gradle.kts', () {
      final root = support.copyFixture('template_kts', tempDir().path);
      projectFile(root, 'android/settings.gradle.kts').deleteSync();
      writeFile(
        root,
        'android/build.gradle.kts',
        'buildscript {\n'
            '    dependencies {\n'
            '        classpath("com.android.tools.build:gradle:8.1.0")\n'
            '    }\n'
            '}\n',
      );

      expect(
        androidGradlePluginVersion(root),
        isKnown(Version(8, 1, 0), 'android/build.gradle.kts'),
      );
    });
  });

  group('mi_card fixture', () {
    late String fixture;
    setUp(() => fixture = copyFixture());

    test('Gradle 7.0.2 from gradle-7.0.2-all.zip', () {
      expect(
        projectFile(fixture, wrapper).readAsStringSync(),
        contains(
          r'distributionUrl=https\://services.gradle.org/distributions/'
          'gradle-7.0.2-all.zip',
        ),
      );

      expect(gradleWrapperVersion(fixture), isKnown(Version(7, 0, 2), wrapper));
    });

    test('AGP 7.0.1 from the classpath in android/build.gradle', () {
      expect(
        projectFile(fixture, 'android/build.gradle').readAsStringSync(),
        contains("classpath 'com.android.tools.build:gradle:7.0.1'"),
      );

      expect(
        androidGradlePluginVersion(fixture),
        isKnown(Version(7, 0, 1), 'android/build.gradle'),
      );
    });

    test('sdk constraint accepts 2.19.6 and refuses 3.0.0', () {
      expect(
        projectFile(fixture, 'pubspec.yaml').readAsStringSync(),
        contains('sdk: ">=2.1.0 <3.0.0"'),
      );

      final finding = pubspecSdkConstraint(fixture);
      expect(finding, isKnown(isA<VersionConstraint>(), 'pubspec.yaml'));
      final constraint = (finding as Known<VersionConstraint>).value;
      expect(constraint.allows(Version(2, 19, 6)), isTrue);
      expect(constraint.allows(Version(3, 0, 0)), isFalse);
    });

    test('.fvmrc gives 3.7.12', () {
      expect(
        projectFile(fixture, '.fvmrc').readAsStringSync(),
        contains('"flutter": "3.7.12"'),
      );

      expect(fvmFlutterVersion(fixture), isKnown('3.7.12', '.fvmrc'));
    });
  });

  group('bundled Dart', () {
    test('Flutter 3.7.12 bundles Dart 2.19.6', () {
      final versions = fakeFvmVersions();
      final file = p.join(
        versions,
        '3.7.12',
        'bin',
        'cache',
        'dart-sdk',
        'version',
      );
      expect(File(file).readAsStringSync(), '2.19.6\n');

      expect(
        bundledDartVersion('3.7.12', fakeHost(versions)),
        isKnown(Version(2, 19, 6), file),
      );
    });

    test('Flutter 3.50.0 bundles Dart 3.14.0', () {
      final versions = fakeFvmVersions();
      final file = p.join(
        versions,
        '3.50.0',
        'bin',
        'cache',
        'dart-sdk',
        'version',
      );
      expect(File(file).readAsStringSync(), '3.14.0\n');

      expect(
        bundledDartVersion('3.50.0', fakeHost(versions)),
        isKnown(Version(3, 14, 0), file),
      );
    });
  });

  group('modern synthetic project', () {
    test('AGP 8.1.0 from settings.gradle and Gradle 7.5 as 7.5.0', () {
      final root = tempDir().path;
      final settings = writeFile(
        root,
        'android/settings.gradle',
        'plugins {\n'
            '    id "dev.flutter.flutter-plugin-loader" version "1.0.0"\n'
            '    id "com.android.application" version "8.1.0" apply false\n'
            '    id "org.jetbrains.kotlin.android" version "1.8.22" apply false\n'
            '}\n'
            'include ":app"\n',
      );
      final build = writeFile(
        root,
        'android/build.gradle',
        'allprojects {\n    repositories {\n        google()\n    }\n}\n',
      );
      final properties = writeFile(
        root,
        wrapper,
        r'distributionUrl=https\://services.gradle.org/distributions/'
        'gradle-7.5-all.zip\n',
      );
      expect(
        settings.readAsStringSync(),
        contains('id "com.android.application" version "8.1.0" apply false'),
      );
      expect(build.readAsStringSync(), isNot(contains('classpath')));
      expect(properties.readAsStringSync(), contains('gradle-7.5-all.zip'));

      expect(
        androidGradlePluginVersion(root),
        isKnown(Version(8, 1, 0), 'android/settings.gradle'),
      );
      expect(gradleWrapperVersion(root), isKnown(Version(7, 5, 0), wrapper));
    });

    test('single quotes without apply false, bin distribution', () {
      final root = tempDir().path;
      final settings = writeFile(
        root,
        'android/settings.gradle',
        "plugins {\n    id 'com.android.application' version '8.3.2'\n}\n",
      );
      final properties = writeFile(
        root,
        wrapper,
        r'distributionUrl = https\://services.gradle.org/distributions/'
        'gradle-8.4-bin.zip\n',
      );
      expect(
        settings.readAsStringSync(),
        contains("id 'com.android.application' version '8.3.2'\n"),
      );
      expect(properties.readAsStringSync(), contains('gradle-8.4-bin.zip'));

      expect(
        androidGradlePluginVersion(root),
        isKnown(Version(8, 3, 2), 'android/settings.gradle'),
      );
      expect(gradleWrapperVersion(root), isKnown(Version(8, 4, 0), wrapper));
    });

    test('double-quoted classpath wins over a commented-out one', () {
      final root = tempDir().path;
      final build = writeFile(
        root,
        'android/build.gradle',
        "    // classpath 'com.android.tools.build:gradle:4.1.0'\n"
            '    classpath "com.android.tools.build:gradle:7.4.2"\n',
      );
      expect(build.readAsLinesSync().first.trimLeft(), startsWith('//'));
      expect(
        build.readAsLinesSync().last,
        contains('classpath "com.android.tools.build:gradle:7.4.2"'),
      );

      expect(
        androidGradlePluginVersion(root),
        isKnown(Version(7, 4, 2), 'android/build.gradle'),
      );
    });
  });

  group('legacy fvm config', () {
    test('.fvm/fvm_config.json is read when .fvmrc is absent', () {
      final root = copyFixture();
      projectFile(root, '.fvmrc').deleteSync();
      final legacy = writeFile(
        root,
        '.fvm/fvm_config.json',
        '{\n  "flutterSdkVersion": "3.7.12",\n  "flavors": {}\n}',
      );
      expect(projectFile(root, '.fvmrc').existsSync(), isFalse);
      expect(
        legacy.readAsStringSync(),
        contains('"flutterSdkVersion": "3.7.12"'),
      );

      expect(
        fvmFlutterVersion(root),
        isKnown('3.7.12', '.fvm/fvm_config.json'),
      );
    });
  });
}
