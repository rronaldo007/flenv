import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'host.dart';
import 'java_resolution.dart';

const _javaHomeProperty = 'org.gradle.java.home';
const _invalidJavaHome = 'Java home supplied is invalid';
const _unreadableVersion = 'cannot read the Java version of this home';

JavaResolution resolveGradleJava({
  required String projectRoot,
  required Host host,
  required FlutterJavaInjection injection,
}) {
  final resolver = _Resolver(p.join(projectRoot, 'android'), host);
  return resolver.fromDeclaration() ??
      switch (injection) {
        InjectedJavaHome(:final javaHome) => resolver.fromHome(
          JavaSource.flutterInjected,
          javaHome,
        ),
        UnknownInjection(:final reason) => JavaResolution(
          problem: 'unknown: $reason',
        ),
        NoInjection() => resolver.fromJavaHomeOrPath(),
      };
}

class _Resolver {
  _Resolver(this.androidDir, this.host);

  final String androidDir;
  final Host host;

  JavaResolution? fromDeclaration() =>
      _fromJvmOptions(JavaSource.gradleOpts, 'GRADLE_OPTS') ??
      _fromJvmOptions(JavaSource.javaOpts, 'JAVA_OPTS') ??
      _fromPropertiesFile(
        JavaSource.userGradleProperties,
        p.join(host.gradleUserHome, 'gradle.properties'),
      ) ??
      _fromPropertiesFile(
        JavaSource.projectGradleProperties,
        p.join(androidDir, 'gradle.properties'),
      );

  JavaResolution fromJavaHomeOrPath() {
    final javaHome = host.environment['JAVA_HOME'];
    if (javaHome != null && javaHome.isNotEmpty) {
      return fromHome(JavaSource.javaHomeVariable, javaHome);
    }
    return _fromPath();
  }

  JavaResolution fromHome(JavaSource source, String declared) {
    if (declared.isEmpty) {
      return JavaResolution(
        source: source,
        declaredValue: declared,
        problem: _invalidJavaHome,
      );
    }
    final javaHome = p.normalize(p.absolute(p.join(androidDir, declared)));
    return _probe(source, declared, javaHome);
  }

  JavaResolution _probe(JavaSource source, String declared, String javaHome) {
    final home = Directory(javaHome);
    if (!home.existsSync()) {
      return JavaResolution(
        source: source,
        declaredValue: declared,
        javaHome: javaHome,
        problem: _invalidJavaHome,
      );
    }
    final major = host.javaMajor(home.resolveSymbolicLinksSync());
    return JavaResolution(
      source: source,
      declaredValue: declared,
      javaHome: javaHome,
      major: major,
      problem: major == null ? _unreadableVersion : null,
    );
  }

  JavaResolution? _fromJvmOptions(JavaSource source, String variable) {
    final options = host.environment[variable];
    if (options == null || !options.contains(_javaHomeProperty)) return null;
    final words = _plainShellWords(options);
    if (words == null) {
      return JavaResolution(
        problem: 'unknown: $variable needs a shell to be read',
      );
    }
    String? value;
    for (final word in words) {
      if (word == '-D$_javaHomeProperty') {
        value = '';
      } else if (word.startsWith('-D$_javaHomeProperty=')) {
        value = word.substring('-D$_javaHomeProperty='.length);
      }
    }
    return value == null ? null : fromHome(source, value);
  }

  JavaResolution? _fromPropertiesFile(JavaSource source, String path) {
    final file = File(path);
    if (!file.existsSync()) return null;
    final String content;
    try {
      content = file.readAsStringSync(encoding: latin1);
    } on FileSystemException catch (e) {
      return JavaResolution(
        problem: 'unknown: cannot read $path: ${e.message}',
      );
    }
    final value = _parseProperties(content)[_javaHomeProperty];
    return value == null ? null : fromHome(source, value);
  }

  JavaResolution _fromPath() {
    final entries = host.environment['PATH']?.split(':') ?? const <String>[];
    for (final entry in entries) {
      final java = p.normalize(
        p.absolute(p.join(androidDir, entry.isEmpty ? '.' : entry, 'java')),
      );
      if (!File(java).existsSync()) continue;
      final binary = File(java).resolveSymbolicLinksSync();
      final bin = p.dirname(binary);
      if (p.basename(bin) != 'bin') {
        return JavaResolution(
          source: JavaSource.path,
          declaredValue: java,
          problem: 'java on PATH is not inside a bin directory: $binary',
        );
      }
      return _probe(JavaSource.path, java, p.dirname(bin));
    }
    return const JavaResolution(
      source: JavaSource.path,
      problem: 'no java on PATH',
    );
  }
}

Map<String, String> _parseProperties(String content) {
  final properties = <String, String>{};
  final lines = const LineSplitter().convert(content);
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trimLeft();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) continue;
    while (_endsWithContinuation(line)) {
      final next = ++i < lines.length ? lines[i].trimLeft() : '';
      line = line.substring(0, line.length - 1) + next;
    }
    var separator = line.indexOf(RegExp('[=:]'));
    if (separator < 0) separator = line.indexOf(RegExp(r'\s'));
    if (separator < 0) {
      properties[line.trim()] = '';
    } else {
      properties[line.substring(0, separator).trim()] = line
          .substring(separator + 1)
          .trim();
    }
  }
  return properties;
}

bool _endsWithContinuation(String line) {
  var backslashes = 0;
  for (var i = line.length - 1; i >= 0 && line[i] == r'\'; i--) {
    backslashes++;
  }
  return backslashes.isOdd;
}

List<String>? _plainShellWords(String input) {
  const blanks = ' \t\n';
  const special = r'$`;&|<>()*?[';
  final words = <String>[];
  final word = StringBuffer();
  var inWord = false;
  String? quote;
  for (var i = 0; i < input.length; i++) {
    final char = input[i];
    if (quote == "'") {
      if (char == "'") {
        quote = null;
      } else {
        word.write(char);
      }
    } else if (quote == '"') {
      if (char == '"') {
        quote = null;
      } else if (char == r'$' || char == '`') {
        return null;
      } else if (char == r'\' &&
          i + 1 < input.length &&
          '\$`"\\'.contains(input[i + 1])) {
        word.write(input[++i]);
      } else {
        word.write(char);
      }
    } else if (blanks.contains(char)) {
      if (inWord) words.add(word.toString());
      word.clear();
      inWord = false;
    } else if (special.contains(char) || (char == '#' && !inWord)) {
      return null;
    } else {
      inWord = true;
      if (char == "'" || char == '"') {
        quote = char;
      } else if (char == r'\') {
        if (++i < input.length) word.write(input[i]);
      } else {
        word.write(char);
      }
    }
  }
  if (quote != null) return null;
  if (inWord) words.add(word.toString());
  return words;
}
