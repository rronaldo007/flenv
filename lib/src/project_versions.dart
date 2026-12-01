import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import 'finding.dart';
import 'host.dart';

const _wrapperProperties = 'android/gradle/wrapper/gradle-wrapper.properties';
const _rootBuildGradle = 'android/build.gradle';
const _settingsGradle = 'android/settings.gradle';
const _rootBuildGradleKts = 'android/build.gradle.kts';
const _settingsGradleKts = 'android/settings.gradle.kts';
const _pubspec = 'pubspec.yaml';
const _fvmrc = '.fvmrc';
const _legacyFvmConfig = '.fvm/fvm_config.json';

final _distributionUrlLine = RegExp(r'^\s*distributionUrl\s*[=:\s]\s*(.*)$');
final _propertiesEscape = RegExp(r'\\(u[0-9a-fA-F]{4}|.)');
final _distributionFile = RegExp(r'(?:^|/)gradle-([^/]+)-(?:all|bin)\.zip$');
final _twoNumberVersion = RegExp(r'^\d+\.\d+$');
final _agpClasspath = RegExp(
  r'''classpath\s+(['"])com\.android\.tools\.build:gradle:([^'"]*)\1''',
);
final _agpPluginId = RegExp(
  r'''id\s+(['"])com\.android\.application\1\s+version\s+(['"])([^'"]*)\2''',
);
final _agpClasspathKts = RegExp(
  r'''classpath\(\s*"com\.android\.tools\.build:gradle:([^"]*)"\s*\)''',
);
final _agpPluginIdKts = RegExp(
  r'''id\(\s*"com\.android\.application"\s*\)\s+version\s+"([^"]*)"''',
);
final _versionCatalog = RegExp(r'alias\(\s*libs\.plugins\.');

Finding<Version> gradleWrapperVersion(String projectRoot) {
  switch (_readProjectFile(projectRoot, _wrapperProperties)) {
    case Unknown(:final reason):
      return Unknown(reason);
    case Known(:final value):
      final url = _propertyValue(value, _distributionUrlLine);
      if (url == null) {
        return Unknown('$_wrapperProperties has no distributionUrl');
      }
      final match = _distributionFile.firstMatch(url);
      if (match == null) {
        return Unknown(
          'distributionUrl "$url" does not name a gradle-<version>-(all|bin).zip',
        );
      }
      final raw = match.group(1)!;
      final normalized = _twoNumberVersion.hasMatch(raw) ? '$raw.0' : raw;
      try {
        return Known(Version.parse(normalized), origin: _wrapperProperties);
      } on FormatException {
        return Unknown(
          'Gradle version "$raw" in $_wrapperProperties is not a semantic version',
        );
      }
  }
}

Finding<Version> androidGradlePluginVersion(String projectRoot) {
  final scripts = [
    (_rootBuildGradle, _agpClasspath, 2),
    (_settingsGradle, _agpPluginId, 3),
    (_rootBuildGradleKts, _agpClasspathKts, 1),
    (_settingsGradleKts, _agpPluginIdKts, 1),
  ].where((script) => _projectFile(projectRoot, script.$1).existsSync());
  if (scripts.isEmpty) {
    return const Unknown(
      'neither android/build.gradle(.kts) nor android/settings.gradle(.kts) was found',
    );
  }

  var usesCatalog = false;
  for (final (relative, pattern, group) in scripts) {
    final String content;
    switch (_readProjectFile(projectRoot, relative)) {
      case Unknown(:final reason):
        return Unknown(reason);
      case Known(:final value):
        content = value;
    }
    final lines = _uncommentedLines(content).toList();
    usesCatalog |= lines.any(_versionCatalog.hasMatch);
    final declared = lines
        .expand((line) => pattern.allMatches(line))
        .map((match) => match.group(group)!)
        .toSet();
    if (declared.isEmpty) continue;
    if (declared.length > 1) {
      return Unknown(
        '$relative declares several Android Gradle Plugin versions: '
        '${declared.join(', ')}',
      );
    }
    final raw = declared.single;
    if (raw.contains(r'$')) {
      return Unknown(
        'Android Gradle Plugin version in $relative is a variable ($raw)',
      );
    }
    try {
      return Known(Version.parse(raw), origin: relative);
    } on FormatException {
      return Unknown(
        'Android Gradle Plugin version "$raw" in $relative is not a semantic version',
      );
    }
  }
  if (usesCatalog) {
    return const Unknown(
      'the Android Gradle Plugin version comes from a version catalog '
      '(gradle/libs.versions.toml), not supported yet',
    );
  }
  return const Unknown(
    'no Android Gradle Plugin version in the build or settings scripts of android/',
  );
}

