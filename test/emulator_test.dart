import 'dart:io';

import 'package:flenv/src/check.dart';
import 'package:flenv/src/emulator.dart';
import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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

class FakeRunner {
  FakeRunner({this.exitCodes = const {}, this.onRun, this.missing = const {}});

  final Map<String, int> exitCodes;
  final Set<String> missing;
  final void Function(String tool)? onRun;
  final runs = <List<String>>[];
  final inputs = <String?>[];

  Future<int> run(List<String> command, {String? input}) async {
    final tool = p.basename(command.first);
    if (missing.contains(tool)) {
      throw ProcessException(command.first, command.sublist(1), 'not found');
    }
    runs.add(command);
    inputs.add(input);
    final code = exitCodes[tool] ?? 0;
    if (code == 0) onRun?.call(tool);
    return code;
  }
}

const image = 'system-images;android-29;google_apis;x86_64';

const yaml =
    'flutter: 3.7.12\n'
    'java: 11\n'
    'emulator:\n'
    '  name: mi_card_api_29\n'
    '  image: "$image"\n'
    '  device: pixel_3a\n';

void main() {
  late Directory sandbox;
  late String sdk;
  late String home;
  late Host host;

  final env = FlutterEnv.parse(yaml);
  final withoutDevice = FlutterEnv.parse(
    yaml.replaceAll('  device: pixel_3a\n', ''),
  );

  Host hostWith(Map<String, String> environment) => Host(
    environment: {'ANDROID_HOME': sdk, ...environment},
    homeDir: home,
    fvmVersionsDir: p.join(sandbox.path, 'fvm'),
    javaMajor: (_) => null,
  );

  String sdkmanager() =>
      p.join(sdk, 'cmdline-tools', 'latest', 'bin', 'sdkmanager');
  String avdmanager() =>
      p.join(sdk, 'cmdline-tools', 'latest', 'bin', 'avdmanager');
  String defaultAvdHome() => p.join(home, '.android', 'avd');

  void installTools() {
    for (final tool in [sdkmanager(), avdmanager()]) {
      File(tool).createSync(recursive: true);
    }
  }

  String imageDir() =>
      p.join(sdk, 'system-images', 'android-29', 'google_apis', 'x86_64');

  void installImage() =>
      File(p.join(imageDir(), 'package.xml')).createSync(recursive: true);

  void createAvd([String? avdHome]) {
    final dir = avdHome ?? defaultAvdHome();
    File(p.join(dir, 'mi_card_api_29.ini')).createSync(recursive: true);
    Directory(p.join(dir, 'mi_card_api_29.avd')).createSync(recursive: true);
  }

  String sdkmanagerShown() => '${sdkmanager()} "$image"';
  String avdmanagerShown() =>
      '${avdmanager()} create avd -n mi_card_api_29 -k "$image" -d pixel_3a';

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_emulator_');
    sdk = p.join(sandbox.path, 'sdk');
    home = p.join(sandbox.path, 'home');
    host = hostWith({});
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  List<CheckLine> lines([FlutterEnv? declared]) =>
      emulatorLines(sandbox.path, declared ?? env, host);

  CheckLine line(String layer, [FlutterEnv? declared]) =>
      lines(declared).singleWhere((l) => l.layer == layer);

  group('flenv check', () {
    test('says nothing when no emulator is declared', () {
      installTools();
      expect(lines(FlutterEnv.parse('flutter: 3.7.12\njava: 11\n')), isEmpty);
    });

    test('warns when the command-line tools are missing, with the fix', () {
      final tools = line('sdktools');
      expect(tools.status, Status.warn);
      expect(tools.detail, contains(p.join(sdk, 'cmdline-tools', 'latest')));
      expect(tools.fix, contains('Android SDK Command-line Tools'));
      expect(lines().first.layer, 'sdktools');
    });

    test('warns when the system image is missing, with sdkmanager', () {
      installTools();
      final missing = line('image');
      expect(missing.status, Status.warn);
      expect(missing.detail, contains(image));
      expect(missing.fix, sdkmanagerShown());
      expect(lines().map((l) => l.layer), ['image', 'avd']);
    });

    test('an image folder without package.xml is not installed', () {
      installTools();
      File(p.join(imageDir(), 'system.img')).createSync(recursive: true);
      expect(line('image').status, Status.warn);
    });

    test('source.properties alone counts, as for the legacy SDK loader', () {
      installTools();
      File(p.join(imageDir(), 'source.properties')).createSync(recursive: true);
      expect(line('image').status, Status.ok);
    });

    test('warns when the AVD is missing, with avdmanager', () {
      installTools();
      installImage();
      expect(line('image').status, Status.ok);
      final missing = line('avd');
      expect(missing.status, Status.warn);
      expect(missing.detail, contains(defaultAvdHome()));
      expect(missing.fix, avdmanagerShown());
    });

    test('without a device, the avdmanager command has no -d', () {
      installTools();
      expect(
        line('avd', withoutDevice).fix,
        '${avdmanager()} create avd -n mi_card_api_29 -k "$image"',
      );
    });

    test('an .ini without its .avd folder is not an AVD', () {
      installTools();
      installImage();
      File(p.join(defaultAvdHome(), 'mi_card_api_29.ini'))
          .createSync(recursive: true);
      expect(line('avd').status, Status.warn);
    });

    test('all ok when the image and the AVD are there', () {
      installTools();
      installImage();
      createAvd();
      final report = lines();
      expect(report.map((l) => (l.layer, l.status)), [
        ('image', Status.ok),
        ('avd', Status.ok),
      ]);
      expect(report.last.detail, contains(defaultAvdHome()));
    });

    test('no tools line when nothing needs them', () {
      installImage();
      createAvd();
      expect(lines().map((l) => l.layer), ['image', 'avd']);
    });

    test('quotes an SDK path that holds a space', () {
      sdk = p.join(sandbox.path, 'my sdk');
      host = hostWith({});
      installTools();
      expect(line('image').fix, '"${sdkmanager()}" "$image"');
    });

    test('finds the AVD in ANDROID_AVD_HOME', () {
      installTools();
      installImage();
      final custom = p.join(sandbox.path, 'avds');
      createAvd(custom);
      host = hostWith({'ANDROID_AVD_HOME': custom});
      expect(line('avd').status, Status.ok);
    });
  });

  group('the AVD home', () {
    test('defaults to ~/.android/avd', () {
      expect(avdHome(hostWith({})), defaultAvdHome());
    });

    test('ANDROID_USER_HOME replaces ~/.android, even before it exists', () {
      final user = p.join(sandbox.path, 'user');
      expect(
        avdHome(hostWith({'ANDROID_USER_HOME': user})),
        p.join(user, 'avd'),
      );
    });

    test('ANDROID_AVD_HOME comes first when it is a directory', () {
      final avds = Directory(p.join(sandbox.path, 'avds'))..createSync();
      final user = p.join(sandbox.path, 'user');
      expect(
        avdHome(
          hostWith({'ANDROID_AVD_HOME': avds.path, 'ANDROID_USER_HOME': user}),
        ),
        avds.path,
      );
    });

    test('ANDROID_AVD_HOME is ignored when it does not exist', () {
      final avds = p.join(sandbox.path, 'avds');
      final user = p.join(sandbox.path, 'user');
      expect(avdHome(hostWith({'ANDROID_AVD_HOME': avds})), defaultAvdHome());
      expect(
        avdHome(
          hostWith({'ANDROID_AVD_HOME': avds, 'ANDROID_USER_HOME': user}),
        ),
        p.join(user, 'avd'),
      );
    });

    test('an empty variable counts as unset', () {
      expect(
        avdHome(hostWith({'ANDROID_AVD_HOME': '', 'ANDROID_USER_HOME': ''})),
        defaultAvdHome(),
      );
    });

    for (final name in ['ANDROID_PREFS_ROOT', 'ANDROID_SDK_HOME']) {
      test('$name holds .android, only when it exists', () {
        final root = p.join(sandbox.path, 'root');
        expect(avdHome(hostWith({name: root})), defaultAvdHome());
        Directory(root).createSync();
        expect(
          avdHome(hostWith({name: root})),
          p.join(root, '.android', 'avd'),
        );
      });
    }

    test('XDG_CONFIG_HOME/.android is used only when it exists', () {
      final xdg = p.join(sandbox.path, 'config');
      expect(avdHome(hostWith({'XDG_CONFIG_HOME': xdg})), defaultAvdHome());
      Directory(p.join(xdg, '.android')).createSync(recursive: true);
      expect(
        avdHome(hostWith({'XDG_CONFIG_HOME': xdg})),
        p.join(xdg, '.android', 'avd'),
      );
    });
  });

  group('flenv create', () {
    Future<void> setUpWith(
      FakeConsole console,
      FakeRunner runner, [
      FlutterEnv? declared,
    ]) => setUpEmulator(
      env: declared ?? env,
      host: host,
      console: console,
      run: runner.run,
    );

    FakeRunner creating() => FakeRunner(
      onRun: (tool) => tool == 'sdkmanager' ? installImage() : createAvd(),
    );

    test('does nothing when no emulator is declared', () async {
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner();
      await setUpWith(
        console,
        runner,
        FlutterEnv.parse('flutter: 3.7.12\njava: 11\n'),
      );
      expect(console.questions, isEmpty);
      expect(console.said, isEmpty);
      expect(runner.runs, isEmpty);
    });

    test('does nothing when the AVD is already there', () async {
      installTools();
      createAvd();
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner();
      await setUpWith(console, runner);
      expect(console.questions, isEmpty);
      expect(console.said, isEmpty);
      expect(runner.runs, isEmpty);
    });

    test('without a terminal, prints the commands and runs nothing', () async {
      installTools();
      final console = FakeConsole(interactive: false);
      final runner = FakeRunner();
      await setUpWith(console, runner);
      expect(console.questions, isEmpty);
      expect(runner.runs, isEmpty);
      expect(console.said, contains('  ${sdkmanagerShown()}'));
      expect(console.said, contains('  ${avdmanagerShown()}'));
      expect(Directory(defaultAvdHome()).existsSync(), isFalse);
    });

    test('without the command-line tools, says how to get them', () async {
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner();
      await setUpWith(console, runner);
      expect(console.questions, isEmpty);
      expect(runner.runs, isEmpty);
      expect(
        console.said.join('\n'),
        contains('Android SDK Command-line Tools'),
      );
      expect(console.said, contains('  ${avdmanagerShown()}'));
    });

    test('answer no: prints the commands, runs nothing', () async {
      installTools();
      final console = FakeConsole(interactive: true, answers: ['n']);
      final runner = FakeRunner();
      await setUpWith(console, runner);
      expect(
        console.questions.single,
        'Create emulator mi_card_api_29 ($image)? [y/N] ',
      );
      expect(runner.runs, isEmpty);
      expect(console.said, contains('  ${sdkmanagerShown()}'));
      expect(console.said, contains('  ${avdmanagerShown()}'));
    });

    test('an empty answer means no', () async {
      installTools();
      final runner = FakeRunner();
      await setUpWith(FakeConsole(interactive: true, answers: ['']), runner);
      expect(runner.runs, isEmpty);
    });

    test('answer yes: installs the image, then creates the AVD', () async {
      installTools();
      final console = FakeConsole(interactive: true, answers: ['yes']);
      final runner = creating();
      await setUpWith(console, runner);
      expect(runner.runs, [
        [sdkmanager(), image],
        [
          avdmanager(),
          'create',
          'avd',
          '-n',
          'mi_card_api_29',
          '-k',
          image,
          '-d',
          'pixel_3a',
        ],
      ]);
      expect(runner.inputs, [null, 'no\n']);
      expect(console.said.last, contains('mi_card_api_29 created'));
    });

    test('answer yes with the image there: only avdmanager runs', () async {
      installTools();
      installImage();
      final runner = creating();
      await setUpWith(
        FakeConsole(interactive: true, answers: ['y']),
        runner,
        withoutDevice,
      );
      expect(runner.runs, [
        [avdmanager(), 'create', 'avd', '-n', 'mi_card_api_29', '-k', image],
      ]);
      expect(runner.inputs, ['no\n']);
    });

    test('sdkmanager fails: stops there, mentions the licenses', () async {
      installTools();
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner(exitCodes: {'sdkmanager': 1});
      await setUpWith(console, runner);
      expect(runner.runs, [
        [sdkmanager(), image],
      ]);
      final said = console.said.join('\n');
      expect(said, contains('"${sdkmanagerShown()}" failed with exit code 1'));
      expect(said, contains('${sdkmanager()} --licenses'));
    });

    test('avdmanager fails: says so with its exit code', () async {
      installTools();
      installImage();
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner(exitCodes: {'avdmanager': 1});
      await setUpWith(console, runner);
      expect(runner.runs, hasLength(1));
      expect(
        console.said.join('\n'),
        contains('"${avdmanagerShown()}" failed with exit code 1'),
      );
    });

    test('a tool that cannot start: says so, no exception', () async {
      installTools();
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner(missing: {'sdkmanager'});
      await setUpWith(console, runner);
      expect(runner.runs, isEmpty);
      expect(console.said.join('\n'), contains('could not start'));
    });

    test('sdkmanager succeeds but the image is still missing', () async {
      installTools();
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner();
      await setUpWith(console, runner);
      expect(runner.runs, hasLength(1));
      expect(console.said.join('\n'), contains('finished, but'));
    });

    test('avdmanager succeeds but the AVD is not where flenv looks', () async {
      installTools();
      installImage();
      final console = FakeConsole(interactive: true, answers: ['y']);
      final runner = FakeRunner();
      await setUpWith(console, runner);
      expect(runner.runs, hasLength(1));
      final said = console.said.join('\n');
      expect(said, contains('finished, but'));
      expect(said, contains(defaultAvdHome()));
    });

    test('creates the AVD where ANDROID_USER_HOME says', () async {
      installTools();
      installImage();
      final user = p.join(sandbox.path, 'user');
      host = hostWith({'ANDROID_USER_HOME': user});
      final runner = FakeRunner(onRun: (_) => createAvd(p.join(user, 'avd')));
      final console = FakeConsole(interactive: true, answers: ['y']);
      await setUpWith(console, runner);
      expect(console.said.last, contains('mi_card_api_29 created'));
      expect(console.said.last, contains(p.join(user, 'avd')));
    });
  });

  group('runTool', () {
    test('feeds the input on stdin', () async {
      const command = ['/bin/sh', '-c', 'read answer; test "\$answer" = no'];
      expect(await runTool(command, input: 'no\n'), 0);
      expect(await runTool(command, input: 'yes\n'), 1);
    });

    test('a tool that exits without reading its input', () async {
      expect(await runTool(['/bin/true'], input: 'no\n' * 100000), 0);
    });

    test('returns the exit code', () async {
      expect(await runTool(['/bin/sh', '-c', 'exit 3']), 3);
    });

    test('a missing tool throws ProcessException', () async {
      await expectLater(
        runTool([p.join(sandbox.path, 'missing', 'sdkmanager')]),
        throwsA(isA<ProcessException>()),
      );
    });
  });
}
