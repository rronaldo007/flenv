import 'dart:io';

import 'package:args/args.dart';
import 'package:flenv/src/activate.dart';
import 'package:flenv/src/check.dart';
import 'package:flenv/src/create.dart';
import 'package:flenv/src/emulator.dart';
import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/ide_templates.dart';
import 'package:flenv/src/link.dart';
import 'package:flenv/src/platform.dart';
import 'package:flenv/src/safe_write.dart';
import 'package:flenv/src/session.dart';

const usage = '''usage: flenv create [--flutter <version>] [--java <major>] [--jdk-root <dir>]...
                    [--project <dir>]
       flenv check [--project <dir>]
       flenv templates [--project <dir>]

create     Sets up the project's toolchain environment. Writes flutter-env.yaml
           when it is missing (from .fvmrc and the Gradle files), links
           .flenv/java, and writes .flenv/bin/activate: "source
           .flenv/bin/activate", then "deactivate". When flutter-env.yaml
           declares an emulator that is missing, asks before creating it.
           --jdk-root adds a folder to search for JDKs before the system ones.
check      Read-only report, one line per layer, with the command that fixes
           each failure. Exits with 1 when something fails, so CI can use it.
templates  Prints Android Studio live templates (stless, stful, stanim) that
           compile at the project's Dart language version. Writes nothing.''';

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('project', abbr: 'p', defaultsTo: '.')
    ..addOption('flutter')
    ..addOption('java')
    ..addMultiOption('jdk-root', splitCommas: false)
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
  if (options.rest.length != 1 ||
      !const {'create', 'check', 'templates'}.contains(options.rest.single)) {
    _fail(usage, 64);
    return;
  }
  final projectRoot = Directory(options.option('project')!).absolute.path;
  if (options.rest.single == 'check') {
    _check(projectRoot);
    return;
  }
  if (options.rest.single == 'templates') {
    _templates(projectRoot);
    return;
  }
  final javaOption = options.option('java');
  final java = javaOption == null ? null : int.tryParse(javaOption);
  if (javaOption != null && java == null) {
    _fail('--java must be a major version, e.g. --java 11', 64);
    return;
  }
  try {
    await _create(projectRoot, options.option('flutter'), java, [
      for (final root in options.multiOption('jdk-root'))
        Directory(root).absolute.path,
    ]);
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

Future<void> _create(
  String projectRoot,
  String? flutter,
  int? java,
  List<String> jdkRoots,
) async {
  final host = Host.real();
  final console = TerminalConsole();
  final result = await createInteractively(
    projectRoot: projectRoot,
    host: host,
    console: console,
    installer: installerFor(host),
    flutter: flutter,
    java: java,
    jdkRoots: [...jdkRoots, ...jdkRootsFor(host)],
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
  await setUpEmulator(env: result.env, host: host, console: console);
  stdout.writeln('activate: source $activatePath');
}

void _check(String projectRoot) {
  final report = check(projectRoot: projectRoot, host: Host.real());
  for (final line in report.lines) {
    stdout.writeln(
      '${line.status.name.padRight(5)} ${line.layer.padRight(8)} ${line.detail}',
    );
    if (line.fix != null && line.status != Status.ok) {
      stdout.writeln('${' ' * 15}fix: ${line.fix}');
    }
  }
  if (!report.passed) exitCode = 1;
}

void _templates(String projectRoot) {
  final language = dartLanguageVersion(projectRoot);
  if (language == null) {
    _fail('error: pubspec.yaml has no lower bound in environment.sdk', 1);
    return;
  }
  stdout.write(liveTemplatesXml(language));
}

void _fail(String message, int code) {
  stderr.writeln(message);
  exitCode = code;
}