Finding<VersionConstraint> pubspecSdkConstraint(String projectRoot) {
  switch (_readProjectFile(projectRoot, _pubspec)) {
    case Unknown(:final reason):
      return Unknown(reason);
    case Known(:final value):
      final Object? document;
      try {
        document = loadYaml(value);
      } on YamlException catch (e) {
        return Unknown('$_pubspec is not valid YAML: ${e.message}');
      }
      final environment = document is YamlMap ? document['environment'] : null;
      if (environment is! YamlMap) {
        return const Unknown('$_pubspec has no environment section');
      }
      final sdk = environment['sdk'];
      if (sdk is! String) {
        return const Unknown('$_pubspec has no environment.sdk string');
      }
      try {
        return Known(VersionConstraint.parse(sdk), origin: _pubspec);
      } on FormatException {
        return Unknown('environment.sdk "$sdk" in $_pubspec cannot be parsed');
      }
  }
}

Finding<Version> bundledDartVersion(String flutterVersion, Host host) {
  final versionsDir = p.normalize(p.absolute(host.fvmVersionsDir));
  final sdkDir = p.normalize(p.join(versionsDir, flutterVersion));
  if (flutterVersion.trim().isEmpty || !p.isWithin(versionsDir, sdkDir)) {
    return Unknown(
      'Flutter version "$flutterVersion" does not name a directory '
      'inside ${host.fvmVersionsDir}',
    );
  }
  final file = File(p.join(sdkDir, 'bin', 'cache', 'dart-sdk', 'version'));
  if (!file.existsSync()) {
    return Unknown(
      'Flutter $flutterVersion is not installed by fvm, '
      'or its Dart SDK was never downloaded',
    );
  }
  final String raw;
  try {
    raw = file.readAsStringSync().trim();
  } on FileSystemException catch (e) {
    return Unknown('${file.path} cannot be read: ${e.message}');
  }
  try {
    return Known(Version.parse(raw), origin: file.path);
  } on FormatException {
    return Unknown('Dart SDK version "$raw" in ${file.path} is not readable');
  }
}

final _kgpPluginId = RegExp(
  r"""id\s+(['"])org\.jetbrains\.kotlin\.android\1\s+version\s+(['"])([^'"]*)\2""",
);
final _kgpPluginIdKts = RegExp(
  r'id\(\s*"org\.jetbrains\.kotlin\.android"\s*\)\s+version\s+"([^"]*)"',
);
final _kotlinVersionExt = RegExp(
  r"""ext\.kotlin_version\s*=\s*(['"])([^'"]*)\1""",
);

/// The Kotlin Gradle plugin version, from the plugins block or the older
/// `ext.kotlin_version`.
Finding<Version> kotlinPluginVersion(String projectRoot) {
  for (final (relative, pattern, group) in [
    (_settingsGradle, _kgpPluginId, 3),
    (_settingsGradleKts, _kgpPluginIdKts, 1),
    (_rootBuildGradle, _kotlinVersionExt, 2),
  ]) {
    if (!_projectFile(projectRoot, relative).existsSync()) continue;
    switch (_readProjectFile(projectRoot, relative)) {
      case Unknown(:final reason):
        return Unknown(reason);
      case Known(:final value):
        final match = _uncommentedLines(value)
            .map(pattern.firstMatch)
            .whereType<RegExpMatch>()
            .firstOrNull;
        if (match == null) continue;
        try {
          return Known(Version.parse(match.group(group)!), origin: relative);
        } on FormatException {
          return Unknown('Kotlin plugin version in $relative is not readable');
        }
    }
  }
  return const Unknown('no Kotlin Gradle plugin in android/');
}

final _javaVersionConstant = RegExp(r'JavaVersion\.VERSION_(?:1_)?(\d+)');

