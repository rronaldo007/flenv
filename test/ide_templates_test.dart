import 'dart:io';

import 'package:flenv/src/ide_templates.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

import 'support/fixture.dart' as support;

const templateNames = ['stless', 'stful', 'stanim'];
const superKey = r'const $NAME$({super.key});';
const nullableKey = r'const $NAME$({Key? key}) : super(key: key);';
const legacyKey = r'const $NAME$({Key key}) : super(key: key);';

Directory tempDir() {
  final dir = Directory.systemTemp.createTempSync('flenv_ide_templates_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

String projectWithPubspec(String content) {
  final root = tempDir().path;
  File(p.join(root, 'pubspec.yaml')).writeAsStringSync(content);
  return root;
}

String projectWithSdk(String sdk) =>
    projectWithPubspec('name: demo\nenvironment:\n  sdk: "$sdk"\n');

String pluginBody(String name) => File(
  p.join('test', 'fixtures', 'ide_templates_plugin', '$name.txt.fixture'),
).readAsStringSync();

final _templateValue = RegExp(r'<template name="([^"]*)" value="([^"]*)"');
final _escaped = RegExp(r'&(amp|lt|gt|quot|apos|#(\d+));');

String unescape(String text) => text.replaceAllMapped(
  _escaped,
  (match) => switch (match.group(1)) {
    'amp' => '&',
    'lt' => '<',
    'gt' => '>',
    'quot' => '"',
    'apos' => "'",
    _ => String.fromCharCode(int.parse(match.group(2)!)),
  },
);

Map<String, String> templateValues(String xml) => {
  for (final match in _templateValue.allMatches(xml))
    match.group(1)!: unescape(match.group(2)!),
};

final _tag = RegExp(
  r'<(/?)([A-Za-z][\w.-]*)((?:\s+[A-Za-z][\w.-]*="[^"]*")*)\s*(/?)>',
);
final _attribute = RegExp(r'([A-Za-z][\w.-]*)="([^"]*)"');
final _entity = RegExp(r'&(?:amp|lt|gt|quot|apos|#\d+);');
final _rawInAttribute = RegExp('[<>\n\r\t]');

List<String> wellFormednessErrors(String xml) {
  final errors = <String>[];
  final open = <String>[];
  var roots = 0;
  var position = 0;
  while (position < xml.length) {
    final next = xml.indexOf('<', position);
    final text = xml.substring(position, next < 0 ? xml.length : next);
    if (text.trim().isNotEmpty) errors.add('text outside a tag: "$text"');
    if (next < 0) break;
    final tag = _tag.matchAsPrefix(xml, next);
    if (tag == null) {
      errors.add('malformed tag at offset $next');
      break;
    }
    for (final attribute in _attribute.allMatches(tag.group(3)!)) {
      final value = attribute.group(2)!;
      if (_rawInAttribute.hasMatch(value) ||
          value.replaceAll(_entity, '').contains('&')) {
        errors.add('unescaped ${attribute.group(1)}="$value"');
      }
    }
    final name = tag.group(2)!;
    if (tag.group(1)!.isNotEmpty) {
      if (open.isEmpty || open.removeLast() != name) {
        errors.add('unbalanced </$name>');
      }
    } else {
      if (open.isEmpty) roots++;
      if (tag.group(4)!.isEmpty) open.add(name);
    }
    position = tag.end;
  }
  if (open.isNotEmpty) errors.add('unclosed ${open.join(', ')}');
  if (roots != 1) errors.add('$roots root elements');
  return errors;
}

void main() {
  group('dartLanguageVersion', () {
    test('project without pubspec.yaml', () {
      final root = tempDir().path;
      expect(File(p.join(root, 'pubspec.yaml')).existsSync(), isFalse);
      expect(dartLanguageVersion(root), isNull);
    });

    test('pubspec.yaml without environment', () {
      expect(dartLanguageVersion(projectWithPubspec('name: demo\n')), isNull);
    });

    test('environment without sdk', () {
      final root = projectWithPubspec(
        'name: demo\nenvironment:\n  flutter: ">=3.0.0"\n',
      );
      expect(dartLanguageVersion(root), isNull);
    });

    test('pubspec.yaml that is not YAML', () {
      expect(dartLanguageVersion(projectWithPubspec('name: [demo\n')), isNull);
    });

    test('sdk constraints without a lower bound', () {
      for (final sdk in ['any', '<3.0.0', '>=3.0.0 <2.0.0']) {
        expect(dartLanguageVersion(projectWithSdk(sdk)), isNull, reason: sdk);
      }
    });

    test('mi_card, the project seen on 19/11, is Dart 2.1', () {
      final root = support.copyFixture('mi_card', tempDir().path);
      expect(
        File(p.join(root, 'pubspec.yaml')).readAsStringSync(),
        contains('sdk: ">=2.1.0 <3.0.0"'),
      );
      expect(dartLanguageVersion(root), Version(2, 1, 0));
    });

    test('lower bound keeps major.minor only', () {
      for (final (sdk, language) in [
        ('^2.12.0', Version(2, 12, 0)),
        ('>=2.12.0-0 <3.0.0', Version(2, 12, 0)),
        ('>=2.16.2 <3.0.0', Version(2, 16, 0)),
        ('>=2.17.0 <3.0.0', Version(2, 17, 0)),
        ('>=2.17.0-0 <3.0.0', Version(2, 17, 0)),
        ('2.12.0', Version(2, 12, 0)),
        ('>=3.0.0 <4.0.0', Version(3, 0, 0)),
        ('^3.13.0', Version(3, 13, 0)),
      ]) {
        expect(dartLanguageVersion(projectWithSdk(sdk)), language, reason: sdk);
      }
    });
  });

  group('liveTemplatesXml', () {
    test('is the flenv template set with stless, stful and stanim', () {
      final xml = liveTemplatesXml(Version(3, 13, 0));
      expect(xml, startsWith('<templateSet group="flenv">\n'));
      expect(xml, endsWith('</templateSet>\n'));
      expect(templateValues(xml).keys, templateNames);
      expect(
        '<option name="DART_TOPLEVEL" value="true" />'.allMatches(xml),
        hasLength(3),
      );
    });

    test('stful names its state class like the plugin', () {
      expect(
        liveTemplatesXml(Version(2, 1, 0)),
        contains(
          '<variable name="SNAME" expression="regularExpression(concat('
          '&quot;_&quot;, NAME, &quot;State&quot;), &quot;^__&quot;, '
          '&quot;_&quot;)" defaultValue="" alwaysStopAt="false" />',
        ),
      );
    });

    test('from Dart 2.17 the bodies are the plugin bodies', () {
      for (final language in [
        Version(2, 17, 0),
        Version.parse('2.17.0-0'),
        Version(3, 0, 0),
        Version(3, 13, 0),
      ]) {
        final values = templateValues(liveTemplatesXml(language));
        for (final name in templateNames) {
          expect(values[name], pluginBody(name), reason: '$name at $language');
        }
      }
    });

    test('from Dart 2.12 to 2.16 the key is a nullable Key', () {
      for (final language in [
        Version(2, 12, 0),
        Version.parse('2.12.0-259.0.dev'),
        Version(2, 16, 0),
        Version(2, 16, 9),
      ]) {
        final xml = liveTemplatesXml(language);
        final values = templateValues(xml);
        for (final name in templateNames) {
          expect(
            values[name],
            pluginBody(name).replaceAll(superKey, nullableKey),
            reason: '$name at $language',
          );
        }
        expect(xml, isNot(contains('super.key')), reason: '$language');
      }
    });

    test('before Dart 2.12 the key is a plain Key and nothing is late', () {
      for (final language in [
        Version(2, 0, 0),
        Version(2, 1, 0),
        Version(2, 11, 0),
      ]) {
        final xml = liveTemplatesXml(language);
        final values = templateValues(xml);
        for (final name in templateNames) {
          expect(
            values[name],
            pluginBody(name)
                .replaceAll(superKey, legacyKey)
                .replaceAll('late AnimationController', 'AnimationController'),
            reason: '$name at $language',
          );
        }
        final bodies = values.values.join();
        for (final later in ['super.key', '?', 'late ', 'required', '!']) {
          expect(bodies, isNot(contains(later)), reason: '$later at $language');
        }
      }
    });

    test('2.16 and 2.17 differ only by the key', () {
      final before = templateValues(liveTemplatesXml(Version(2, 16, 0)));
      final after = templateValues(liveTemplatesXml(Version(2, 17, 0)));
      for (final name in templateNames) {
        expect(after[name], contains(superKey));
        expect(before[name]!.replaceAll(nullableKey, superKey), after[name]);
      }
    });

    test('descriptions name the era', () {
      expect(
        liveTemplatesXml(Version(2, 1, 0)),
        contains('description="New Stateless widget (before Dart 2.12)"'),
      );
      expect(
        liveTemplatesXml(Version(2, 16, 0)),
        contains('description="New Stateful widget (Dart 2.12 to 2.16)"'),
      );
      expect(
        liveTemplatesXml(Version(3, 13, 0)),
        contains(
          'description="New Stateful widget with AnimationController '
          '(Dart 2.17 and later)"',
        ),
      );
    });

    test('mi_card gets templates that compile in Dart 2.1', () {
      final root = support.copyFixture('mi_card', tempDir().path);
      final values = templateValues(
        liveTemplatesXml(dartLanguageVersion(root)!),
      );
      expect(values['stless'], contains(legacyKey));
      expect(values['stanim'], contains('  AnimationController _controller;'));
    });
  });

  group('xml', () {
    test('the checker rejects broken xml', () {
      for (final broken in [
        '<a><b></a>',
        '<a>',
        '<a/><b/>',
        '<a>text</a>',
        '<a x="1 < 2"/>',
        '<a x="1 > 2"/>',
        '<a x="R&D"/>',
        '<a x="two\nlines"/>',
        '<a x=1/>',
      ]) {
        expect(wellFormednessErrors(broken), isNotEmpty, reason: broken);
      }
      expect(wellFormednessErrors('<a x="&lt;&#10;"><b/></a>'), isEmpty);
    });

    test('every era is well formed with escaped text', () {
      for (final language in [
        Version(2, 1, 0),
        Version(2, 12, 0),
        Version(2, 17, 0),
      ]) {
        final xml = liveTemplatesXml(language);
        expect(wellFormednessErrors(xml), isEmpty, reason: '$language');
        expect(xml, contains('State&lt;\$NAME\$&gt; createState() =&gt; '));
        expect(xml, contains('{&#10;  const \$NAME\$('));
      }
    });

    test('escapeXmlAttribute escapes markup, quotes and newlines', () {
      expect(
        escapeXmlAttribute('a & b < c > "d" \'e\'\nf'),
        'a &amp; b &lt; c &gt; &quot;d&quot; &apos;e&apos;&#10;f',
      );
      expect(escapeXmlAttribute('&lt;'), '&amp;lt;');
      expect(
        unescape(escapeXmlAttribute(pluginBody('stful'))),
        pluginBody('stful'),
      );
    });
  });
}
