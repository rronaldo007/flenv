import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const envFileName = 'flutter-env.yaml';

final _versionName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$');

/// A Flutter version or channel name, e.g. 3.7.12, 3.10.0-1.0.pre or stable.
/// Anything else could reach a shell or a command flenv prints.
bool isVersionName(String value) => _versionName.hasMatch(value);

bool isJavaMajor(int value) => value >= 8 && value <= 99;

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
    final flutter = '${document['flutter'] ?? ''}'.trim();
    if (flutter.isEmpty) {
      throw EnvFileException('$envFileName: "flutter" is missing');
    }
    if (!isVersionName(flutter)) {
      throw EnvFileException(
        '$envFileName: "flutter" must be a version or a channel name, e.g. 3.7.12',
      );
    }
    final java = int.tryParse('${document['java']}');
    if (java == null || !isJavaMajor(java)) {
      throw EnvFileException(
        '$envFileName: "java" must be a major version, e.g. 11',
      );
    }
    return FlutterEnv(flutter: flutter, java: java);
  }
}
