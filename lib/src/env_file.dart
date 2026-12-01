import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const envFileName = 'flutter-env.yaml';

class EnvFileException implements Exception {
  EnvFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

class FlutterEnv {
  const FlutterEnv({required this.flutter, required this.java});

  final String flutter;
  final int java;

  static FlutterEnv load(String projectRoot) {
    final file = File(p.join(projectRoot, envFileName));
    if (!file.existsSync()) {
      throw EnvFileException('$envFileName not found in $projectRoot');
    }
    return parse(file.readAsStringSync());
  }

  static FlutterEnv parse(String source) {
    final Object? document;
    try {
      document = loadYaml(source);
    } on YamlException catch (e) {
      throw EnvFileException('$envFileName is not valid YAML: ${e.message}');
    }
    if (document is! YamlMap) {
      throw EnvFileException('$envFileName must be a map of keys');
    }
    final flutter = document['flutter'];
    if (flutter == null || '$flutter'.trim().isEmpty) {
      throw EnvFileException('$envFileName: "flutter" is missing');
    }
    final java = int.tryParse('${document['java']}');
    if (java == null) {
      throw EnvFileException(
        '$envFileName: "java" must be a major version, e.g. 11',
      );
    }
    return FlutterEnv(flutter: '$flutter'.trim(), java: java);
  }
}
