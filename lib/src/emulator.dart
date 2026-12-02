import 'dart:io';

import 'package:path/path.dart' as p;

import 'check.dart';
import 'env_file.dart';
import 'host.dart';
import 'session.dart';

/// Runs [command] and returns its exit code; [input] goes to its stdin.
typedef ToolRunner = Future<int> Function(
  List<String> command, {
  String? input,
});

/// Without [input], the tool talks to the terminal itself (sdkmanager may ask
/// for licenses). With it, stdin is a pipe and the output is forwarded.
Future<int> runTool(List<String> command, {String? input}) async {
  if (input == null) {
    final process = await Process.start(
      command.first,
      command.sublist(1),
      mode: ProcessStartMode.inheritStdio,
    );
    return process.exitCode;
  }
  final process = await Process.start(command.first, command.sublist(1));
  final forwarded = Future.wait([
    process.stdout.forEach(stdout.add),
    process.stderr.forEach(stderr.add),
  ]);
  process.stdin.write(input);
  try {
    await process.stdin.close();
  } on IOException {
    // The tool exited without reading its input.
  }
  await forwarded;
  return process.exitCode;
}

/// Where avdmanager keeps AVDs, in the order of AbstractAndroidLocations in
/// the command-line tools: ANDROID_AVD_HOME when it is a directory, else the
/// avd folder of the Android user home.
String avdHome(Host host) {
  final avds = _variable(host, 'ANDROID_AVD_HOME');
  if (avds != null && Directory(avds).existsSync()) return avds;
  return p.join(_androidUserHome(host), 'avd');
}

String _androidUserHome(Host host) {
  final userHome = _variable(host, 'ANDROID_USER_HOME');
  if (userHome != null) return userHome;
  for (final name in ['ANDROID_PREFS_ROOT', 'ANDROID_SDK_HOME']) {
    final root = _variable(host, name);
    if (root != null && Directory(root).existsSync()) {
      return p.join(root, '.android');
    }
  }
  final config = _variable(host, 'XDG_CONFIG_HOME');
  if (config != null && Directory(p.join(config, '.android')).existsSync()) {
    return p.join(config, '.android');
  }
  return p.join(host.homeDir, '.android');
}

String? _variable(Host host, String name) {
  final value = host.environment[name];
  return value == null || value.isEmpty ? null : value;
}

/// The `emulator` lines of `flenv check`: an emulator is not needed to build,
/// so what is missing is a warning.
List<CheckLine> emulatorLines(String root, FlutterEnv env, Host host) {
  final spec = env.emulator;
  if (spec == null) return const [];
  final sdk = host.androidSdkDir;
  final home = avdHome(host);
  final image = _imageInstalled(sdk, spec);
  final avd = _avdExists(home, spec);
  return [
    if (!_toolsInstalled(sdk) && !(image && avd))
      CheckLine(
        'sdktools',
        Status.warn,
        'sdkmanager and avdmanager are not in ${_bin(sdk)}',
        fix: _toolsFix,
      ),
    image
        ? CheckLine('image', Status.ok, '${spec.image} installed')
        : CheckLine(
            'image',
            Status.warn,
            '${spec.image} is not installed in $sdk',
            fix: _shown(_sdkmanager(sdk, spec)),
          ),
    avd
        ? CheckLine('avd', Status.ok, '${spec.name} in $home')
        : CheckLine(
            'avd',
            Status.warn,
            '${spec.name} is not in $home',
            fix: _shown(_avdmanager(sdk, spec)),
          ),
  ];
}

