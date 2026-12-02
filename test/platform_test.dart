import 'dart:io';

import 'package:flenv/src/brew_installer.dart';
import 'package:flenv/src/host.dart';
import 'package:flenv/src/link.dart';
import 'package:flenv/src/platform.dart';
import 'package:flenv/src/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory sandbox;
  late Map<String, int> majors;

  Host hostFor(String operatingSystem, {String? homeDir}) => Host(
    environment: {},
    homeDir: homeDir ?? p.join(sandbox.path, 'home'),
    fvmVersionsDir: p.join(sandbox.path, 'fvm'),
    javaMajor: (home) => majors[home],
    operatingSystem: operatingSystem,
  );

  /// A Java home: `bin/java` always, `bin/javac` unless [runtimeOnly].
  String javaHome(String home, int major, {bool runtimeOnly = false}) {
    File(p.join(home, 'bin', 'java')).createSync(recursive: true);
    if (!runtimeOnly) {
      File(p.join(home, 'bin', 'javac')).createSync(recursive: true);
    }
    majors[home] = major;
    return home;
  }

  /// `/Library/Java/JavaVirtualMachines/<name>`: the home is Contents/Home.
  String bundle(
    String root,
    String name,
    int major, {
    bool runtimeOnly = false,
  }) => javaHome(
    p.join(root, name, 'Contents', 'Home'),
    major,
    runtimeOnly: runtimeOnly,
  );

  /// A Homebrew keg `<prefix>/opt/openjdk@<major>`: the JDK lives in
  /// libexec, and the keg's own bin holds links to its tools.
  String keg(String prefix, int major) {
    final entry = p.join(prefix, 'opt', 'openjdk@$major');
    final home = javaHome(
      p.join(entry, 'libexec', 'openjdk.jdk', 'Contents', 'Home'),
      major,
    );
    for (final tool in ['java', 'javac']) {
      Link(p.join(entry, 'bin', tool))
          .createSync(p.join(home, 'bin', tool), recursive: true);
    }
    majors[entry] = major;
    return home;
  }

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('flenv_platform_');
    majors = {};
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  group('Linux stays as it was', () {
    test('roots, hint and installer', () {
      final host = hostFor('linux');
      expect(jdkRootsFor(host), same(linuxJdkRoots));
      expect(jdkRootsFor(host), ['/usr/lib/jvm']);
      expect(installHint(17, host), 'sudo apt install openjdk-17-jdk');
      expect(installerFor(host), isA<AptInstaller>());
    });

    test('a host without an operating system is Linux', () {
      final host = Host(
        environment: {},
        homeDir: '/home/ana',
        fvmVersionsDir: '/home/ana/fvm/versions',
        javaMajor: (_) => null,
      );
      expect(jdkRootsFor(host), ['/usr/lib/jvm']);
      expect(installHint(11, host), 'sudo apt install openjdk-11-jdk');
      expect(installerFor(host), isA<AptInstaller>());
    });

    test('other systems keep the Linux answers', () {
      final host = hostFor('windows');
      expect(jdkRootsFor(host), ['/usr/lib/jvm']);
      expect(installerFor(host), isA<AptInstaller>());
    });

    test('a /usr/lib/jvm entry is its own and only home', () {
      final root = p.join(sandbox.path, 'jvm');
      final jdk = javaHome(p.join(root, 'java-17-openjdk-amd64'), 17);
      final jre = javaHome(
        p.join(root, 'java-21-openjdk-amd64'),
        21,
        runtimeOnly: true,
      );
      Link(p.join(root, 'java-1.17.0-openjdk-amd64')).createSync(jdk);

      for (final entry in [
        jdk,
        jre,
        p.join(root, 'java-1.17.0-openjdk-amd64'),
      ]) {
        expect(
          jdkHomeCandidates(entry).where((h) => Directory(h).existsSync()),
          [entry],
        );
      }
      final host = hostFor('linux');
      expect(searchJdk(17, host, [root]).jdk, jdk);
      expect(searchJdk(21, host, [root]).jdk, isNull);
      expect(searchJdk(21, host, [root]).runtimeOnly, jre);
    });
  });

  group('macOS roots', () {
    test('system, user, then Homebrew for Apple silicon and Intel', () {
      final host = hostFor('macos', homeDir: '/Users/ana');
      expect(jdkRootsFor(host), [
        '/Library/Java/JavaVirtualMachines',
        '/Users/ana/Library/Java/JavaVirtualMachines',
        '/opt/homebrew/opt',
        '/usr/local/opt',
      ]);
    });

    test('the system root and the Homebrew prefixes can be moved', () {
      final host = hostFor('macos', homeDir: '/Users/ana');
      expect(jdkRootsFor(host, systemRoot: '/s', brewPrefixes: ['/a', '/b']), [
        '/s',
        '/Users/ana/Library/Java/JavaVirtualMachines',
        '/a/opt',
        '/b/opt',
      ]);
    });

    test('the first root holding the version wins, in that order', () {
      final system = p.join(
        sandbox.path,
        'Library',
        'Java',
        'JavaVirtualMachines',
      );
      final appleSilicon = p.join(sandbox.path, 'opt', 'homebrew');
      final intel = p.join(sandbox.path, 'usr', 'local');
      final host = hostFor('macos');
      final roots = jdkRootsFor(
        host,
        systemRoot: system,
        brewPrefixes: [appleSilicon, intel],
      );

      final fromIntel = keg(intel, 17);
      expect(searchJdk(17, host, roots).jdk, fromIntel);

      final fromAppleSilicon = keg(appleSilicon, 17);
      expect(searchJdk(17, host, roots).jdk, fromAppleSilicon);

      final userRoot = p.join(
        host.homeDir,
        'Library',
        'Java',
        'JavaVirtualMachines',
      );
      final fromUser = bundle(userRoot, 'corretto-17.0.13', 17);
      expect(searchJdk(17, host, roots).jdk, fromUser);

      final fromSystem = bundle(system, 'temurin-17.jdk', 17);
      expect(searchJdk(17, host, roots).jdk, fromSystem);
    });
  });

  group('macOS Java homes', () {
    test('a .jdk bundle is found at Contents/Home', () {
      final root = p.join(sandbox.path, 'JavaVirtualMachines');
      final home = bundle(root, 'temurin-17.jdk', 17);
      bundle(root, 'zulu-21.jdk', 21);

      final search = searchJdk(17, hostFor('macos'), [root]);
      expect(search.jdk, home);
      expect(home, endsWith('temurin-17.jdk/Contents/Home'));
    });

    test('a Homebrew keg is found at its libexec home, not its bin links', () {
      final prefix = p.join(sandbox.path, 'opt', 'homebrew');
      final home = keg(prefix, 17);
      final entry = p.join(prefix, 'opt', 'openjdk@17');
      expect(File(p.join(entry, 'bin', 'javac')).existsSync(), isTrue);
      expect(majors[entry], 17);

      final search = searchJdk(17, hostFor('macos'), [p.join(prefix, 'opt')]);
      expect(search.jdk, home);
      expect(home, endsWith('openjdk@17/libexec/openjdk.jdk/Contents/Home'));
    });

    test('the link Homebrew suggests in the system root is followed', () {
      final prefix = p.join(sandbox.path, 'opt', 'homebrew');
      keg(prefix, 21);
      final system = p.join(sandbox.path, 'JavaVirtualMachines');
      Directory(system).createSync();
      final linked = p.join(system, 'openjdk-21.jdk');
      Link(linked).createSync(
        p.join(prefix, 'opt', 'openjdk@21', 'libexec', 'openjdk.jdk'),
      );
      majors[p.join(linked, 'Contents', 'Home')] = 21;

      final search = searchJdk(21, hostFor('macos'), [system]);
      expect(search.jdk, p.join(linked, 'Contents', 'Home'));
    });

    test('a runtime without javac is refused and named', () {
      final root = p.join(sandbox.path, 'JavaVirtualMachines');
      final jre = bundle(root, 'jre-17.jdk', 17, runtimeOnly: true);
      final host = hostFor('macos');

      final search = searchJdk(17, host, [root]);
      expect(search.jdk, isNull);
      expect(search.runtimeOnly, jre);
      final message = missingJdkMessage(17, search, [root], host);
      expect(message, contains('only a Java 17 runtime is installed ($jre)'));
      expect(message, endsWith('brew install openjdk@17'));
    });

    test('the wrong version in the right place is not taken', () {
      final root = p.join(sandbox.path, 'JavaVirtualMachines');
      bundle(root, 'temurin-21.jdk', 21);
      final search = searchJdk(17, hostFor('macos'), [root]);
      expect(search.jdk, isNull);
      expect(search.runtimeOnly, isNull);
    });
  });

  group('macOS install hints', () {
    test('a JDK with a Homebrew formula', () {
      final host = hostFor('macos');
      for (final major in [11, 17, 21, 25]) {
        expect(installHint(major, host), 'brew install openjdk@$major');
      }
    });

    test('Java 8 has a formula on Intel Macs only', () {
      final hint = installHint(8, hostFor('macos'));
      expect(hint, startsWith('brew install openjdk@8 on an Intel Mac'));
      expect(hint, contains('/Library/Java/JavaVirtualMachines'));
    });

    test('a version without a formula points to a JDK package', () {
      for (final major in [9, 16, 23, 27, 99]) {
        final hint = installHint(major, hostFor('macos'));
        expect(hint, isNot(contains('brew install')));
        expect(hint, contains('Java $major JDK'));
        expect(hint, contains('/Library/Java/JavaVirtualMachines'));
      }
    });

    test('no hint asks for sudo or apt', () {
      for (var major = 6; major <= 30; major++) {
        final hint = installHint(major, hostFor('macos'));
        expect(hint, isNot(contains('sudo')));
        expect(hint, isNot(contains('apt')));
      }
    });

    test('the missing JDK message lists the macOS roots', () {
      final host = hostFor('macos', homeDir: '/Users/ana');
      final message = missingJdkMessage(
        17,
        const JdkSearch(),
        jdkRootsFor(host),
        host,
      );
      expect(
        message,
        'no Java 17 JDK found in /Library/Java/JavaVirtualMachines, '
        '/Users/ana/Library/Java/JavaVirtualMachines, /opt/homebrew/opt, '
        '/usr/local/opt; install it: brew install openjdk@17',
      );
    });
  });

  test('macOS installs through Homebrew', () {
    expect(installerFor(hostFor('macos')), isA<BrewInstaller>());
  });

  group('Android SDK', () {
    test('Android Studio default per system', () {
      expect(
        hostFor('macos', homeDir: '/Users/r').androidSdkDir,
        '/Users/r/Library/Android/sdk',
      );
      expect(
        hostFor('linux', homeDir: '/home/r').androidSdkDir,
        '/home/r/Android/Sdk',
      );
    });

    test('ANDROID_HOME wins on every system', () {
      for (final system in ['linux', 'macos']) {
        final host = Host(
          environment: {'ANDROID_HOME': '/sdk'},
          homeDir: '/home/r',
          fvmVersionsDir: '/fvm',
          javaMajor: (_) => null,
          operatingSystem: system,
        );
        expect(host.androidSdkDir, '/sdk', reason: system);
      }
    });
  });
}
