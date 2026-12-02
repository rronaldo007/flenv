import 'dart:io';

import 'package:path/path.dart' as p;

import 'activate.dart';
import 'env_file.dart';
import 'finding.dart';
import 'host.dart';
import 'link.dart';
import 'project_versions.dart';
import 'recommendations.dart' as advice;
import 'safe_write.dart';
import 'tables.dart';

class CreateException implements Exception {
  CreateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// flenv cannot deduce the Java version; [suggestion] is the one to offer.
class UndecidedJava extends CreateException {
  UndecidedJava(super.message, {required this.suggestion});

  final int suggestion;
}

/// The wanted Java version has no JDK on this machine.
class MissingJdk extends CreateException {
  MissingJdk(super.message, {required this.major});

  final int major;
}

class CreateResult {
  CreateResult({
    required this.env,
    required this.link,
    required this.activateChanged,
    required this.warnings,
    this.recommendations = const [],
    this.written,
  });

  final FlutterEnv env;
  final LinkResult link;
  final bool activateChanged;
  final List<String> warnings;

  /// Changes that prevent the next build failure, for the declared Flutter.
  final List<String> recommendations;

  /// Why each value was chosen, when flutter-env.yaml was written by this run.
  final List<String>? written;

  List<String> get changed => [
    if (written != null) envFileName,
    ...link.changed,
    if (activateChanged) activatePath,
  ];
}

CreateResult create({
  required String projectRoot,
  required Host host,
  String? flutter,
  int? java,
  List<String> jdkRoots = linuxJdkRoots,
}) {
  final root = p.normalize(p.absolute(projectRoot));
  if (!File(p.join(root, 'android', 'gradle.properties')).existsSync()) {
    throw CreateException(
      'android/gradle.properties not found: not a Flutter Android project',
    );
  }
  for (final target in [envFileName, ...linkTargets, activatePath]) {
    ensureNoLink(root, target);
  }
  if (flutter != null && !isVersionName(flutter)) {
    throw CreateException('--flutter must be a version or a channel name');
  }
  if (java != null && !isJavaMajor(java)) {
    throw CreateException('--java must be a major version between 8 and 99');
  }
  final envFile = File(p.join(root, envFileName));
  final FlutterEnv env;
  List<String>? written;
  final notes = <String>[];
  if (envFile.existsSync()) {
    if (flutter != null || java != null) {
      throw CreateException(
        '$envFileName already exists: edit it instead of passing --flutter or --java',
      );
    }
    env = FlutterEnv.load(root);
  } else {
    final reasons = <String>[];
    final flutterVersion =
        flutter ?? _flutterFromFvm(root, host, reasons, notes);
    if (flutter != null) reasons.add('flutter $flutter: given');
    final javaVersion = java ?? _javaFromGradle(root, reasons);
    if (java != null) reasons.add('java $java: given');
    env = FlutterEnv(flutter: flutterVersion, java: javaVersion);
    written = reasons;
  }

  final flutterSdk = flutterSdkDir(env.flutter, host);
  final search = searchJdk(env.java, host, jdkRoots);
  if (search.jdk == null) {
    throw MissingJdk(
      missingJdkMessage(env.java, search, jdkRoots, host),
      major: env.java,
    );
  }
  if (written != null) {
    envFile.writeAsStringSync('flutter: ${env.flutter}\njava: ${env.java}\n');
  }
  final linked = link(
    projectRoot: root,
    env: env,
    host: host,
    jdkRoots: jdkRoots,
  );
  final activateChanged = writeActivate(
    root,
    activateScript(projectRoot: root, flutterSdk: flutterSdk),
  );
  return CreateResult(
    env: env,
    link: linked,
    activateChanged: activateChanged,
    warnings: [
      ?trackedFlenvWarning(root),
      ...notes,
      ...linked.warnings,
      if (!Directory(flutterSdk).existsSync())
        'Flutter ${env.flutter} is not installed: run "fvm install ${env.flutter}"',
    ],
    recommendations: advice.recommendations(
      projectRoot: root,
      env: env,
      host: host,
      flutterSdk: flutterSdk,
    ),
    written: written,
  );
}

/// The fvm folder of [version], refused when the name leaves the fvm folder.
String flutterSdkDir(String version, Host host) {
  final versions = p.normalize(p.absolute(host.fvmVersionsDir));
  final sdk = p.normalize(p.join(versions, version));
  if (!p.isWithin(versions, sdk)) {
    throw CreateException(
      'flutter "$version" in $envFileName is not a version name',
    );
  }
  return sdk;
}

String _flutterFromFvm(
  String projectRoot,
  Host host,
  List<String> reasons,
  List<String> notes,
) {
  switch (fvmFlutterVersion(projectRoot)) {
    case Known(:final value, :final origin) when !isVersionName(value):
      throw CreateException(
        '$origin: "flutter" is not a version or a channel name',
      );
    case Known(:final value, :final origin)
        when flutterChannels.contains(value):
      switch (installedFlutterVersion(value, host)) {
        case Known(value: final version) when !isVersionName(version):
          throw CreateException(
            'the "$value" SDK reports an unexpected version name',
          );
        case Known(value: final version):
          reasons.add('flutter $version: from $origin ("$value" today)');
          notes.add(
            '$origin says "$value", which moves with each Flutter release; '
            'pin it: fvm use $version',
          );
          return version;
        case Unknown(:final reason):
          throw CreateException(
            '$origin says "$value" but flenv cannot tell which version it is '
            '($reason). Run "fvm install $value", or pass --flutter <version>',
          );
      }
    case Known(:final value, :final origin):
      reasons.add('flutter $value: from $origin');
      return value;
    case Unknown(:final reason):
      throw CreateException(
        'cannot tell the Flutter version ($reason). '
        'Run "fvm use <version>" in the project, or pass --flutter <version>',
      );
  }
}

int _javaFromGradle(String projectRoot, List<String> reasons) {
  final gradle = gradleWrapperVersion(projectRoot);
  final agp = androidGradlePluginVersion(projectRoot);
  final String why;
  switch ((gradle, agp)) {
    case (Known(value: final g), Known(value: final a)):
      switch (javaForProject(gradle: g, agp: a)) {
        case Known(:final value, :final origin):
          reasons.add('java $value: $origin');
          return value;
        case Unknown(:final reason):
          why = reason;
      }
    case (Unknown(:final reason), _):
      why = reason;
    case (_, Unknown(:final reason)):
      why = reason;
  }
  final suggestion = switch (compileTargetJava(projectRoot)) {
    Known(:final value) => value,
    Unknown() => 17,
  };
  throw UndecidedJava(
    'cannot choose a Java version ($why). '
    'Pass --java <major>, e.g. --java $suggestion',
    suggestion: suggestion,
  );
}
