import 'dart:io';

import 'package:path/path.dart' as p;

import 'safe_write.dart';

const activatePath = '.flenv/bin/activate';

String shellQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

String activateScript({
  required String projectRoot,
  required String flutterSdk,
}) {
  final project = shellQuote(projectRoot);
  final flutterBin = shellQuote(p.join(flutterSdk, 'bin'));
  return '''
# Created by flenv. Use it with: source $activatePath
# It cannot be run directly.

if [ -n "\${VIRTUAL_ENV:-}" ] && [ -z "\${FLENV_PROJECT:-}" ] ; then
    echo "flenv: a Python virtual environment is active, run deactivate first" >&2
    return 1
fi

deactivate () {
    if [ -n "\${FLENV_PROJECT:-}" ] ; then
        PATH="\$_FLENV_OLD_PATH"
        export PATH
        if [ -n "\${_FLENV_HAD_JAVA_HOME:-}" ] ; then
            JAVA_HOME="\$_FLENV_OLD_JAVA_HOME"
            export JAVA_HOME
        else
            unset JAVA_HOME
        fi
        if [ -n "\${_FLENV_PROMPT_SET:-}" ] ; then
            PS1="\$_FLENV_OLD_PS1"
        fi
        unset FLENV_PROJECT _FLENV_OLD_PATH _FLENV_OLD_JAVA_HOME _FLENV_HAD_JAVA_HOME
        unset _FLENV_OLD_PS1 _FLENV_PROMPT_SET
        hash -r 2> /dev/null
    fi
    if [ ! "\${1:-}" = "nondestructive" ] ; then
        unset -f deactivate
    fi
}

deactivate nondestructive

FLENV_PROJECT=$project
export FLENV_PROJECT

_FLENV_OLD_PATH="\$PATH"
PATH="\$FLENV_PROJECT/.flenv/java/bin:"$flutterBin":\$PATH"
export PATH

if [ -n "\${JAVA_HOME+x}" ] ; then
    _FLENV_HAD_JAVA_HOME=1
    _FLENV_OLD_JAVA_HOME="\$JAVA_HOME"
fi
JAVA_HOME="\$FLENV_PROJECT/.flenv/java"
export JAVA_HOME

if [ -z "\${FLENV_DISABLE_PROMPT:-}" ] ; then
    _FLENV_PROMPT_SET=1
    _FLENV_OLD_PS1="\${PS1:-}"
    PS1="(flenv) \${PS1:-}"
fi

hash -r 2> /dev/null
''';
}

/// Returns true when the file was created or changed.
bool writeActivate(String projectRoot, String script) {
  ensureNoLink(projectRoot, activatePath);
  final file = File(p.join(projectRoot, activatePath));
  if (file.existsSync() && file.readAsStringSync() == script) return false;
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(script);
  return true;
}
