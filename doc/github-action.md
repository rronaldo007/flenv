# flenv in GitHub Actions

The repository is also a composite action. It installs the Flutter release and the JDK that
`flutter-env.yaml` declares, then runs `flenv create` and `flenv check`. The job fails when the
file is invalid or when `flenv check` finds a failure, before any build starts.

> Status: **UNVERIFIED (no CI run yet)**. Nothing in this page has run on GitHub. The scripts of
> the action are tested locally (`test/action_test.dart`); the GitHub side is not.

## Workflow

```yaml
name: android
on: [pull_request]

permissions:
  contents: read

jobs:
  build:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - id: flenv
        uses: rronaldo007/flenv@<commit sha of v0.5.0> # v0.5.0
        with:
          project: .            # folder holding flutter-env.yaml, "." by default
      - run: flutter build apk --debug
```

Pin the action to the full commit SHA of the tag, as above, not to `@v0.5.0`: a tag can be
moved, a commit cannot.

Outputs: `flutter-version` and `java-version`, the values read from `flutter-env.yaml`, for
example `${{ steps.flenv.outputs.flutter-version }}`.

## What it does

1. Stops unless the runner is Linux: on a runner, flenv looks for JDKs in `/usr/lib/jvm`.
2. Installs Dart 3.14.0 with `dart-lang/setup-dart`, then builds flenv from the action's own
   checkout (`dart pub get --enforce-lockfile`, `dart compile exe`). flenv needs Dart 3.13 or
   newer, while a project on Flutter 3.7.12 ships Dart 2.19.6: a native binary keeps working
   whatever `dart` comes first on `PATH` later. The binary is added to `PATH` for later steps.
3. Reads `flutter-env.yaml` with flenv's own parser (`tool/action_env.dart`), then accepts only
   a stable release number (`3.7.12`) and a Java major between 8 and 99. A channel (`stable`), a
   pre-release, a newline or any other character is refused before anything uses the value.
4. Java: when flenv already finds a JDK of that major in `/usr/lib/jvm` (with `javac`), nothing
   is installed. Otherwise `actions/setup-java` installs Temurin, the action links it as
   `$RUNNER_TEMP/flenv/jdks/java-<major>` and passes that folder to `flenv create --jdk-root`.
   Nothing runs with sudo.
5. Flutter: `subosito/flutter-action` installs the exact release from the stable channel, then
   the action links it as `~/fvm/versions/<version>`, where flenv looks.
6. Runs `flenv create --jdk-root "$RUNNER_TEMP/flenv/jdks"`, then `flenv check`. Their output is printed with GitHub workflow
   commands paused (`::stop-commands::`), so a file in a pull request cannot print fake
   annotations.

Every third-party action is pinned to a full commit SHA. No expression is expanded inside a
script: inputs and outputs reach the scripts through environment variables. The action needs no
secret and does not use `GITHUB_TOKEN` itself; `actions/setup-java` has a `token` input whose
default is the job token, as for any workflow that uses it, so keep `permissions: contents: read`.

## Limits

- Linux x64 runners. ARM runners: UNVERIFIED (no CI run yet).
- Stable Flutter releases only; a channel or a pre-release in `flutter-env.yaml` stops the job.
- The `emulator:` section is validated but ignored: no emulator is created in CI.
- `JAVA_HOME` is not changed by flenv. It is the runner's default, or the JDK setup-java
  installed when that step ran. Gradle does not depend on it: `android/gradle.properties` points
  it to `.flenv/java`.
- No `check-only` input: `.flenv/` is never committed, so on a fresh checkout `flenv check`
  alone always fails on the `java` line. `create` only rebuilds `.flenv/` when
  `flutter-env.yaml`, the `org.gradle.java.home` line and the `.flenv/` entry of `.gitignore`
  are committed.
- The Flutter SDK is downloaded on each run (no cache yet).

## Not verified yet

UNVERIFIED (no CI run yet), each one checked by the first real run:

- that GitHub-hosted Ubuntu runners preinstall Temurin 8, 11, 17 and 21 under
  `/usr/lib/jvm/temurin-<major>-jdk-amd64` (read in the runner-images documentation, from
  memory). The action does not depend on it: flenv's own search decides, setup-java covers the
  rest;
- the output names `path` (setup-java) and `CACHE-PATH` (flutter-action); the scripts check that
  `bin/javac` and `bin/flutter` exist there and stop with a clear message otherwise;
- `if:` on composite steps, and the runner honoring `::stop-commands::`;
- `dart pub get --enforce-lockfile` on the runner (`pubspec.lock` is committed).