/// The Java version the app module compiles to, e.g. 17 for
/// `JavaVersion.VERSION_17` and 8 for `JavaVersion.VERSION_1_8`.
Finding<int> compileTargetJava(String projectRoot) {
  for (final relative in [
    'android/app/build.gradle',
    'android/app/build.gradle.kts',
  ]) {
    if (!_projectFile(projectRoot, relative).existsSync()) continue;
    switch (_readProjectFile(projectRoot, relative)) {
      case Unknown(:final reason):
        return Unknown(reason);
      case Known(:final value):
        final match = _uncommentedLines(value)
            .map(_javaVersionConstant.firstMatch)
            .whereType<RegExpMatch>()
            .firstOrNull;
        if (match != null) {
          return Known(int.parse(match.group(1)!), origin: relative);
        }
    }
  }
  return const Unknown(
    'no JavaVersion.VERSION_ in android/app/build.gradle(.kts)',
  );
}

const flutterChannels = {'stable', 'beta', 'master', 'main'};

/// The version an fvm SDK really is, e.g. 3.50.0 for the "stable" channel.
Finding<String> installedFlutterVersion(String name, Host host) {
  final versionsDir = p.normalize(p.absolute(host.fvmVersionsDir));
  final sdkDir = p.normalize(p.join(versionsDir, name));
  if (name.trim().isEmpty || !p.isWithin(versionsDir, sdkDir)) {
    return Unknown(
      '"$name" does not name a directory inside ${host.fvmVersionsDir}',
    );
  }
  final json = File(p.join(sdkDir, 'bin', 'cache', 'flutter.version.json'));
  if (json.existsSync()) {
    try {
      final document = jsonDecode(json.readAsStringSync());
      final version = document is Map ? document['frameworkVersion'] : null;
      if (version is String && version.trim().isNotEmpty) {
        return Known(version.trim(), origin: json.path);
      }
    } on FormatException {
      return Unknown('${json.path} is not valid JSON');
    }
  }
  final plain = File(p.join(sdkDir, 'version'));
  if (plain.existsSync() && plain.readAsStringSync().trim().isNotEmpty) {
    return Known(plain.readAsStringSync().trim(), origin: plain.path);
  }
  return Unknown('Flutter "$name" is not installed by fvm');
}

Finding<String> fvmFlutterVersion(String projectRoot) {
  if (_projectFile(projectRoot, _fvmrc).existsSync()) {
    return _jsonStringField(projectRoot, _fvmrc, 'flutter');
  }
  if (_projectFile(projectRoot, _legacyFvmConfig).existsSync()) {
    return _jsonStringField(projectRoot, _legacyFvmConfig, 'flutterSdkVersion');
  }
  return const Unknown('neither $_fvmrc nor $_legacyFvmConfig was found');
}

Finding<String> _jsonStringField(
  String projectRoot,
  String relative,
  String key,
) {
  switch (_readProjectFile(projectRoot, relative)) {
    case Unknown(:final reason):
      return Unknown(reason);
    case Known(:final value):
      final Object? document;
      try {
        document = jsonDecode(value);
      } on FormatException {
        return Unknown('$relative is not valid JSON');
      }
      final field = document is Map ? document[key] : null;
      if (field is! String || field.trim().isEmpty) {
        return Unknown('$relative has no "$key" string');
      }
      return Known(field.trim(), origin: relative);
  }
}

File _projectFile(String projectRoot, String relative) =>
    File(p.joinAll([projectRoot, ...relative.split('/')]));

Finding<String> _readProjectFile(String projectRoot, String relative) {
  final file = _projectFile(projectRoot, relative);
  if (!file.existsSync()) return Unknown('$relative not found');
  try {
    return Known(file.readAsStringSync(), origin: relative);
  } on FileSystemException catch (e) {
    return Unknown('$relative cannot be read: ${e.message}');
  }
}

String? _propertyValue(String content, RegExp keyLine) {
  String? value;
  for (final line in const LineSplitter().convert(content)) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('#') || trimmed.startsWith('!')) continue;
    final match = keyLine.firstMatch(line);
    if (match != null) value = _unescapeProperty(match.group(1)!);
  }
  return value;
}

String _unescapeProperty(String value) =>
    value.replaceAllMapped(_propertiesEscape, (match) {
      final escaped = match.group(1)!;
      if (escaped.length == 5) {
        return String.fromCharCode(int.parse(escaped.substring(1), radix: 16));
      }
      return switch (escaped) {
        't' => '\t',
        'n' => '\n',
        'r' => '\r',
        'f' => '\f',
        _ => escaped,
      };
    });

Iterable<String> _uncommentedLines(String content) => const LineSplitter()
    .convert(content)
    .where((line) => !line.trimLeft().startsWith('//'));
