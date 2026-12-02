import 'dart:io';

import 'create.dart';
import 'host.dart';
import 'link.dart';

abstract class Console {
  bool get interactive;
  void say(String line);
  String? ask(String question);
}

class TerminalConsole implements Console {
  @override
  bool get interactive => stdin.hasTerminal && stdout.hasTerminal;

  @override
  void say(String line) => stdout.writeln(line);

  @override
  String? ask(String question) {
    stdout.write(question);
    return stdin.readLineSync();
  }
}

abstract class PackageInstaller {
  /// The command that installs JDK [major] here, or null when it cannot.
  List<String>? commandForJdk(int major);

  Future<int> run(List<String> command);
}

/// Runs apt through absolute paths, never through `PATH`: an activated or
/// tampered `PATH` could put a fake `sudo` first and catch the password.
class AptInstaller implements PackageInstaller {
  AptInstaller({
    this.sudo = '/usr/bin/sudo',
    this.apt = '/usr/bin/apt',
    this.aptCache = '/usr/bin/apt-cache',
  });

  final String sudo;
  final String apt;
  final String aptCache;

  @override
  List<String>? commandForJdk(int major) {
    final package = jdkPackage(major);
    if (![sudo, apt, aptCache].every((tool) => File(tool).existsSync())) {
      return null;
    }
    final ProcessResult policy;
    try {
      policy = Process.runSync(aptCache, ['policy', package]);
    } on ProcessException {
      return null;
    }
    final candidate = RegExp(r'Candidate:\s*(\S+)')
        .firstMatch('${policy.stdout}')
        ?.group(1);
    if (policy.exitCode != 0 || candidate == null || candidate == '(none)') {
      return null;
    }
    return [sudo, apt, 'install', package];
  }

  @override
  Future<int> run(List<String> command) async {
    final process = await Process.start(
      command.first,
      command.sublist(1),
      mode: ProcessStartMode.inheritStdio,
    );
    return process.exitCode;
  }
}

/// [create], asking instead of failing when a terminal is there to answer.
Future<CreateResult> createInteractively({
  required String projectRoot,
  required Host host,
  required Console console,
  required PackageInstaller installer,
  String? flutter,
  int? java,
  List<String> jdkRoots = linuxJdkRoots,
}) async {
  var chosenJava = java;
  for (var round = 0; round < 3; round++) {
    try {
      return create(
        projectRoot: projectRoot,
        host: host,
        flutter: flutter,
        java: chosenJava,
        jdkRoots: jdkRoots,
      );
    } on UndecidedJava catch (e) {
      if (!console.interactive) rethrow;
      console.say('flenv: $e');
      final answer =
          console.ask('Java version to use [${e.suggestion}]: ')?.trim() ?? '';
      final major = answer.isEmpty ? e.suggestion : int.tryParse(answer);
      if (major == null) {
        throw CreateException('"$answer" is not a Java major version');
      }
      chosenJava = major;
    } on MissingJdk catch (e) {
      if (!console.interactive) rethrow;
      final command = installer.commandForJdk(e.major);
      if (command == null) rethrow;
      final shown = command.join(' ');
      console.say('flenv: $e');
      final answer =
          console.ask('Run "$shown" now? [y/N] ')?.trim().toLowerCase() ?? '';
      if (answer != 'y' && answer != 'yes') rethrow;
      final code = await installer.run(command);
      if (code != 0) {
        throw CreateException('"$shown" failed with exit code $code');
      }
      final search = searchJdk(e.major, host, jdkRoots);
      if (search.jdk == null) {
        throw CreateException(
          '"$shown" finished, but '
          '${missingJdkMessage(e.major, search, jdkRoots, host)}',
        );
      }
    }
  }
  throw CreateException('flenv stopped after three answers');
}
