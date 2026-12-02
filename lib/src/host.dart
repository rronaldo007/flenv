import 'dart:io';

import 'package:path/path.dart' as p;

typedef JavaMajorProbe = int? Function(String javaHome);

/// Everything flenv reads from the machine, so tests can replace it.
class Host {
  Host({
    required this.environment,
    required this.homeDir,
    required this.fvmVersionsDir,
    required this.javaMajor,
    this.operatingSystem = 'linux',
  });

  factory Host.real() {
    final environment = Platform.environment;
    final homeDir = environment['HOME'] ?? '';
    return Host(
      environment: environment,
      homeDir: homeDir,
      fvmVersionsDir: p.join(homeDir, 'fvm', 'versions'),
      javaMajor: probeJavaMajor,
      operatingSystem: Platform.operatingSystem,
    );
  }

  final Map<String, String> environment;
  final String homeDir;
  final String fvmVersionsDir;
  final JavaMajorProbe javaMajor;

  /// `linux`, `macos`… as in `Platform.operatingSystem`.
  final String operatingSystem;

  String get gradleUserHome =>
      environment['GRADLE_USER_HOME'] ?? p.join(homeDir, '.gradle');

  String get pubCacheDir =>
      environment['PUB_CACHE'] ?? p.join(homeDir, '.pub-cache');

  String get androidSdkDir =>
      environment['ANDROID_HOME'] ??
      environment['ANDROID_SDK_ROOT'] ??
      (operatingSystem == 'macos'
          ? p.join(homeDir, 'Library', 'Android', 'sdk')
          : p.join(homeDir, 'Android', 'Sdk'));
}

int? probeJavaMajor(String javaHome) {
  final java = p.join(javaHome, 'bin', 'java');
  if (!File(java).existsSync()) return null;
  final result = Process.runSync(java, ['-version']);
  if (result.exitCode != 0) return null;
  return parseJavaMajor('${result.stderr}${result.stdout}');
}

int? parseJavaMajor(String versionOutput) {
  final match = RegExp(r'version "(\d+)(?:\.(\d+))?').firstMatch(versionOutput);
  if (match == null) return null;
  final first = int.parse(match.group(1)!);
  if (first == 1 && match.group(2) != null) return int.parse(match.group(2)!);
  return first;
}
