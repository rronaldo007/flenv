import 'dart:io';

import 'package:args/args.dart';
import 'package:flenv/src/activate.dart';
import 'package:flenv/src/create.dart';
import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/link.dart';
import 'package:flenv/src/safe_write.dart';
import 'package:flenv/src/session.dart';

const usage = '''usage: flenv create [--flutter <version>] [--java <major>] [--project <dir>]

Sets up the project's toolchain environment. Writes flutter-env.yaml when it is
missing (from .fvmrc and the Gradle files), links .flenv/java, and writes
.flenv/bin/activate: run "source .flenv/bin/activate", leave with "deactivate".''';

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('project', abbr: 'p', defaultsTo: '.')
    ..addOption('flutter')
    ..addOption('java')
    ..addFlag('help', abbr: 'h', negatable: false);
  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (e) {
    _fail('${e.message}\n\n$usage', 64);
    return;
  }
  if (options.flag('help')) {
    stdout.writeln(usage);
    return;
  }
  if (options.rest.length != 1 || options.rest.single != 'create') {
    _fail(usage, 64);
    return;
  }
  final javaOption = options.option('java');
  final java = javaOption == null ? null : int.tryParse(javaOption);
  if (javaOption != null && java == null) {
    _fail('--java must be a major version, e.g. --java 11', 64);
    return;
  }
  try {
    await _create(
      Directory(options.option('project')!).absolute.path,
      options.option('flutter'),
      java,
    );
  } on CreateException catch (e) {
    _fail('error: $e', 1);
  } on EnvFileException catch (e) {
    _fail('error: $e', 1);
  } on LinkException catch (e) {
    _fail('error: $e', 1);
  } on UnsafePathException catch (e) {
    _fail('error: $e', 1);
  }
}

Future<void> _create(String projectRoot, String? flutter, int? java) async {
  final result = await createInteractively(
    projectRoot: projectRoot,
    host: Host.real(),
    console: TerminalConsole(),
    installer: AptInstaller(),
    flutter: flutter,
    java: java,
  );
  for (final reason in result.written ?? const <String>[]) {
    stdout.writeln(reason);
  }
  stdout.writeln('java ${result.env.java}: .flenv/java -> ${result.link.jdk}');
  for (final warning in result.warnings) {
    stdout.writeln('warning: $warning');
  }
  for (final recommendation in result.recommendations) {
    stdout.writeln('recommendation: $recommendation');
  }
  if (result.changed.isEmpty) {
    stdout.writeln('already set up, nothing changed');
  } else {
    stdout.writeln('changed: ${result.changed.join(', ')}');
    final toCommit = result.changed.where((f) => !f.startsWith('.flenv/'));
    if (toCommit.isNotEmpty) stdout.writeln('commit: ${toCommit.join(', ')}');
  }
  stdout.writeln('activate: source $activatePath');
}

void _fail(String message, int code) {
  stderr.writeln(message);
  exitCode = code;
}
