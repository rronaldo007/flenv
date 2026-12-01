import 'dart:io';

import 'package:path/path.dart' as p;

class UnsafePathException implements Exception {
  UnsafePathException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Refuses [relative] when it, or one of its folders inside [root], is a
/// symbolic link: a cloned project could use one to make flenv write a file
/// outside the project.
void ensureNoLink(String root, String relative) {
  var current = root;
  for (final part in p.split(relative)) {
    current = p.join(current, part);
    if (FileSystemEntity.isLinkSync(current)) {
      throw UnsafePathException(
        'refusing to write $relative: '
        '${p.relative(current, from: root)} is a symbolic link',
      );
    }
  }
}

/// A warning when `.flenv/` is tracked by git: a cloned project could ship
/// an `activate` script that someone sources without running flenv.
String? trackedFlenvWarning(String root, {String git = '/usr/bin/git'}) {
  if (!File(git).existsSync()) return null;
  final ProcessResult result;
  try {
    result = Process.runSync(git, ['-C', root, 'ls-files', '--', '.flenv']);
  } on ProcessException {
    return null;
  }
  if (result.exitCode != 0 || '${result.stdout}'.trim().isEmpty) return null;
  return '.flenv/ is committed in this repository: it must not be, and an '
      'activate script you did not create should never be sourced; '
      'untrack it: git rm -r --cached .flenv';
}
