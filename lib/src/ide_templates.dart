// The stless, stful and stanim bodies, variables and context come from the
// Flutter plugin for IntelliJ (liveTemplates/), Copyright 2016 The Chromium
// Authors, BSD-3-Clause: see third_party/flutter-intellij/LICENSE.

import 'package:pub_semver/pub_semver.dart';

import 'finding.dart';
import 'project_versions.dart';

const liveTemplatesGroup = 'flenv';

/// The language version of the project's Dart code: the lower bound of
/// `environment.sdk`, e.g. 2.1 for `">=2.1.0 <3.0.0"`.
Version? dartLanguageVersion(String projectRoot) {
  final constraint = switch (pubspecSdkConstraint(projectRoot)) {
    Known(:final value) => value,
    Unknown() => null,
  };
  final min = constraint is VersionRange ? constraint.min : null;
  return min == null ? null : Version(min.major, min.minor, 0);
}

/// Null safety (`Key?`, `late`) is language 2.12, super parameters 2.17.
enum _Era {
  beforeNullSafety(
    'before Dart 2.12',
    r'const $NAME$({Key key}) : super(key: key);',
    '',
  ),
  nullSafety(
    'Dart 2.12 to 2.16',
    r'const $NAME$({Key? key}) : super(key: key);',
    'late ',
  ),
  superParameters(
    'Dart 2.17 and later',
    r'const $NAME$({super.key});',
    'late ',
  );

  const _Era(this.label, this.constructor, this.late);

  final String label;
  final String constructor;
  final String late;

  static _Era of(Version language) {
    final version = Version(language.major, language.minor, 0);
    if (version >= Version(2, 17, 0)) return superParameters;
    if (version >= Version(2, 12, 0)) return nullSafety;
    return beforeNullSafety;
  }
}

typedef _Variable = ({String name, String expression, bool alwaysStopAt});

const _Variable _name = (name: 'NAME', expression: '', alwaysStopAt: true);
const _Variable _stateName = (
  name: 'SNAME',
  expression: 'regularExpression(concat("_", NAME, "State"), "^__", "_")',
  alwaysStopAt: false,
);

const _constructorSlot = '%constructor%';
const _lateSlot = '%late%';

const _templates = [
  (
    name: 'stless',
    description: 'New Stateless widget',
    variables: [_name],
    body: r'''
class $NAME$ extends StatelessWidget {
  %constructor%

  @override
  Widget build(BuildContext context) {
    return const Placeholder($END$);
  }
}
''',
  ),
  (
    name: 'stful',
    description: 'New Stateful widget',
    variables: [_name, _stateName],
    body: r'''
class $NAME$ extends StatefulWidget {
  %constructor%

  @override
  State<$NAME$> createState() => $SNAME$();
}

class $SNAME$ extends State<$NAME$> {
  @override
  Widget build(BuildContext context) {
    return const Placeholder($END$);
  }
}
''',
  ),
  (
    name: 'stanim',
    description: 'New Stateful widget with AnimationController',
    variables: [_name],
    body: r'''
class $NAME$ extends StatefulWidget {
  %constructor%

  @override
  State<$NAME$> createState() => _$NAME$State();
}

class _$NAME$State extends State<$NAME$> with SingleTickerProviderStateMixin {
  %late%AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Placeholder($END$);
  }
}
''',
  ),
];

/// The Flutter plugin's `stless`, `stful` and `stanim` live templates,
/// rewritten for the project's Dart language version, as an IntelliJ
/// template set.
String liveTemplatesXml(Version language) {
  final era = _Era.of(language);
  final xml = StringBuffer('<templateSet group="$liveTemplatesGroup">\n');
  for (final template in _templates) {
    final body = template.body
        .replaceAll(_constructorSlot, era.constructor)
        .replaceAll(_lateSlot, era.late);
    final description = '${template.description} (${era.label})';
    xml.writeln(
      '  <template name="${template.name}" '
      'value="${escapeXmlAttribute(body)}" '
      'description="${escapeXmlAttribute(description)}" '
      'toReformat="false" toShortenFQNames="true">',
    );
    for (final variable in template.variables) {
      xml.writeln(
        '    <variable name="${variable.name}" '
        'expression="${escapeXmlAttribute(variable.expression)}" '
        'defaultValue="" alwaysStopAt="${variable.alwaysStopAt}" />',
      );
    }
    xml
      ..writeln('    <context>')
      ..writeln('      <option name="DART_TOPLEVEL" value="true" />')
      ..writeln('    </context>')
      ..writeln('  </template>');
  }
  xml.writeln('</templateSet>');
  return xml.toString();
}

String escapeXmlAttribute(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;')
    .replaceAll('\n', '&#10;');
