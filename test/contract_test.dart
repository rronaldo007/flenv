import 'package:flenv/src/env_file.dart';
import 'package:flenv/src/host.dart';
import 'package:test/test.dart';

void main() {
  group('FlutterEnv.parse', () {
    test('rejects a file without flutter', () {
      expect(
        () => FlutterEnv.parse('java: 11\n'),
        throwsA(isA<EnvFileException>()),
      );
    });

    test('rejects a java value that is not a major version', () {
      expect(
        () => FlutterEnv.parse('flutter: 3.7.12\njava: eleven\n'),
        throwsA(isA<EnvFileException>()),
      );
    });

    test('rejects a list instead of a map', () {
      expect(
        () => FlutterEnv.parse('- 3.7.12\n'),
        throwsA(isA<EnvFileException>()),
      );
    });

    test('reads flutter and java', () {
      final env = FlutterEnv.parse('flutter: 3.7.12\njava: 11\n');
      expect(env.flutter, '3.7.12');
      expect(env.java, 11);
    });
  });

  group('parseJavaMajor', () {
    test('returns null on unrelated output', () {
      expect(parseJavaMajor('command not found'), isNull);
    });

    test('reads the legacy 1.8 scheme as 8', () {
      expect(parseJavaMajor('openjdk version "1.8.0_292"'), 8);
    });

    test('reads modern schemes', () {
      expect(parseJavaMajor('openjdk version "11.0.29" 2025-10-21'), 11);
      expect(parseJavaMajor('openjdk version "21.0.13.1" 2026-01-20'), 21);
      expect(parseJavaMajor('openjdk version "25.0.4.1" 2026-08-18'), 25);
    });
  });
}
