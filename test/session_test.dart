import 'dart:io';

import 'package:flenv/src/create.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

class FakeConsole implements Console {
  FakeConsole({required this.interactive, List<String> answers = const []})
    : _answers = [...answers];

  @override
  final bool interactive;
  final List<String> _answers;
  final questions = <String>[];
  final said = <String>[];

  @override
  void say(String line) => said.add(line);

  @override
  String? ask(String question) {
    questions.add(question);
    return _answers.isEmpty ? null : _answers.removeAt(0);
  }
}

class FakeInstaller implements PackageInstaller {
  FakeInstaller({this.available = true, this.exitCode = 0, this.onRun});

  final bool available;
  final int exitCode;
  final void Function()? onRun;
  final runs = <List<String>>[];

  @override
  List<String>? commandForJdk(int major) =>
      available ? ['sudo', 'apt', 'install', 'openjdk-$major-jdk'] : null;

  @override
  Future<int> run(List<String> command) async {
    runs.add(command);
    onRun?.call();
    return exitCode;
  }
}

void main() {
  late Directory sandbox;
  late String project;
  late String jdkRoot;
  late Host host;

  File envFile() => File(p.join(project, 'flutter-env.yaml'));
  File javac(String jdk) => File(p.join(jdkRoot, jdk, 'bin', 'javac'));

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_session_');
    project = copyFixture('mi_card', sandbox.path);
    jdkRoot = p.join(sandbox.path, 'jvm');
    javac('jdk11').createSync(recursive: true);
    Directory(p.join(jdkRoot, 'jre17', 'bin')).createSync(recursive: true);
    final majors = {p.join(jdkRoot, 'jdk11'): 11, p.join(jdkRoot, 'jre17'): 17};
    host = Host(
      environment: {},
      homeDir: p.join(sandbox.path, 'home'),
      fvmVersionsDir: p.join(sandbox.path, 'fvm'),
      javaMajor: (home) => majors[home],
    );
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  void undecidable() {
    final wrapper = File(
      p.join(
        project,
        'android',
        'gradle',
        'wrapper',
        'gradle-wrapper.properties',
      ),
    );
    wrapper.writeAsStringSync(
      wrapper.readAsStringSync().replaceAll(
        'gradle-7.0.2-all.zip',
        'gradle-10.0-all.zip',
      ),
    );
    expect(wrapper.readAsStringSync(), contains('gradle-10.0-all.zip'));
  }

  Future<CreateResult> run(
    FakeConsole console,
    FakeInstaller installer, {
    int? java,
  }) => createInteractively(
    projectRoot: project,
    host: host,
    console: console,
    installer: installer,
    java: java,
    jdkRoots: [jdkRoot],
  );

  group('without a terminal, nothing is asked', () {
    test('an undecidable Java fails as before', () async {
      undecidable();
      final console = FakeConsole(interactive: false);
      await expectLater(
        run(console, FakeInstaller()),
        throwsA(isA<UndecidedJava>()),
      );
      expect(console.questions, isEmpty);
      expect(envFile().existsSync(), isFalse);
    });

    test('a missing JDK fails, nothing is installed or written', () async {
      final console = FakeConsole(interactive: false);
      final installer = FakeInstaller();
      await expectLater(
        run(console, installer, java: 17),
        throwsA(isA<MissingJdk>()),
      );
      expect(installer.runs, isEmpty);
      expect(envFile().existsSync(), isFalse);
    });
  });

  group('a missing JDK on a terminal', () {
    test('answer no: nothing installed, nothing written', () async {
      final console = FakeConsole(interactive: true, answers: ['n']);
      final installer = FakeInstaller();
      await expectLater(
        run(console, installer, java: 17),
        throwsA(isA<MissingJdk>()),
      );
      expect(
        console.questions.single,
        'Run "sudo apt install openjdk-17-jdk" now? [y/N] ',
      );
      expect(installer.runs, isEmpty);
      expect(envFile().existsSync(), isFalse);
    });

    test('an empty answer means no', () async {
      final installer = FakeInstaller();
      await expectLater(
        run(FakeConsole(interactive: true, answers: ['']), installer, java: 17),
        throwsA(isA<MissingJdk>()),
      );
      expect(installer.runs, isEmpty);
    });

    test(
      'no installable package: no question, the command is printed',
      () async {
        final console = FakeConsole(interactive: true, answers: ['y']);
        Object? error;
        try {
          await run(console, FakeInstaller(available: false), java: 17);
        } on MissingJdk catch (e) {
          error = e;
        }
        expect(error, isA<MissingJdk>());
        expect('$error', contains('sudo apt install openjdk-17-jdk'));
        expect(console.questions, isEmpty);
      },
    );

    test('the install fails: stops with its exit code', () async {
      await expectLater(
        run(
          FakeConsole(interactive: true, answers: ['y']),
          FakeInstaller(exitCode: 100),
          java: 17,
        ),
        throwsA(
          isA<CreateException>().having(
            (e) => e.message,
            'message',
            contains('exit code 100'),
          ),
        ),
      );
      expect(envFile().existsSync(), isFalse);
    });

    test('the install succeeds without a compiler: says so', () async {
      await expectLater(
        run(
          FakeConsole(interactive: true, answers: ['y']),
          FakeInstaller(),
          java: 17,
        ),
        throwsA(
          isA<CreateException>().having(
            (e) => e.message,
            'message',
            contains('finished, but'),
          ),
        ),
      );
      expect(envFile().existsSync(), isFalse);
    });

    test('answer yes: installs, then sets up the project', () async {
      final installer = FakeInstaller(
        onRun: () => javac('jre17').createSync(recursive: true),
      );
      final result = await run(
        FakeConsole(interactive: true, answers: ['y']),
        installer,
        java: 17,
      );

      expect(installer.runs.single, [
        'sudo',
        'apt',
        'install',
        'openjdk-17-jdk',
      ]);
      expect(envFile().readAsStringSync(), 'flutter: 3.7.12\njava: 17\n');
      expect(result.link.jdk, p.join(jdkRoot, 'jre17'));
    });
  });

  group('an undecidable Java on a terminal', () {
    test('a word instead of a number stops', () async {
      undecidable();
      await expectLater(
        run(
          FakeConsole(interactive: true, answers: ['eleven']),
          FakeInstaller(),
        ),
        throwsA(isA<CreateException>()),
      );
      expect(envFile().existsSync(), isFalse);
    });

    test('suggests the compile target and takes it on enter', () async {
      undecidable();
      final appGradle = File(p.join(project, 'android', 'app', 'build.gradle'));
      appGradle.writeAsStringSync(
        '${appGradle.readAsStringSync()}\nandroid {\n  compileOptions {\n'
        '    sourceCompatibility JavaVersion.VERSION_11\n  }\n}\n',
      );
      final console = FakeConsole(interactive: true, answers: ['']);

      final result = await run(console, FakeInstaller());

      expect(console.questions.single, 'Java version to use [11]: ');
      expect(result.written, contains('java 11: given'));
      expect(envFile().readAsStringSync(), 'flutter: 3.7.12\njava: 11\n');
    });

    test('takes a typed version', () async {
      undecidable();
      final installer = FakeInstaller(
        onRun: () => javac('jre17').createSync(recursive: true),
      );
      final console = FakeConsole(interactive: true, answers: ['17', 'y']);

      await run(console, installer);

      expect(console.questions.first, 'Java version to use [17]: ');
      expect(envFile().readAsStringSync(), 'flutter: 3.7.12\njava: 17\n');
    });
  });
}
