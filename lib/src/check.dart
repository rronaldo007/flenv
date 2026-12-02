import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'create.dart';
import 'emulator.dart';
import 'env_file.dart';
import 'finding.dart';
import 'host.dart';
import 'ide_templates.dart';
import 'java_resolution.dart';
import 'java_resolver.dart';
import 'packages.dart';
import 'platform.dart';
import 'project_versions.dart';
import 'recommendations.dart' as advice;
import 'tables.dart';

enum Status { ok, warn, skip, fail }

class CheckLine {
  const CheckLine(this.layer, this.status, this.detail, {this.fix});

  final String layer;
  final Status status;
  final String detail;

  /// The command or change that clears a failure.
  final String? fix;
}

class CheckReport {
  const CheckReport(this.lines);

  final List<CheckLine> lines;

  bool get passed => lines.every((line) => line.status != Status.fail);
}

/// Read-only: compares flutter-env.yaml with the project and the machine,
/// one line per layer, without writing anything.
CheckReport check({required String projectRoot, required Host host}) {
  final root = p.normalize(p.absolute(projectRoot));
  final FlutterEnv env;
  try {
    env = FlutterEnv.load(root);
  } on EnvFileException catch (e) {
    return CheckReport([
      CheckLine('env', Status.fail, '$e', fix: 'flenv create'),
    ]);
  }

  final String flutterSdk;
  try {
    flutterSdk = flutterSdkDir(env.flutter, host);
  } on CreateException catch (e) {
    return CheckReport([CheckLine('flutter', Status.fail, '$e')]);
  }

  return CheckReport([
    ..._flutter(root, env, host, flutterSdk),
    _dart(root, env, host),
    _java(root, env, host),
    _gradle(root, env, host),
    _window(root, env),
    packagesLine(root, env, host),
    ...emulatorLines(root, env, host),
    ?_ide(root),
    for (final line in advice.recommendations(
      projectRoot: root,
      env: env,
      host: host,
      flutterSdk: flutterSdk,
    ))
      CheckLine('advice', Status.warn, line),
  ]);
}

List<CheckLine> _flutter(
  String root,
  FlutterEnv env,
  Host host,
  String flutterSdk,
) {
  final lines = <CheckLine>[
    if (!Directory(flutterSdk).existsSync())
      CheckLine(
        'flutter',
        Status.fail,
        '${env.flutter} is not installed by fvm',
        fix: 'fvm install ${env.flutter}',
      )
    else if (flutterChannels.contains(env.flutter))
      _channel(env, host)
    else
      CheckLine('flutter', Status.ok, '${env.flutter} installed by fvm'),
  ];
  switch (fvmFlutterVersion(root)) {
    case Known(:final value, :final origin) when value == env.flutter:
      lines.add(CheckLine('fvm', Status.ok, '$origin agrees: $value'));
    case Known(:final value, :final origin)
        when flutterChannels.contains(value):
      final real = installedFlutterVersion(value, host);
      final same = real is Known<String> && real.value == env.flutter;
      lines.add(
        CheckLine(
          'fvm',
          same ? Status.warn : Status.fail,
          same
              ? '$origin says "$value", ${env.flutter} today, but it moves'
              : '$origin says "$value", not ${env.flutter}',
          fix: 'fvm use ${env.flutter}',
        ),
      );
    case Known(:final value, :final origin):
      lines.add(
        CheckLine(
          'fvm',
          Status.fail,
          '$origin says $value, $envFileName says ${env.flutter}: '
              'fvm flutter and the IDE would use $value',
          fix: 'fvm use ${env.flutter}',
        ),
      );
    case Unknown(:final reason):
      lines.add(
        CheckLine(
          'fvm',
          Status.warn,
          '$reason: fvm flutter and the IDE do not know the version',
          fix: 'fvm use ${env.flutter}',
        ),
      );
  }
  return lines;
}

/// A channel moves with each Flutter release, so two machines, or the same
/// one a month later, would not build with the same Flutter.
CheckLine _channel(FlutterEnv env, Host host) {
  final channel = env.flutter;
  return switch (installedFlutterVersion(channel, host)) {
    Known(value: final version) when isVersionName(version) => CheckLine(
      'flutter',
      Status.warn,
      '$envFileName declares the channel "$channel" ($version today), '
          'which moves',
      fix: 'set flutter: $version in $envFileName, then fvm use $version',
    ),
    _ => CheckLine(
      'flutter',
      Status.warn,
      '$envFileName declares the channel "$channel", which moves',
      fix: 'set a fixed Flutter version in $envFileName',
    ),
  };
}

