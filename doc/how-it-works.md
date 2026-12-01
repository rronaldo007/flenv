# How flenv works

## Choosing the Java version

When `flutter-env.yaml` is missing, `flenv create` reads the project's Gradle wrapper
(`android/gradle/wrapper/gradle-wrapper.properties`) and Android Gradle Plugin version
(`android/build.gradle`, `android/settings.gradle`, or their `.kts` versions). Gradle sets the
range of Java it can run on, the plugin sets the lowest it accepts, and flenv picks the
**lowest** LTS (8, 11, 17, 21, 25) that fits both. That is the version the plugin documents
as required, and usually the one the project compiles to.

The table covers Gradle 7.0 to 9.9 and the Android Gradle Plugin 7.0 to 9.5, each row with its
source, and a row is marked as proven only when a real build confirmed it (`lib/src/tables.dart`).
A version outside the table, or a plugin version flenv cannot read (a variable, a version
catalog), stops `flenv create` with a request for `--java`, instead of a guess.

## How Gradle picks its Java

This order was read in the Gradle 7.0.2 sources (`LayoutToPropertiesConverter`,
`JavaHomeOption`). The project line, `JAVA_HOME` and `PATH` cases were also checked with real
builds. Strongest first:

1. `-Dorg.gradle.java.home=...` in `JAVA_OPTS` or `GRADLE_OPTS` (`gradlew` passes `GRADLE_OPTS`
   last);
2. `org.gradle.java.home` in `~/.gradle/gradle.properties` (or `$GRADLE_USER_HOME`);
3. `org.gradle.java.home` in the project's `android/gradle.properties`;
4. only if none of the above is set: the `JAVA_HOME` that `flutter` passes to Gradle, then
   `JAVA_HOME`, then the `java` found on `PATH`.

Two consequences:

- A machine-wide setting in `~/.gradle/gradle.properties` silently beats every project.
  `flenv create` warns about it.
- A relative value is resolved from the directory Gradle is started in. `flutter` starts
  `android/gradlew` from `android/`, so `../.flenv/java` means `<project>/.flenv/java`. If the
  link is missing, Gradle stops with `Java home supplied is invalid` instead of picking another
  Java behind your back.

Recent Flutter versions prefer the JDK bundled with Android Studio over `JAVA_HOME`. Flutter
3.7.x on Linux does not find the one shipped with Android Studio 2026 and falls back to
`JAVA_HOME`, then `PATH`. Either way Flutter only sets the `JAVA_HOME` variable (read in the
Flutter tools sources), which the `android/gradle.properties` line overrides.

## What `flenv create` changes

- `flutter-env.yaml`: written only when missing.
- `.flenv/java`: a symlink to the JDK, replaced if it points elsewhere. A real directory there
  is never touched.
- `android/gradle.properties`: `org.gradle.java.home=../.flenv/java`, replacing any existing
  line instead of adding a second one.
- `.gitignore`: `.flenv/` added once.
- `.flenv/bin/activate`: a script to `source` in bash or zsh. It puts `.flenv/java/bin` and the
  declared Flutter's `bin` (from fvm) first on `PATH`, sets `JAVA_HOME`, prefixes the prompt
  with `(flenv)`, and defines `deactivate`, which restores all of them. Like a venv, it holds
  absolute paths of this machine, which is why `.flenv/` is never committed.

The JDK is chosen by running each candidate's `bin/java -version`, never by its folder name,
and it must have `bin/javac`. A Java runtime without a compiler (on Ubuntu, `openjdk-17-jre`
without `openjdk-17-jdk`) runs Gradle but fails the build with `does not provide the required
capabilities: [JAVA_COMPILER]`, so flenv refuses it and names the JDK package to install.

## Tested

Version 0.1, Linux. An old Flutter project (Flutter 3.7.12, Gradle 7.0.2, Android Gradle
Plugin 7.0.1), built with `fvm flutter build apk --debug` from the terminal, `JAVA_HOME` unset
and Java 21 as the system default:

| Setup                                  | Result                                           |
|----------------------------------------|--------------------------------------------------|
| no `org.gradle.java.home`              | fails, `Unsupported class file major version 65` |
| `../.flenv/java` line, link missing    | fails, `Java home supplied is invalid`           |
| after `flenv create`                   | builds                                           |

The same project was then run from Android Studio 2026.2.2, which starts the same `flutter run`:

| Setup                                  | Result                                           |
|----------------------------------------|--------------------------------------------------|
| no `org.gradle.java.home`              | fails, `Unsupported class file major version 65` |
| after `flenv create`                   | builds and runs on the emulator; the Gradle daemon runs on `.flenv/java` |

Gradle caches compiled build scripts. A build that passed once can pass again with the wrong
Java until a `.gradle` file changes, so each case above was run after editing the build
scripts.

## Limitations

- Linux only for now.
- Groovy build scripts only. Kotlin DSL (`*.gradle.kts`) is reported as unknown, never guessed.
- A `-D` flag passed directly on the `gradlew` command line beats everything and is not
  detected.

## Tests

The tests never run Gradle, Flutter or a real JDK. Every input (environment variables, home
directory, JDK probe) is injected, and the fixtures under `test/fixtures/` are the Android files
of a real Flutter course project from 2019 (Gradle 7.0.2, Android Gradle Plugin 7.0.1).
They are stored with a `.fixture` suffix so that IDEs do not try to import or build them;
`test/support/fixture.dart` copies them under their real names for each test.
