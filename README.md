# flenv

Like Python's `venv`, for the toolchain of a Flutter project.

```sh
dart pub global activate --source git https://github.com/rronaldo007/flenv
cd my_flutter_app
flenv create
fvm flutter run
```

No activate step: Gradle finds the project's Java through `android/gradle.properties`.

## What `flenv create` does

The first time, it writes `flutter-env.yaml`, the project's toolchain. Commit it, like a
`requirements.txt`:

```yaml
flutter: 3.7.12
java: 11
```

Then, every time (and for anyone who clones the project), it links `.flenv/java` to a matching
JDK installed on the machine and points Gradle at it. `.flenv/` is git-ignored, like `.venv/`.

```
$ flenv create
flutter 3.7.12: from .fvmrc
java 11: Gradle 7.0.2 runs on Java 16 at most, Android Gradle Plugin 7.0.1 needs Java 11 or newer
java 11: .flenv/java -> /usr/lib/jvm/java-11-openjdk-amd64
changed: flutter-env.yaml, .flenv/java, android/gradle.properties, .gitignore
commit: flutter-env.yaml, android/gradle.properties, .gitignore
```

Run it again and it says `already set up, nothing changed`.

| Python                  | flenv                         |
|-------------------------|-------------------------------|
| `requirements.txt`      | `flutter-env.yaml`, committed |
| `.venv/`                | `.flenv/`, git-ignored        |
| `python -m venv .venv`  | `flenv create`                |

## When flenv asks you something

- It cannot tell the Flutter version: run `fvm use <version>` in the project, or
  `flenv create --flutter 3.7.12`.
- It cannot choose a Java version (a Gradle or plugin version it does not know yet):
  `flenv create --java 17`.
- The JDK is not installed: it prints the command, for example
  `sudo apt install openjdk-11-jdk`.

flenv never downloads anything and never guesses. An existing `flutter-env.yaml` is never
rewritten: edit it by hand, then run `flenv create` again.

## Why

Old Flutter projects break on new machines long before your code is compiled:

```
Unsupported class file major version 65
```

Here Gradle 7.0.2 was started with Java 21, and it only runs on Java 16 or older. The usual
fixes are global (switch the system Java, edit `~/.gradle/gradle.properties`) and break your
other projects. flenv keeps the fix inside the project, with a relative path that works on
every machine. Details and test results: [doc/how-it-works.md](doc/how-it-works.md).

## Requirements

- Dart 3.13 or newer, i.e. Flutter 3.47 or newer as your global SDK (tested with Dart 3.14,
  Flutter 3.50). Install flenv with that global `dart`, not with the project's: inside a
  Flutter 3.7 project, `fvm dart` is Dart 2.19. Make sure `~/.pub-cache/bin` is on your `PATH`,
  as `dart pub global activate` reminds you.
- [fvm](https://fvm.app) for the Flutter SDK itself.
- Linux for now: JDKs are looked up in `/usr/lib/jvm`.

## Roadmap

- `flenv check`: a read-only report across the toolchain (Dart against `pubspec.yaml`, the
  Java Gradle will really use and why, the Java range allowed by Gradle and the Android Gradle
  Plugin), each problem with the command that fixes it.
- More Gradle and plugin versions in the table, Kotlin, Android SDK components.
- macOS, then iOS.
- A CI action that sets up the same environment from `flutter-env.yaml`.

## Development

```sh
dart pub get
dart test
dart analyze
```

## License

MIT, see [LICENSE](LICENSE).
