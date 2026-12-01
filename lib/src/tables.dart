import 'package:pub_semver/pub_semver.dart';

import 'finding.dart';

const javaLts = [8, 11, 17, 21, 25];

class JavaLimit {
  const JavaLimit(
    this.from,
    this.below,
    this.java, {
    required this.source,
    this.proof,
  });

  final String from;
  final String below;
  final int java;
  final String source;

  /// A real build that confirmed the row, if any.
  final String? proof;

  bool covers(Version version) =>
      version >= Version.parse(from) && version < Version.parse(below);
}

const _gradleDocs =
    'https://docs.gradle.org/current/userguide/compatibility.html';

const gradleMaxJava = [
  JavaLimit(
    '7.0.0',
    '7.3.0',
    16,
    source: _gradleDocs,
    proof: 'Gradle 7.0.2 ran on Java 11 and refused Java 21 (2026-12-01)',
  ),
  JavaLimit('7.3.0', '7.5.0', 17, source: _gradleDocs),
  JavaLimit('7.5.0', '7.6.0', 18, source: _gradleDocs),
];

const agpMinJava = [
  JavaLimit(
    '7.0.0',
    '8.0.0',
    11,
    source: 'https://developer.android.com/build/releases/past-releases/agp-7-0-0-release-notes',
    proof: 'AGP 7.0.1 built with Java 11 (2026-12-01)',
  ),
];

JavaLimit? _limitFor(List<JavaLimit> table, Version version) {
  for (final row in table) {
    if (row.covers(version)) return row;
  }
  return null;
}

Finding<int> javaForProject({required Version gradle, required Version agp}) {
  final max = _limitFor(gradleMaxJava, gradle);
  if (max == null) {
    return Unknown('Gradle $gradle is not in flenv\'s table yet');
  }
  final min = _limitFor(agpMinJava, agp);
  if (min == null) {
    return Unknown('Android Gradle Plugin $agp is not in flenv\'s table yet');
  }
  final allowed = javaLts.where((v) => v >= min.java && v <= max.java);
  if (allowed.isEmpty) {
    return Unknown(
      'no LTS Java between ${min.java} (Android Gradle Plugin $agp) '
      'and ${max.java} (Gradle $gradle)',
    );
  }
  return Known(
    allowed.last,
    origin:
        'Gradle $gradle runs on Java ${max.java} at most, '
        'Android Gradle Plugin $agp needs Java ${min.java} or newer',
  );
}
