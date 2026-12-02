# flenv

Like Python's `venv`, for the toolchain of a Flutter project: the Flutter SDK, Dart, and the
Java that runs Gradle.

```
$ flenv create                     # once per project, like: python -m venv .venv
$ source .flenv/bin/activate
(flenv) $ flutter --version        # Flutter 3.7.12, the project's version
(flenv) $ java -version            # 11, the project's Java
(flenv) $ deactivate
$
```

## 1. Install flenv (once per machine)

You need:

- [fvm](https://fvm.app), which installs the Flutter versions;
- a recent Flutter as your global SDK, 3.47 or newer (it brings Dart 3.13 or newer).
  `dart --version` should print 3.13 or more;
- the JDK your projects need, for example `sudo apt install openjdk-11-jdk` on Linux. On
  macOS, a JDK package installed in `/Library/Java/JavaVirtualMachines`, or
  `brew install openjdk@11`.

Install flenv with that global `dart`:

```sh
dart pub global activate --source git https://github.com/rronaldo007/flenv
```

If `flenv` is not found afterwards, add the pub folder to your `PATH` in `~/.zshrc` or
`~/.bashrc`, then open a new terminal:

```sh
export PATH="$PATH:$HOME/.pub-cache/bin"
```

Check it:

```sh
flenv --help
```

## 2. Set up a project (once per project)

Go to the project and pin its Flutter version with fvm, if it is not done yet. This writes
`.fvmrc`, which flenv reads:

```sh
cd my_flutter_app
fvm use 3.7.12
```

Then create the environment:

```sh
flenv create
```

```
flutter 3.7.12: from .fvmrc
java 11: Gradle 7.0.2 runs on Java 8 to 16, Android Gradle Plugin 7.0.1 needs Java 11 or newer; lowest LTS that fits
java 11: .flenv/java -> /usr/lib/jvm/java-11-openjdk-amd64
changed: flutter-env.yaml, .flenv/java, android/gradle.properties, .gitignore, .flenv/bin/activate
commit: flutter-env.yaml, android/gradle.properties, .gitignore
activate: source .flenv/bin/activate
```

Line by line:

1. the Flutter version, read from `.fvmrc`;
2. the Java version, and why: the lowest LTS that the project's Gradle and Android Gradle
   Plugin both accept;
3. the JDK found on this machine for that version;
4. every file it wrote;
5. the files to commit, so that the next person gets the same environment;
6. how to activate it.

Commit those files:

```sh
git add flutter-env.yaml android/gradle.properties .gitignore
git commit -m "Pin the toolchain with flenv"
```

Running `flenv create` again changes nothing and says `already set up, nothing changed`.

It may also print `recommendation:` lines: problems your next build would hit, each with the
file to change. They are measured against the Flutter version the project declares, never your
global one. For Gradle, the Android Gradle Plugin and Kotlin, flenv reads the minimum versions
in that Flutter SDK itself (`DependencyVersionChecker.kt`), so a Flutter 3.7 project is never
told to upgrade to something only Flutter 3.50 needs:

```
recommendation: Flutter 3.50.0 will soon drop Gradle 9.3.1: upgrade it to 9.5.0 or newer in android/gradle/wrapper/gradle-wrapper.properties
```

It also checks that the Dart shipped with the declared Flutter satisfies `environment.sdk` in
`pubspec.yaml`, and that `flutter-env.yaml` does not give Java an older version than the one
the app compiles to.

## 3. Activate it (in each new terminal)

```sh
source .flenv/bin/activate
```

The prompt starts with `(flenv)`. In this terminal, `flutter`, `dart` and `java` are now the
project's, and `JAVA_HOME` points to the project's JDK:

```
(flenv) $ flutter --version
Flutter 3.7.12 • channel stable • https://github.com/flutter/flutter.git
(flenv) $ dart --version
Dart SDK version: 2.19.6 (stable) (Tue Mar 28 13:41:04 2023 +0000) on "linux_x64"
(flenv) $ java -version
openjdk version "11.0.33.1" 2026-11-17
```

To leave it:

```sh
deactivate
```

Everything comes back as it was: your global Flutter, your system Java, your prompt.

If a Python virtual environment is active, deactivate it first: both use the `deactivate`
command. Set `FLENV_DISABLE_PROMPT=1` if you do not want the `(flenv)` prefix.

### With Starship

If your prompt is [Starship](https://starship.rs), show flenv inside the Starship bar instead.
`activate` exports `FLENV_PROJECT`, and Starship's `env_var` module displays it only while it is
set. Add this to `~/.config/starship.toml`:

```toml
[env_var.FLENV_PROJECT]
format = '[\(flenv\) ]($style)'
style = "bold green"
```

The backslashes matter: in a Starship format, bare parentheses are a conditional group.

With Starship's default prompt, that is enough. If your `starship.toml` has its own `format`,
also put `${env_var.FLENV_PROJECT}` where you want it, for example next to `$python`.

Then turn off flenv's own prefix, so that `(flenv)` is not shown twice, in `~/.zshrc` or
`~/.bashrc`:

```sh
export FLENV_DISABLE_PROMPT=1
```

## 4. Run and build

In an activated terminal:

```sh
flutter run
flutter build apk
```

Android Studio does not need any activation. Point it at the project's Flutter once
(Settings > Languages & Frameworks > Flutter > Flutter SDK path, for example
`~/fvm/versions/3.7.12`), then press Run. Gradle reads the Java from
`android/gradle.properties` on its own.

## 5. Check it (any time, and in CI)

```sh
flenv check
```

```
ok    flutter  3.7.12 installed by fvm
ok    fvm      .fvmrc agrees: 3.7.12
ok    dart     2.19.6 satisfies >=2.1.0 <3.0.0
ok    java     11 -> /usr/lib/jvm/java-11-openjdk-amd64
ok    gradle   runs on Java 11 from android/gradle.properties (.flenv/java)
ok    window   Java 11: Gradle 7.0.2 runs on Java 8 to 16, Android Gradle Plugin 7.0.1 needs Java 11 or newer
ok    packages 19 packages checked: all fit Dart 2.19.6 and Flutter 3.7.12; not checked: 3 sdk
warn  ide      Dart language 2.1: the Flutter plugin templates stless, stful and stanim write super.key, which needs 2.17
               fix: flenv templates
```

One line per layer, read-only: it never writes anything. Each failure comes with the command
that fixes it:

```
fail  gradle   /home/you/.gradle/gradle.properties overrides the project: Gradle runs on /usr/lib/jvm/java-21-openjdk-amd64
               fix: remove org.gradle.java.home from /home/you/.gradle/gradle.properties
```

- `ok`: fine. `warn` and `advice`: works today, worth fixing (for example a `.fvmrc` on the
  moving `stable` channel, or a Gradle version the declared Flutter will soon drop).
- `skip`: flenv could not read that layer (a version catalog, for example) and says so instead
  of guessing.
- `fail`: the build would break. `flenv check` then exits with code 1, so a CI step can run it
  before building.

The `packages` line reads `pubspec.lock` and your pub cache. It fails when the locked
packages need another Dart or Flutter than the one `flutter-env.yaml` declares, and names
them, direct dependencies first. Packages from git, a path or the Flutter SDK, and packages
missing from the pub cache, are counted as not checked, never guessed. A channel such as
`stable` is skipped: pin a version to check the packages.

## In GitHub Actions

flenv is also a GitHub Action: it installs the Flutter release and the JDK of
`flutter-env.yaml`, runs `flenv create`, then `flenv check`, and fails the job before the
build when something is wrong.

```yaml
- uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
- uses: rronaldo007/flenv@<commit SHA of the release tag> # v0.5.0
  with:
    project: .
- run: flutter build apk --debug
```

Pin it to the commit SHA of a release tag, not to the tag itself. Linux runners and stable
Flutter releases only. It has not run on GitHub yet. Details and limits:
[doc/github-action.md](doc/github-action.md).

## Someone clones the project

`flutter-env.yaml` is already committed, so they only rebuild the local part:

```sh
git clone <your project>
cd <your project>
fvm install
flenv create
source .flenv/bin/activate
```

`flenv create` reads the committed `flutter-env.yaml`, links their own JDK and writes nothing
they need to commit.

## Change a version

Edit `flutter-env.yaml`, for example `java: 17`, then run `flenv create` again and activate
again. flenv never rewrites an existing `flutter-env.yaml` by itself.

## An emulator (optional)

Declare the Android emulator the project runs on:

```yaml
flutter: 3.7.12
java: 11
emulator:
  name: mi_card_api_29
  image: "system-images;android-29;google_apis;x86_64"
  device: pixel_3a   # optional, an avdmanager device id
```

`flenv check` warns, but does not fail, when the system image or the emulator (AVD) is
missing, since you can build without one, and prints the exact `sdkmanager` and
`avdmanager` commands. In a terminal, `flenv create` asks once before installing the image
and creating the AVD; otherwise it only prints the commands. The tools come from the
Android SDK command-line tools: `ANDROID_HOME`, else `~/Android/Sdk` on Linux and
`~/Library/Android/sdk` on macOS.
AVDs are looked up where avdmanager puts them: `ANDROID_AVD_HOME`, then
`ANDROID_USER_HOME/avd`, then `~/.android/avd`.

## Widget templates for older Dart

Android Studio's Flutter plugin expands `stless`, `stful` and `stanim` into code with
`const MyWidget({super.key});`. Super parameters need Dart language 2.17, and a project's
language is the lower bound of `environment.sdk` in `pubspec.yaml`: on an older project (for
example `sdk: ">=2.1.0 <3.0.0"`) the new widget does not compile, and `flenv check` says so
on an `ide` line.

`flenv templates` prints the same three templates, rewritten for the project:

| Language (sdk lower bound) | Constructor                                 |
|----------------------------|---------------------------------------------|
| before 2.12                | `const Demo({Key key}) : super(key: key);`  |
| 2.12 to 2.16               | `const Demo({Key? key}) : super(key: key);` |
| 2.17 and later             | `const Demo({super.key});` (the plugin's)   |

It writes nothing. To use them, save the output as an XML file in the `templates` folder of
Android Studio's configuration folder, with Android Studio closed. Live templates belong to
Android Studio, not to the project, so they then show in every project next to the plugin's;
their description names the Dart era. This last step has not been tried yet.

## What flenv creates

```
my_flutter_app/
├── flutter-env.yaml            committed: flutter and java versions
├── android/gradle.properties   committed: org.gradle.java.home=../.flenv/java
├── .gitignore                  committed: .flenv/
└── .flenv/                     never committed, rebuilt on each machine
    ├── java -> /usr/lib/jvm/java-11-openjdk-amd64
    └── bin/activate
```

| Python                   | flenv                          |
|--------------------------|--------------------------------|
| `requirements.txt`       | `flutter-env.yaml`             |
| `.venv/`                 | `.flenv/`                      |
| `python -m venv .venv`   | `flenv create`                 |
| `source .venv/bin/activate` | `source .flenv/bin/activate` |
| `deactivate`             | `deactivate`                   |

To remove flenv from a project, delete the `.flenv/` folder, `flutter-env.yaml` and the
`org.gradle.java.home` line of `android/gradle.properties`.

## When flenv asks you something

In a terminal, `flenv create` asks instead of failing:

- when it cannot deduce the Java version (a Gradle or plugin version it does not know, a
  version catalog), it proposes the version the project compiles to:

  ```
  Java version to use [17]:
  ```

  Press Enter to accept, or type another major version.
- when the JDK is missing, it shows the exact command and runs it only if you answer yes
  (the default is no):

  ```
  flenv: only a Java 17 runtime is installed (/usr/lib/jvm/java-17-openjdk-amd64), without a compiler; install the JDK: sudo apt install openjdk-17-jdk
  Run "sudo apt install openjdk-17-jdk" now? [y/N]
  ```

  Then it checks that the JDK really has its compiler before going on.

Nothing is written to the project until the JDK is there. Without a terminal (CI, scripts),
nothing is asked: flenv stops with the message, and you pass `--java` or install the JDK
yourself.

## When flenv stops or warns

| Message                                              | What to do                                    |
|------------------------------------------------------|-----------------------------------------------|
| `cannot tell the Flutter version`                    | `fvm use <version>`, or `flenv create --flutter 3.7.12` |
| `cannot choose a Java version`                       | `flenv create --java 17`                      |
| `no Java 11 JDK found`                               | Linux: `sudo apt install openjdk-11-jdk`; macOS: `brew install openjdk@11` or a JDK package |
| `only a Java 17 runtime is installed`                | Linux: `sudo apt install openjdk-17-jdk`; macOS: `brew install openjdk@17` (a runtime has no compiler) |
| `Flutter 3.7.12 is not installed`                    | `fvm install 3.7.12`                          |
| `... gradle.properties sets org.gradle.java.home`    | remove that line from `~/.gradle/gradle.properties`, it overrides every project |
| `a Python virtual environment is active`             | run `deactivate`, then activate flenv         |

flenv downloads nothing without your yes and never guesses: when it is not sure, it asks or
stops. A JDK or an emulator image is installed only through the command it shows you, after
your yes.
How it decides, and what was tested: [doc/how-it-works.md](doc/how-it-works.md).

## Security

flenv treats a freshly cloned project as untrusted: it refuses to write through symbolic
links, refuses versions that do not look like versions, and runs `sudo apt` and `brew` only
by absolute path, never `sudo brew`, and only after your yes. Two rules for you: run
`flenv create` before sourcing any `.flenv/bin/activate`, and read an unknown project
before building it. Details, and how to report a vulnerability: [SECURITY.md](SECURITY.md).

## Limits

- Linux: JDKs are looked up in `/usr/lib/jvm`.
- macOS (Java and Android, not iOS): proven by unit tests only, not yet on a Mac. JDKs are
  looked up in `/Library/Java/JavaVirtualMachines`, `~/Library/Java/JavaVirtualMachines`,
  `/opt/homebrew/opt` and `/usr/local/opt`. Homebrew has `openjdk@11`, `@17`, `@21` and
  `@25` (`@8` on Intel only), but may have to build them from source on older macOS
  versions: a JDK package (Temurin, Zulu) installed in `/Library/Java/JavaVirtualMachines`
  is the safer route.
- bash and zsh for `activate`.
- A Gradle version catalog (`libs.versions.toml`) is not read yet: `flenv check` skips that
  layer and says so.

## Roadmap

- More Gradle and plugin versions, Kotlin, Android SDK components.
- macOS tested on a real Mac, then iOS.

## Development

```sh
dart pub get
dart test
dart analyze
```

## License

MIT, see [LICENSE](LICENSE).
