import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const envFileName = 'flutter-env.yaml';

final _versionName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$');

/// A Flutter version or channel name, e.g. 3.7.12, 3.10.0-1.0.pre or stable.
/// Anything else could reach a shell or a command flenv prints.
bool isVersionName(String value) => _versionName.hasMatch(value);

bool isJavaMajor(int value) => value >= 8 && value <= 99;

final _avdName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');
final _systemImage = RegExp(
  r'^system-images;android-[0-9]+(-ext[0-9]+)?;[a-z0-9_]+;[a-z0-9_]+$',
);
final _deviceId = RegExp(r'^[a-z0-9][a-z0-9_]{0,63}$');

/// An Android emulator the project expects. Each value reaches avdmanager or
/// sdkmanager arguments and printed commands, hence the strict shapes.
class EmulatorSpec {
  const EmulatorSpec({required this.name, required this.image, this.device});

  /// The AVD name, e.g. Pixel_9_API_36.
  final String name;

  /// The sdkmanager package, e.g. system-images;android-36;google_apis;x86_64.
  final String image;

  /// The avdmanager device id, e.g. pixel_9.
  final String? device;
}

class EnvFileException implements Exception {
  EnvFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

class FlutterEnv {
  const FlutterEnv({required this.flutter, required this.java, this.emulator});

  final String flutter;
  final int java;
  final EmulatorSpec? emulator;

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
    return FlutterEnv(
      flutter: flutter,
      java: java,
      emulator: _emulator(document['emulator']),
    );
  }

  static EmulatorSpec? _emulator(Object? section) {
    if (section == null) return null;
    if (section is! YamlMap) {
      throw EnvFileException('$envFileName: "emulator" must be a map of keys');
    }
    final name = '${section['name'] ?? ''}'.trim();
    final image = '${section['image'] ?? ''}'.trim();
    final device = section['device'] == null
        ? null
        : '${section['device']}'.trim();
    if (!_avdName.hasMatch(name)) {
      throw EnvFileException(
        '$envFileName: emulator "name" must be an AVD name, e.g. Pixel_9_API_36',
      );
    }
    if (!_systemImage.hasMatch(image)) {
      throw EnvFileException(
        '$envFileName: emulator "image" must be a system image, e.g. '
        'system-images;android-36;google_apis;x86_64',
      );
    }
    if (device != null && !_deviceId.hasMatch(device)) {
      throw EnvFileException(
        '$envFileName: emulator "device" must be a device id, e.g. pixel_9',
      );
    }
    return EmulatorSpec(name: name, image: image, device: device);
  }
}
