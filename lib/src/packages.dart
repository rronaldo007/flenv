import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import 'check.dart';
import 'env_file.dart';
import 'finding.dart';
import 'host.dart';
import 'project_versions.dart';

const _lock = 'pubspec.lock';
const _shown = 3;
const _pubDevUrls = {'https://pub.dev', 'https://pub.dartlang.org'};
const _cacheServers = ['pub.dev', 'pub.dartlang.org'];

/// The order of the "not checked" counts in the detail.
const _uncheckedOrder = [
  'sdk',
  'git',
  'path',
  'other source',
  'hosted elsewhere',
  'not in the pub cache',
  'unreadable in the pub cache',
  'malformed in $_lock',
];

final _packageName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

class _LockFile {
  const _LockFile(this.packages, this.dart, this.flutter);

  final YamlMap packages;
  final VersionConstraint? dart;
  final VersionConstraint? flutter;
}

class _Package {
  const _Package(this.name, this.version, this.direct, this.sdk, this.flutter);

  final String name;
  final String version;

  /// Listed in the app's pubspec.yaml, where the person can change it.
  final bool direct;
  final VersionConstraint sdk;
  final VersionConstraint? flutter;
}

/// The `packages` line of `flenv check`: locked packages against the Dart and
/// Flutter the project declares (FLV-6).
CheckLine packagesLine(String root, FlutterEnv env, Host host) {
  final _LockFile lock;
  switch (_readLock(root)) {
    case Unknown(:final reason):
      return CheckLine('packages', Status.skip, reason);
    case Known(:final value):
      lock = value;
  }
  if (flutterChannels.contains(env.flutter)) {
    return CheckLine('packages', Status.skip, _channel(env, host));
  }
  final Version dart;
  switch (bundledDartVersion(env.flutter, host)) {
    case Unknown(:final reason):
      return CheckLine('packages', Status.skip, reason);
    case Known(:final value):
      dart = value;
  }
  final flutter = _flutterVersion(env, host);
  final appSdk = switch (pubspecSdkConstraint(root)) {
    Known(:final value) => value,
    Unknown() => null,
  };

  var checked = 0;
  final direct = <String>[];
  final transitive = <String>[];
  final unchecked = <String, int>{};
  for (final MapEntry(:key, :value) in lock.packages.entries) {
    switch (_cached(key, value, host.pubCacheDir)) {
      case Unknown(:final reason):
        unchecked[reason] = (unchecked[reason] ?? 0) + 1;
      case Known(value: final package):
        checked++;
        final misfit = _misfit(package, dart, flutter, appSdk);
        if (misfit != null) (package.direct ? direct : transitive).add(misfit);
    }
  }
  final misfits = [...direct, ...transitive];

  final lockDart = lock.dart;
  final lockFlutter = lock.flutter;
  final needsDart =
      lockDart != null &&
      !_allowsDart(lockDart, dart) &&
      appSdk != null &&
      appSdk.allows(dart);
  final needsFlutter =
      lockFlutter != null &&
      flutter != null &&
      !_allowsFlutter(lockFlutter, flutter);
  final notChecked = _notChecked(unchecked);

  if (misfits.isEmpty && !needsDart && !needsFlutter) {
    if (checked == 0) {
      return CheckLine(
        'packages',
        Status.skip,
        ['no package from pub.dev to check', ?notChecked].join('; '),
      );
    }
    return CheckLine(
      'packages',
      Status.ok,
      [
        '${_count(checked)} checked: all fit Dart $dart'
            '${flutter == null ? '' : ' and Flutter $flutter'}',
        ?notChecked,
      ].join('; '),
    );
  }
  return CheckLine(
    'packages',
    Status.fail,
    [
      if (needsDart)
        '$_lock needs Dart $lockDart, '
            'Flutter ${env.flutter} ships Dart $dart',
      if (needsFlutter)
        '$_lock needs Flutter $lockFlutter, '
            '$envFileName declares ${env.flutter}',
      if (!needsDart && !needsFlutter)
        'Flutter ${env.flutter} ships Dart $dart',
      if (misfits.isEmpty)
        'no culprit among ${_count(checked)} checked'
      else
        '${_count(misfits.length)} '
            '${misfits.length == 1 ? 'does' : 'do'} not fit: '
            '${misfits.take(_shown).join(', ')}'
            '${misfits.length > _shown ? ' +${misfits.length - _shown} more' : ''}',
      ?notChecked,
    ].join('; '),
    fix:
        'fvm flutter pub get to resolve $_lock again with '
        'Flutter ${env.flutter}, or change flutter in $envFileName',
  );
}

String _channel(FlutterEnv env, Host host) {
  final today = switch (installedFlutterVersion(env.flutter, host)) {
    Known(value: final version) when isVersionName(version) =>
      ' ($version today)',
    _ => '',
  };
  return '$envFileName declares the channel "${env.flutter}"$today, '
      'which moves: pin a version to check the packages';
}

Version? _flutterVersion(FlutterEnv env, Host host) {
  final installed = installedFlutterVersion(env.flutter, host);
  for (final name in [
    env.flutter,
    if (installed is Known<String>) installed.value,
  ]) {
    try {
      return Version.parse(name);
    } on FormatException {
      continue;
    }
  }
  return null;
}

