import 'dart:io';

import 'package:args/args.dart';
import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/link.dart';
import 'package:flenv/src/platform.dart';
import 'package:flenv/src/safe_write.dart';
import 'package:path/path.dart' as p;

/// Reads flutter-env.yaml for the GitHub Action and appends
/// `flutter=<version>`, `java=<major>` and `jdk=found|missing` to the file
/// named by GITHUB_OUTPUT. Those values reach other actions' inputs, so only
/// a stable release number and a validated Java major are written.
void main(List<String> arguments) {
  final host = Host.real();
  exitCode = runActionEnv(
    arguments,
    environment: Platform.environment,
    host: host,
    jdkRoots: jdkRootsFor(host),
    errors: stderr,
  );
}

final _stableRelease = RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$');

int runActionEnv(
  List<String> arguments, {
  required Map<String, String> environment,
  required Host host,
  required List<String> jdkRoots,
  required StringSink errors,
}) {
  final parser = ArgParser()..addOption('project', defaultsTo: '.');
  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (e) {
    errors.writeln('flenv action: ${e.message}');
    return 64;
  }
  if (options.rest.isNotEmpty) {
    errors.writeln('flenv action: unexpected ${options.rest.join(' ')}');
    return 64;
  }
  final outputPath = environment['GITHUB_OUTPUT'] ?? '';
  if (outputPath.isEmpty) {
    errors.writeln('flenv action: GITHUB_OUTPUT is not set');
    return 64;
  }

  final root = p.normalize(p.absolute(options.option('project')!));
  final FlutterEnv env;
  try {
    ensureNoLink(root, envFileName);
    env = FlutterEnv.load(root);
  } on UnsafePathException catch (e) {
    errors.writeln('flenv action: $e');
    return 1;
  } on EnvFileException catch (e) {
    errors.writeln('flenv action: $e');
    return 1;
  }
  if (!_stableRelease.hasMatch(env.flutter)) {
    errors.writeln(
      'flenv action: $envFileName must pin a stable Flutter release, '
      'e.g. flutter: 3.7.12 (channels and pre-releases cannot be installed '
      'reproducibly; quote it if YAML reads it as a number)',
    );
    return 1;
  }

  final jdk = searchJdk(env.java, host, jdkRoots).jdk;
  File(outputPath).writeAsStringSync(
    'flutter=${env.flutter}\n'
    'java=${env.java}\n'
    'jdk=${jdk == null ? 'missing' : 'found'}\n',
    mode: FileMode.append,
    flush: true,
  );
  return 0;
}