/// Called by `flenv create` once the project is set up. Asks before creating
/// a missing AVD; never throws, the project is already set up.
Future<void> setUpEmulator({
  required FlutterEnv env,
  required Host host,
  required Console console,
  ToolRunner run = runTool,
}) async {
  final spec = env.emulator;
  if (spec == null) return;
  final sdk = host.androidSdkDir;
  final home = avdHome(host);
  if (_avdExists(home, spec)) return;
  final sdkmanager = _sdkmanager(sdk, spec);
  final avdmanager = _avdmanager(sdk, spec);
  final imageMissing = !_imageInstalled(sdk, spec);

  void tell(String intro) {
    console.say('emulator: $intro');
    if (imageMissing) console.say('  ${_shown(sdkmanager)}');
    console.say('  ${_shown(avdmanager)}');
  }

  if (!_toolsInstalled(sdk)) {
    console.say(
      'emulator: ${spec.name} is missing, and ${_bin(sdk)} has no '
      'sdkmanager or avdmanager',
    );
    tell('$_toolsFix, then run:');
    return;
  }
  if (!console.interactive) {
    tell('${spec.name} is missing, create it with:');
    return;
  }
  final question = 'Create emulator ${spec.name} (${spec.image})? [y/N] ';
  final answer = console.ask(question)?.trim().toLowerCase() ?? '';
  if (answer != 'y' && answer != 'yes') {
    tell('to create ${spec.name} later, run:');
    return;
  }

  Future<bool> step(List<String> command, {String? input, String? hint}) async {
    final shown = _shown(command);
    final int code;
    try {
      code = await run(command, input: input);
    } on ProcessException catch (e) {
      console.say('emulator: "$shown" could not start: ${e.message}');
      return false;
    }
    if (code == 0) return true;
    console.say('emulator: "$shown" failed with exit code $code');
    if (hint != null) console.say('emulator: $hint');
    return false;
  }

  if (imageMissing) {
    final licenses = _shown([sdkmanager.first, '--licenses']);
    final hint =
        'if it stopped on the SDK licenses, run "$licenses", '
        'then flenv create again';
    if (!await step(sdkmanager, hint: hint)) return;
    if (!_imageInstalled(sdk, spec)) {
      console.say(
        'emulator: "${_shown(sdkmanager)}" finished, but ${spec.image} is '
        'still not in $sdk',
      );
      return;
    }
  }
  // avdmanager asks "Do you wish to create a custom hardware profile? [no]"
  // when no device is given.
  if (!await step(avdmanager, input: 'no\n')) return;
  if (!_avdExists(home, spec)) {
    console.say(
      'emulator: "${_shown(avdmanager)}" finished, but ${spec.name} is not '
      'in $home',
    );
    return;
  }
  console.say('emulator: ${spec.name} created in $home');
}

const _toolsFix =
    'install "Android SDK Command-line Tools" from Android Studio\'s '
    'SDK Manager';

String _bin(String sdk) => p.join(sdk, 'cmdline-tools', 'latest', 'bin');

bool _toolsInstalled(String sdk) => [
  'sdkmanager',
  'avdmanager',
].every((tool) => File(p.join(_bin(sdk), tool)).existsSync());

/// The files the SDK tools, avdmanager included, read to list an installed
/// package: package.xml, or source.properties for the legacy loader.
bool _imageInstalled(String sdk, EmulatorSpec spec) {
  final dir = p.joinAll([sdk, ...spec.image.split(';')]);
  return [
    'package.xml',
    'source.properties',
  ].any((marker) => File(p.join(dir, marker)).existsSync());
}

bool _avdExists(String home, EmulatorSpec spec) =>
    File(p.join(home, '${spec.name}.ini')).existsSync() &&
    Directory(p.join(home, '${spec.name}.avd')).existsSync();

List<String> _sdkmanager(String sdk, EmulatorSpec spec) => [
  p.join(_bin(sdk), 'sdkmanager'),
  spec.image,
];

List<String> _avdmanager(String sdk, EmulatorSpec spec) => [
  p.join(_bin(sdk), 'avdmanager'),
  'create',
  'avd',
  '-n',
  spec.name,
  '-k',
  spec.image,
  if (spec.device case final device?) ...['-d', device],
];

final _plainWord = RegExp(r'^[A-Za-z0-9_./=:,+-]+$');
final _specialInDoubleQuotes = RegExp(r'[$`"\\!]');

/// [command] as a line to paste in a shell.
String _shown(List<String> command) => command.map(_quote).join(' ');

String _quote(String word) {
  if (_plainWord.hasMatch(word)) return word;
  if (!_specialInDoubleQuotes.hasMatch(word)) return '"$word"';
  return "'${word.replaceAll("'", r"'\''")}'";
}
