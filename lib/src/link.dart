import 'dart:io';

import 'package:path/path.dart' as p;

import 'env_file.dart';
import 'host.dart';
import 'platform.dart';
import 'safe_write.dart';

const javaHomeKey = 'org.gradle.java.home';
const linkedJavaHome = '../.flenv/java';
const linuxJdkRoots = ['/usr/lib/jvm'];

/// Files `link` writes; `.flenv/java` itself is flenv's own link.
const linkTargets = ['android/gradle.properties', '.gitignore', '.flenv'];

class LinkException implements Exception {
  LinkException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LinkResult {
  LinkResult({
    required this.jdk,
    required this.changed,
    required this.warnings,
  });

  final String jdk;
  final List<String> changed;
  final List<String> warnings;
}

LinkResult link({
  required String projectRoot,
  required FlutterEnv env,
  required Host host,
  List<String> jdkRoots = linuxJdkRoots,
}) {
  for (final target in linkTargets) {
    ensureNoLink(projectRoot, target);
  }
  final properties = File(p.join(projectRoot, 'android', 'gradle.properties'));
  if (!properties.existsSync()) {
    throw LinkException(
      'android/gradle.properties not found: not a Flutter Android project',
    );
  }
  final search = searchJdk(env.java, host, jdkRoots);
  final jdk = search.jdk;
  if (jdk == null) {
    throw LinkException(missingJdkMessage(env.java, search, jdkRoots, host));
  }

  final changed = <String>[];
  if (_linkJava(projectRoot, jdk)) changed.add('.flenv/java');
  if (_setJavaHomeLine(properties)) changed.add('android/gradle.properties');
  if (_ignoreFlenv(projectRoot)) changed.add('.gitignore');
  return LinkResult(
    jdk: jdk,
    changed: changed,
    warnings: strongerJavaSources(host),
  );
}

class JdkSearch {
  const JdkSearch({this.jdk, this.runtimeOnly});

  final String? jdk;

  /// A home of the wanted version that can run Java but has no compiler.
  final String? runtimeOnly;
}

String jdkPackage(int major) => 'openjdk-$major-jdk';

String missingJdkMessage(
  int major,
  JdkSearch search,
  List<String> roots,
  Host host,
) {
  final install = installHint(major, host);
  if (search.runtimeOnly != null) {
    return 'only a Java $major runtime is installed (${search.runtimeOnly}), '
        'without a compiler; install the JDK: $install';
  }
  return 'no Java $major JDK found in ${roots.join(', ')}; install it: $install';
}

JdkSearch searchJdk(int major, Host host, List<String> roots) {
  final candidates = <String>[];
  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    final entries = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in [
      ...entries.whereType<Directory>(),
      ...entries.whereType<Link>(),
    ]) {
      candidates.addAll(
        jdkHomeCandidates(entry.path).where((h) => Directory(h).existsSync()),
      );
    }
  }
  String? runtimeOnly;
  for (final home in candidates) {
    if (host.javaMajor(home) != major) continue;
    if (File(p.join(home, 'bin', 'javac')).existsSync()) {
      return JdkSearch(jdk: home);
    }
    runtimeOnly ??= home;
  }
  return JdkSearch(runtimeOnly: runtimeOnly);
}

String? findJdk(int major, Host host, List<String> roots) =>
    searchJdk(major, host, roots).jdk;

List<String> strongerJavaSources(Host host) {
  final warnings = <String>[];
  for (final variable in ['GRADLE_OPTS', 'JAVA_OPTS']) {
    if ((host.environment[variable] ?? '').contains('-D$javaHomeKey')) {
      warnings.add(
        '$variable sets $javaHomeKey and overrides the project line',
      );
    }
  }
  final userProperties = File(p.join(host.gradleUserHome, 'gradle.properties'));
  if (userProperties.existsSync() &&
      userProperties.readAsLinesSync().any(_isJavaHomeLine)) {
    warnings.add(
      '${userProperties.path} sets $javaHomeKey and overrides the project line',
    );
  }
  return warnings;
}

bool _linkJava(String projectRoot, String jdk) {
  final dir = Directory(p.join(projectRoot, '.flenv'))..createSync();
  final java = Link(p.join(dir.path, 'java'));
  final type = FileSystemEntity.typeSync(java.path, followLinks: false);
  if (type == FileSystemEntityType.link) {
    if (java.targetSync() == jdk) return false;
    java.updateSync(jdk);
    return true;
  }
  if (type != FileSystemEntityType.notFound) {
    throw LinkException(
      '${java.path} exists and is not a link; remove it first',
    );
  }
  java.createSync(jdk);
  return true;
}

bool _isJavaHomeLine(String line) {
  final trimmed = line.trimLeft();
  return trimmed.startsWith(javaHomeKey) &&
      RegExp('^${RegExp.escape(javaHomeKey)}\\s*[=:\\s]').hasMatch(trimmed);
}

bool _setJavaHomeLine(File properties) {
  final wanted = '$javaHomeKey=$linkedJavaHome';
  final lines = properties.readAsLinesSync();
  final kept = <String>[];
  var found = false;
  for (final line in lines) {
    if (_isJavaHomeLine(line)) {
      if (!found) kept.add(wanted);
      found = true;
    } else {
      kept.add(line);
    }
  }
  if (!found) {
    while (kept.isNotEmpty && kept.last.trim().isEmpty) {
      kept.removeLast();
    }
    kept.add(wanted);
  }
  if (_sameLines(lines, kept)) return false;
  properties.writeAsStringSync('${kept.join('\n')}\n');
  return true;
}

bool _ignoreFlenv(String projectRoot) {
  final gitignore = File(p.join(projectRoot, '.gitignore'));
  final content = gitignore.existsSync() ? gitignore.readAsStringSync() : '';
  if (content
      .split('\n')
      .any(
        (l) => ['.flenv', '.flenv/', '/.flenv', '/.flenv/'].contains(l.trim()),
      )) {
    return false;
  }
  final prefix = content.isEmpty || content.endsWith('\n') ? '' : '\n';
  gitignore.writeAsStringSync('$prefix.flenv/\n', mode: FileMode.append);
  return true;
}

bool _sameLines(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
