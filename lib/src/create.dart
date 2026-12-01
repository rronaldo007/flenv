import 'dart:io';

import 'package:path/path.dart' as p;

import 'env_file.dart';
import 'finding.dart';
import 'host.dart';
import 'link.dart';
import 'project_versions.dart';
import 'tables.dart';

class CreateException implements Exception {
  CreateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CreateResult {
  CreateResult({required this.env, required this.link, this.written});

  final FlutterEnv env;
  final LinkResult link;

  /// Why each value was chosen, when flutter-env.yaml was written by this run.
  final List<String>? written;

  List<String> get changed => [
    if (written != null) envFileName,
    ...link.changed,
  ];
}

CreateResult create({
  required String projectRoot,
  required Host host,
  String? flutter,
  int? java,
  List<String> jdkRoots = linuxJdkRoots,
}) {
  if (!File(p.join(projectRoot, 'android', 'gradle.properties')).existsSync()) {
    throw CreateException(
      'android/gradle.properties not found: not a Flutter Android project',
    );
  }
  final envFile = File(p.join(projectRoot, envFileName));
  if (envFile.existsSync()) {
    if (flutter != null || java != null) {
      throw CreateException(
        '$envFileName already exists: edit it instead of passing --flutter or --java',
      );
    }
    final env = FlutterEnv.load(projectRoot);
    return CreateResult(
      env: env,
      link: link(
        projectRoot: projectRoot,
        env: env,
        host: host,
        jdkRoots: jdkRoots,
      ),
    );
  }

  final reasons = <String>[];
  final flutterVersion = flutter ?? _flutterFromFvm(projectRoot, reasons);
  if (flutter != null) reasons.add('flutter $flutter: given');
  final javaVersion = java ?? _javaFromGradle(projectRoot, reasons);
  if (java != null) reasons.add('java $java: given');

  final env = FlutterEnv(flutter: flutterVersion, java: javaVersion);
  envFile.writeAsStringSync('flutter: ${env.flutter}\njava: ${env.java}\n');
  return CreateResult(
    env: env,
    link: link(
      projectRoot: projectRoot,
      env: env,
      host: host,
      jdkRoots: jdkRoots,
    ),
    written: reasons,
  );
}

String _flutterFromFvm(String projectRoot, List<String> reasons) {
  switch (fvmFlutterVersion(projectRoot)) {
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
  throw CreateException(
    'cannot choose a Java version ($why). Pass --java <major>, e.g. --java 17',
  );
}