CheckLine _dart(String root, FlutterEnv env, Host host) {
  switch ((pubspecSdkConstraint(root), bundledDartVersion(env.flutter, host))) {
    case (Known(value: final constraint), Known(value: final dart)):
      return constraint.allows(dart)
          ? CheckLine('dart', Status.ok, '$dart satisfies $constraint')
          : CheckLine(
              'dart',
              Status.fail,
              'Flutter ${env.flutter} ships Dart $dart, pubspec.yaml asks '
                  'for $constraint',
              fix: 'change environment.sdk, or flutter in $envFileName',
            );
    case (Unknown(:final reason), _):
      return CheckLine('dart', Status.skip, reason);
    case (_, Unknown(:final reason)):
      return CheckLine('dart', Status.skip, reason);
  }
}

CheckLine _java(String root, FlutterEnv env, Host host) {
  final link = p.join(root, '.flenv', 'java');
  if (FileSystemEntity.typeSync(link, followLinks: false) !=
      FileSystemEntityType.link) {
    return CheckLine(
      'java',
      Status.fail,
      '.flenv/java is missing',
      fix: 'flenv create',
    );
  }
  final target = Link(link).targetSync();
  if (!Directory(target).existsSync()) {
    return CheckLine(
      'java',
      Status.fail,
      '.flenv/java points to $target, which does not exist',
      fix: 'flenv create',
    );
  }
  final major = host.javaMajor(Directory(target).resolveSymbolicLinksSync());
  if (major != env.java) {
    return CheckLine(
      'java',
      Status.fail,
      '.flenv/java is Java ${major ?? 'unknown'}, $envFileName says '
          '${env.java}',
      fix: 'flenv create',
    );
  }
  if (!File(p.join(target, 'bin', 'javac')).existsSync()) {
    return CheckLine(
      'java',
      Status.fail,
      '.flenv/java is a Java ${env.java} runtime without a compiler',
      fix: installHint(env.java, host),
    );
  }
  return CheckLine('java', Status.ok, '${env.java} -> $target');
}

CheckLine _gradle(String root, FlutterEnv env, Host host) {
  final resolution = resolveGradleJava(
    projectRoot: root,
    host: host,
    injection: const UnknownInjection('it depends on how flutter is started'),
  );
  final source = resolution.source;
  if (source == null) {
    return CheckLine(
      'gradle',
      Status.fail,
      'org.gradle.java.home is not set: Gradle\'s Java depends on the IDE',
      fix: 'flenv create',
    );
  }
  final linked = p.join(root, '.flenv', 'java');
  if (source != JavaSource.projectGradleProperties) {
    return CheckLine(
      'gradle',
      Status.fail,
      '${_describe(source, host)} overrides the project: Gradle runs on '
          '${resolution.javaHome ?? resolution.declaredValue}',
      fix: 'remove org.gradle.java.home from ${_describe(source, host)}',
    );
  }
  if (resolution.problem != null || resolution.javaHome != linked) {
    return CheckLine(
      'gradle',
      Status.fail,
      'android/gradle.properties sets org.gradle.java.home='
          '${resolution.declaredValue}'
          '${resolution.problem == null ? '' : ' (${resolution.problem})'}',
      fix: 'flenv create',
    );
  }
  return CheckLine(
    'gradle',
    Status.ok,
    'runs on Java ${resolution.major} from android/gradle.properties '
        '(.flenv/java)',
  );
}

String _describe(JavaSource source, Host host) => switch (source) {
  JavaSource.gradleOpts => 'GRADLE_OPTS',
  JavaSource.javaOpts => 'JAVA_OPTS',
  JavaSource.userGradleProperties => p.join(
    host.gradleUserHome,
    'gradle.properties',
  ),
  JavaSource.projectGradleProperties => 'android/gradle.properties',
  JavaSource.flutterInjected => 'the JDK flutter passes',
  JavaSource.javaHomeVariable => 'JAVA_HOME',
  JavaSource.path => 'the java on PATH',
};

CheckLine _window(String root, FlutterEnv env) {
  switch ((gradleWrapperVersion(root), androidGradlePluginVersion(root))) {
    case (Known(value: final gradle), Known(value: final agp)):
      switch (javaWindow(gradle: gradle, agp: agp)) {
        case Known(value: (final min, final max), :final origin):
          return env.java >= min && env.java <= max
              ? CheckLine('window', Status.ok, 'Java ${env.java}: $origin')
              : CheckLine(
                  'window',
                  Status.fail,
                  'Java ${env.java} is outside $min to $max: $origin',
                  fix:
                      'set java in $envFileName between $min and $max, '
                      'then flenv create',
                );
        case Unknown(:final reason):
          return CheckLine('window', Status.skip, reason);
      }
    case (Unknown(:final reason), _):
      return CheckLine('window', Status.skip, reason);
    case (_, Unknown(:final reason)):
      return CheckLine('window', Status.skip, reason);
  }
}

CheckLine? _ide(String root) {
  final language = dartLanguageVersion(root);
  if (language == null || language >= Version(2, 17, 0)) return null;
  return CheckLine(
    'ide',
    Status.warn,
    'Dart language ${language.major}.${language.minor}: the Flutter plugin '
        'templates stless, stful and stanim write super.key, which needs 2.17',
    fix: 'flenv templates',
  );
}