Finding<_LockFile> _readLock(String root) {
  final file = File(p.join(root, _lock));
  if (!file.existsSync()) return const Unknown('$_lock not found');
  final Object? document;
  try {
    document = loadYaml(file.readAsStringSync());
  } on FileSystemException catch (e) {
    return Unknown('$_lock cannot be read: ${e.message}');
  } on YamlException catch (e) {
    return Unknown('$_lock is not valid YAML: ${e.message}');
  }
  final packages = document is YamlMap ? document['packages'] : null;
  if (packages is! YamlMap) {
    return const Unknown('$_lock has no packages section');
  }
  final sdks = document is YamlMap ? document['sdks'] : null;
  if (sdks != null && sdks is! YamlMap) {
    return const Unknown('$_lock has an unreadable sdks section');
  }
  final constraints = <String, VersionConstraint>{};
  for (final name in ['dart', 'flutter']) {
    final raw = sdks is YamlMap ? sdks[name] : null;
    if (raw == null) continue;
    final constraint = _parse(raw);
    if (constraint == null) {
      return Unknown('sdks.$name in $_lock cannot be parsed');
    }
    constraints[name] = constraint;
  }
  return Known(
    _LockFile(packages, constraints['dart'], constraints['flutter']),
    origin: _lock,
  );
}

/// The package's constraints, read from the pub cache, or why it is not
/// checked.
Finding<_Package> _cached(Object? name, Object? entry, String pubCache) {
  if (name is! String || !_packageName.hasMatch(name) || entry is! YamlMap) {
    return const Unknown('malformed in $_lock');
  }
  final source = entry['source'];
  if (source != 'hosted') {
    return Unknown(
      const {'sdk', 'git', 'path'}.contains(source)
          ? '$source'
          : 'other source',
    );
  }
  final description = entry['description'];
  final url = description is YamlMap ? description['url'] : null;
  final version = entry['version'];
  if (url is! String || version is! String) {
    return const Unknown('malformed in $_lock');
  }
  if (!_pubDevUrls.contains(url)) return const Unknown('hosted elsewhere');
  try {
    Version.parse(version);
  } on FormatException {
    return const Unknown('malformed in $_lock');
  }
  for (final server in _cacheServers) {
    final file = File(
      p.join(pubCache, 'hosted', server, '$name-$version', 'pubspec.yaml'),
    );
    if (!file.existsSync()) continue;
    final dependency = entry['dependency'];
    return _environment(
      name,
      version,
      dependency is String && dependency.startsWith('direct'),
      file,
    );
  }
  return const Unknown('not in the pub cache');
}

Finding<_Package> _environment(
  String name,
  String version,
  bool direct,
  File pubspec,
) {
  const unreadable = Unknown<_Package>('unreadable in the pub cache');
  final Object? document;
  try {
    document = loadYaml(pubspec.readAsStringSync());
  } on FileSystemException {
    return unreadable;
  } on YamlException {
    return unreadable;
  }
  final environment = document is YamlMap ? document['environment'] : null;
  if (environment is! YamlMap) return unreadable;
  final sdk = _parse(environment['sdk']);
  if (sdk == null) return unreadable;
  return Known(
    _Package(name, version, direct, sdk, _parse(environment['flutter'])),
    origin: pubspec.path,
  );
}

VersionConstraint? _parse(Object? raw) {
  if (raw is! String) return null;
  try {
    return VersionConstraint.parse(raw);
  } on FormatException {
    return null;
  }
}

String? _misfit(
  _Package package,
  Version dart,
  Version? flutter,
  VersionConstraint? appSdk,
) {
  final packageFlutter = package.flutter;
  final reasons = [
    if (!_allowsDart(package.sdk, dart)) 'Dart ${package.sdk}',
    if (packageFlutter != null &&
        flutter != null &&
        !_allowsFlutter(packageFlutter, flutter))
      'Flutter $packageFlutter',
  ];
  if (reasons.isEmpty) return null;
  if (_nullSafe(package.sdk) && appSdk != null && !_nullSafe(appSdk)) {
    reasons.add('requires null safety');
  }
  return '${package.name} ${package.version} (${reasons.join(', ')})';
}

/// Dart 3 pub reads `<3.0.0` as `<4.0.0` when the lower bound is null safe.
bool _allowsDart(VersionConstraint constraint, Version dart) {
  if (dart.major >= 3 &&
      constraint is VersionRange &&
      !constraint.includeMax &&
      constraint.max == Version(3, 0, 0).firstPreRelease &&
      _nullSafe(constraint)) {
    return VersionRange(
      min: constraint.min,
      includeMin: constraint.includeMin,
      max: Version(4, 0, 0),
    ).allows(dart);
  }
  return constraint.allows(dart);
}

/// Pub ignores the upper bound of a Flutter constraint.
bool _allowsFlutter(VersionConstraint constraint, Version flutter) =>
    constraint is VersionRange
    ? VersionRange(
        min: constraint.min,
        includeMin: constraint.includeMin,
      ).allows(flutter)
    : constraint.allows(flutter);

bool _nullSafe(VersionConstraint constraint) {
  final min = switch (constraint) {
    VersionRange(:final min) => min,
    VersionUnion(:final ranges) => ranges.first.min,
    _ => null,
  };
  return min != null && (min.major > 2 || (min.major == 2 && min.minor >= 12));
}

String? _notChecked(Map<String, int> unchecked) {
  if (unchecked.isEmpty) return null;
  final counts = [
    for (final reason in _uncheckedOrder)
      if (unchecked[reason] case final count?) '$count $reason',
  ];
  return 'not checked: ${counts.join(', ')}';
}

String _count(int packages) =>
    packages == 1 ? '1 package' : '$packages packages';
