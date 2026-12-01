## 0.2.1

- Declare the `flenv` executable, so that `dart pub global activate` creates the `flenv` command.

## 0.2.0

- `source .flenv/bin/activate` and `deactivate`: the project's Flutter, Dart and Java in the terminal, with a `(flenv)` prompt.

## 0.1.0

- `flenv create`: writes `flutter-env.yaml` when missing (Flutter from `.fvmrc`, Java from the Gradle wrapper and the Android Gradle Plugin), then gives Gradle the project's Java through `.flenv/java` and a relative `org.gradle.java.home`.
