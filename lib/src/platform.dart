import 'package:path/path.dart' as p;

import 'brew_installer.dart';
import 'host.dart';
import 'link.dart';
import 'session.dart';

const macSystemJdkRoot = '/Library/Java/JavaVirtualMachines';

bool _isMacos(Host host) => host.operatingSystem == 'macos';

/// Folders whose entries may be Java homes on this operating system. On
/// macOS: installers, then IDE downloads, then Homebrew kegs.
List<String> jdkRootsFor(
  Host host, {
  String systemRoot = macSystemJdkRoot,
  List<String> brewPrefixes = brewPrefixes,
}) {
  if (!_isMacos(host)) return linuxJdkRoots;
  return [
    systemRoot,
    p.join(host.homeDir, 'Library', 'Java', 'JavaVirtualMachines'),
    for (final prefix in brewPrefixes) p.join(prefix, 'opt'),
  ];
}

/// The Java homes an entry of a JDK root may hold: a macOS bundle's
/// `Contents/Home`, a Homebrew keg's `libexec` home, then the entry itself,
/// which is the only one that exists on Linux. A keg's own `bin` only links
/// to the tools, so its real home comes first. Entries that do not exist are
/// ignored by the caller.
List<String> jdkHomeCandidates(String entry) => [
  p.join(entry, 'Contents', 'Home'),
  p.join(entry, 'libexec', 'openjdk.jdk', 'Contents', 'Home'),
  entry,
];

/// The command a person runs to install JDK [major] on this system.
String installHint(int major, Host host) {
  if (!_isMacos(host)) return 'sudo apt install ${jdkPackage(major)}';
  if (brewJdkMajors.contains(major)) {
    return 'brew install ${brewFormula(major)}';
  }
  final package = 'a Java $major JDK package in $macSystemJdkRoot';
  if (intelOnlyBrewJdkMajors.contains(major)) {
    return 'brew install ${brewFormula(major)} on an Intel Mac, else $package';
  }
  return '$package (Homebrew has no ${brewFormula(major)})';
}

PackageInstaller installerFor(Host host) =>
    _isMacos(host) ? BrewInstaller() : AptInstaller();
