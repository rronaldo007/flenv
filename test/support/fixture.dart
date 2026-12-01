import 'dart:io';

import 'package:path/path.dart' as p;

const fixtureSuffix = '.fixture';

/// Fixture files carry [fixtureSuffix] so that IDEs do not import them as
/// Gradle or Dart projects; the copy gets the real names back.
String copyFixture(String name, String parent) {
  final from = p.join('test', 'fixtures', name);
  final to = p.join(parent, name);
  for (final entity in Directory(from).listSync(recursive: true)) {
    if (entity is! File) continue;
    var relative = p.relative(entity.path, from: from);
    if (relative.endsWith(fixtureSuffix)) {
      relative = relative.substring(0, relative.length - fixtureSuffix.length);
    }
    final target = File(p.join(to, relative));
    target.parent.createSync(recursive: true);
    entity.copySync(target.path);
  }
  return to;
}
