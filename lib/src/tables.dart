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
const _agpNotes = 'https://developer.android.com/build/releases/past-releases';

/// Highest Java that can run each Gradle version.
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
  JavaLimit('7.6.0', '8.3.0', 19, source: _gradleDocs),
  JavaLimit('8.3.0', '8.5.0', 20, source: _gradleDocs),
  JavaLimit('8.5.0', '8.8.0', 21, source: _gradleDocs),
  JavaLimit('8.8.0', '8.10.0', 22, source: _gradleDocs),
  JavaLimit('8.10.0', '8.14.0', 23, source: _gradleDocs),
  JavaLimit('8.14.0', '9.1.0', 24, source: _gradleDocs),
  JavaLimit(
    '9.1.0',
    '9.4.0',
    25,
    source: _gradleDocs,
    proof: 'Gradle 9.3.1 built an app on Java 17 (2026-12-02)',
  ),
  JavaLimit('9.4.0', '9.8.0', 26, source: _gradleDocs),
  JavaLimit('9.8.0', '9.10.0', 27, source: _gradleDocs),
];

/// Lowest Java that can run each Gradle version.
const gradleMinJava = [
  JavaLimit('7.0.0', '9.0.0', 8, source: _gradleDocs),
  JavaLimit(
    '9.0.0',
    '9.10.0',
    17,
    source: _gradleDocs,
    proof: 'Gradle 9.3.1 built an app on Java 17 (2026-12-02)',
  ),
];

/// Lowest Java each Android Gradle Plugin version needs.
const agpMinJava = [
  JavaLimit(
    '7.0.0',
    '8.0.0',
    11,
    source: '$_agpNotes/agp-7-0-0-release-notes',
    proof: 'AGP 7.0.1 built with Java 11 (2026-12-01)',
  ),
  JavaLimit(
    '8.0.0',
    '9.6.0',
    17,
    source: '$_agpNotes/agp-8-0-0-release-notes',
    proof: 'AGP 9.1.1 built with Java 17 (2026-12-02)',
  ),
];

JavaLimit? _limitFor(List<JavaLimit> table, Version version) {
  for (final row in table) {
    if (row.covers(version)) return row;
  }
  return null;
}

/// The range of Java that both the Gradle wrapper and the Android Gradle
/// Plugin accept, e.g. (11, 16) for Gradle 7.0.2 and AGP 7.0.1.
Finding<(int, int)> javaWindow({
  required Version gradle,
  required Version agp,
}) {
  final max = _limitFor(gradleMaxJava, gradle);
  final gradleMin = _limitFor(gradleMinJava, gradle);
  if (max == null || gradleMin == null) {
    return Unknown('Gradle $gradle is not in flenv\'s table yet');
  }
  final agpMin = _limitFor(agpMinJava, agp);
  if (agpMin == null) {
    return Unknown('Android Gradle Plugin $agp is not in flenv\'s table yet');
  }
  final min = agpMin.java > gradleMin.java ? agpMin.java : gradleMin.java;
  return Known(
    (min, max.java),
    origin:
        'Gradle $gradle runs on Java ${gradleMin.java} to ${max.java}, '
        'Android Gradle Plugin $agp needs Java ${agpMin.java} or newer',
  );
}

/// The lowest LTS Java inside [javaWindow] (rule chosen on 2026-12-01).
Finding<int> javaForProject({required Version gradle, required Version agp}) {
  switch (javaWindow(gradle: gradle, agp: agp)) {
    case Unknown(:final reason):
      return Unknown(reason);
    case Known(value: (final min, final max), :final origin):
      final allowed = javaLts.where((v) => v >= min && v <= max);
      if (allowed.isEmpty) {
        return Unknown(
          'no LTS Java between $min (Android Gradle Plugin $agp) '
          'and $max (Gradle $gradle)',
        );
      }
      return Known(allowed.first, origin: '$origin; lowest LTS that fits');
  }
}
