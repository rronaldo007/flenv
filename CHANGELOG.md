## Unreleased

- `flenv check` adds a `packages` line: the packages locked in `pubspec.lock`, read from the pub cache, against the Dart and Flutter that `flutter-env.yaml` declares, naming the ones that do not fit.
- Optional `emulator:` in `flutter-env.yaml` (AVD name, system image, device). `flenv check` warns when the system image or the AVD is missing and gives the commands; in a terminal, `flenv create` offers to create it and runs the SDK tools only after your yes.
- macOS: JDKs are looked up in `/Library/Java/JavaVirtualMachines`, `~/Library/Java/JavaVirtualMachines` and Homebrew's `opt` folders, and `brew install openjdk@<major>` is offered, by absolute path and never with sudo. Proven by unit tests only, not yet on a Mac.
- `flenv templates` prints Android Studio's `stless`, `stful` and `stanim` templates rewritten for the project's Dart language version, and `flenv check` warns (`ide`) below Dart 2.17, where the plugin's templates do not compile.
- GitHub Action (`action.yml`): installs the Flutter release and the JDK of `flutter-env.yaml`, then runs `flenv create` and `flenv check`. Not run on GitHub yet. `flenv create --jdk-root <dir>` adds a folder to search for JDKs.

## 0.4.1

- `flenv check` warns when `flutter-env.yaml` declares a channel (`stable`, `beta`...), which moves with each Flutter release, and gives the version to pin.

## 0.4.0

- `flenv check`: a read-only report, one line per layer (Flutter, fvm, Dart, Java, Gradle, the Java window of Gradle and the Android Gradle Plugin, advice), each failure with the command that fixes it. Exits with 1 when something fails.

## 0.3.0

- Reads the Android Gradle Plugin version from Kotlin DSL scripts (`.kts`).
- Java table from Gradle 7.0 to 9.9 and the Android Gradle Plugin 7.0 to 9.5; picks the lowest LTS both accept.
- A channel in `.fvmrc` (`stable`...) is written as its real version, with a hint to pin it.
- Requires a JDK with `javac`: a Java runtime alone is refused, with the package to install.
- In a terminal, asks for the Java version when it cannot deduce it, and offers `sudo apt install openjdk-<major>-jdk`, run only on yes.
- Refuses to write through symbolic links, refuses forged versions, runs apt by absolute path, warns about a committed `.flenv/`. See SECURITY.md.
- `recommendation:` lines: Gradle, Android Gradle Plugin, Kotlin and Java checked against the minimums of the declared Flutter, Dart against `pubspec.yaml`.

## 0.2.1

- Declare the `flenv` executable, so that `dart pub global activate` creates the `flenv` command.

## 0.2.0

- `source .flenv/bin/activate` and `deactivate`: the project's Flutter, Dart and Java in the terminal, with a `(flenv)` prompt.

## 0.1.0

- `flenv create`: writes `flutter-env.yaml` when missing (Flutter from `.fvmrc`, Java from the Gradle wrapper and the Android Gradle Plugin), then gives Gradle the project's Java through `.flenv/java` and a relative `org.gradle.java.home`.
