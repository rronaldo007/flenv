import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'env_file.dart';
import 'finding.dart';
import 'host.dart';
import 'project_versions.dart';

/// The versions a Flutter SDK refuses (error) or will soon drop (warn), read
/// from that SDK's own `DependencyVersionChecker.kt`. Older SDKs have none.
class FlutterThresholds {
  const FlutterThresholds(this.versions, this.java);

  /// Keyed by `warnGradle`, `errorAGP`, `warnKGP`…
  final Map<String, Version> versions;

  /// Keyed by `warn` and `error`.
  final Map<String, int> java;
}

const _checkerPath =
    'packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt';
final _toolThreshold = RegExp(
  r'val (warn|error)(Gradle|AGP|KGP)Version: \w+ = \w+\((\d+), (\d+), (\d+)\)',
);
final _javaThreshold = RegExp(
  r'val (warn|error)JavaVersion: JavaVersion = JavaVersion\.VERSION_(\d+)',
);

FlutterThresholds? readThresholds(String flutterSdk) {
  final file = File(p.join(flutterSdk, _checkerPath));
  if (!file.existsSync()) return null;
  final content = file.readAsStringSync();
  return FlutterThresholds(
    {
      for (final m in _toolThreshold.allMatches(content))
        '${m.group(1)}${m.group(2)}': Version(
          int.parse(m.group(3)!),
          int.parse(m.group(4)!),
          int.parse(m.group(5)!),
        ),
    },
    {
      for (final m in _javaThreshold.allMatches(content))
        m.group(1)!: int.parse(m.group(2)!),
    },
  );
}

final _bundledKotlin = RegExp(r'kotlin-gradle-plugin:(\d+\.\d+\.\d+)"');

/// Flutter's own Gradle plugin depends on a Kotlin Gradle plugin, and Gradle
/// keeps the highest version on the classpath: a project declaring 2.4.0
/// builds with Flutter 3.50's 2.4.10.
Finding<Version> _effectiveKotlin(String projectRoot, String flutterSdk) {
  final declared = kotlinPluginVersion(projectRoot);
  if (declared is! Known<Version>) return declared;
  final script = File(
    p.join(
      flutterSdk,
      'packages',
      'flutter_tools',
      'gradle',
      'build.gradle.kts',
    ),
  );
  final bundled = script.existsSync()
      ? _bundledKotlin.firstMatch(script.readAsStringSync())?.group(1)
      : null;
  if (bundled == null) return declared;
  final raised = Version.parse(bundled);
  if (raised <= declared.value) return declared;
  return Known(
    raised,
    origin:
        '${declared.origin} (it declares ${declared.value}, raised to $raised '
        'by Flutter\'s own Gradle plugin)',
  );
}

/// Advice that prevents the next build failure, always measured against the
/// Flutter version the project declares, never the machine's global one.
List<String> recommendations({
  required String projectRoot,
  required FlutterEnv env,
  required Host host,
  required String flutterSdk,
}) {
  final advice = <String>[];
  final flutter = 'Flutter ${env.flutter}';

  final thresholds = readThresholds(flutterSdk);
  if (thresholds != null) {
    for (final (key, name, finding) in [
      ('Gradle', 'Gradle', gradleWrapperVersion(projectRoot)),
      ('AGP', 'Android Gradle Plugin', androidGradlePluginVersion(projectRoot)),
      (
        'KGP',
        'Kotlin Gradle plugin',
        _effectiveKotlin(projectRoot, flutterSdk),
      ),
    ]) {
      if (finding is! Known<Version>) continue;
      final error = thresholds.versions['error$key'];
      final warn = thresholds.versions['warn$key'];
      if (error != null && finding.value < error) {
        advice.add(
          '$flutter refuses $name ${finding.value}: upgrade it to $error or '
          'newer in ${finding.origin}',
        );
      } else if (warn != null && finding.value < warn) {
        advice.add(
          '$flutter will soon drop $name ${finding.value}: upgrade it to '
          '$warn or newer in ${finding.origin}',
        );
      }
    }
    final errorJava = thresholds.java['error'];
    if (errorJava != null && env.java < errorJava) {
      advice.add(
        '$flutter refuses Java ${env.java}: set java: $errorJava in '
        '$envFileName',
      );
    }
  }

  switch ((
    pubspecSdkConstraint(projectRoot),
    bundledDartVersion(env.flutter, host),
  )) {
    case (Known(value: final constraint), Known(value: final dart))
        when !constraint.allows(dart):
      advice.add(
        'pubspec.yaml asks for Dart $constraint, but $flutter ships Dart '
        '$dart: change environment.sdk, or declare a Flutter whose Dart fits',
      );
    default:
  }

  if (compileTargetJava(projectRoot) case Known(:final value, :final origin)
      when value > env.java) {
    advice.add(
      '$origin compiles to Java $value, but $envFileName uses Java '
      '${env.java}: set java: $value',
    );
  }

  if (host.environment.containsKey('STARSHIP_SHELL') &&
      !host.environment.containsKey('FLENV_DISABLE_PROMPT')) {
    advice.add(
      'Starship detected: show (flenv) inside its bar and set '
      'FLENV_DISABLE_PROMPT=1, see "With Starship" in the README',
    );
  }
  return advice;
}
