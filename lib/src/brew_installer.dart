import 'dart:io';

import 'session.dart';

const brewPrefixes = ['/opt/homebrew', '/usr/local'];

/// Majors with an `openjdk@<major>` formula in Homebrew (formulae.brew.sh,
/// 2026-12-02). The plain `openjdk` formula is left out: its major moves.
const brewJdkMajors = {11, 17, 21, 25};

/// `openjdk@8` declares `depends_on arch: :x86_64` on macOS.
const intelOnlyBrewJdkMajors = {8};

String brewFormula(int major) => 'openjdk@$major';

/// Runs Homebrew through its absolute paths, never through `PATH`, and never
/// with sudo.
class BrewInstaller implements PackageInstaller {
  BrewInstaller({
    this.appleSiliconBrew = '/opt/homebrew/bin/brew',
    this.intelBrew = '/usr/local/bin/brew',
  });

  final String appleSiliconBrew;
  final String intelBrew;

  String? get brew {
    for (final path in [appleSiliconBrew, intelBrew]) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  @override
  List<String>? commandForJdk(int major) {
    final brew = this.brew;
    if (brew == null) return null;
    final available =
        brewJdkMajors.contains(major) ||
        (brew == intelBrew && intelOnlyBrewJdkMajors.contains(major));
    if (!available) return null;
    return [brew, 'install', brewFormula(major)];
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
