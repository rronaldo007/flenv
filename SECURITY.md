# Security

## Reporting a vulnerability

Please use **Report a vulnerability** in the Security tab of this repository (private
vulnerability reporting). Do not open a public issue for a security problem.

## What flenv protects you from

flenv is often run on projects you just cloned, so it treats the project's files as untrusted.

- **Symbolic links in a cloned project.** flenv refuses to write `flutter-env.yaml`,
  `android/gradle.properties`, `.gitignore` or anything under `.flenv/` when that path, or one
  of its folders, is a symbolic link. Otherwise a project could make flenv overwrite a file
  outside it, such as your shell configuration. Every target is checked before the first
  write, so a refused run changes nothing.
- **Forged versions.** `flutter` in `flutter-env.yaml`, in `.fvmrc` or in `--flutter` must look
  like a version or a channel name (`3.7.12`, `3.10.0-1.0.pre`, `stable`), and `java` must be a
  major version between 8 and 99. Anything else is refused before it can reach the `activate`
  script or a command flenv prints.
- **Installing a JDK.** flenv only offers `openjdk-<major>-jdk` (`openjdk@<major>` on macOS),
  shows the exact command first, defaults to no, and runs `/usr/bin/sudo /usr/bin/apt` by
  absolute path. On macOS it runs Homebrew by absolute path (`/opt/homebrew/bin/brew`, then
  `/usr/local/bin/brew`), never with sudo. A tampered `PATH` cannot put a fake `sudo` or
  `brew` in front of it.
- **Locked packages.** `flenv check` uses the names and versions of `pubspec.lock` only to
  find their `pubspec.yaml` in your pub cache. A name or a version of any other shape is
  counted as not checked, so a lock file cannot make flenv read outside the cache.
- **Emulator values.** `name`, `image` and `device` under `emulator:` in `flutter-env.yaml`
  must have the shape of an AVD name, a system image and a device id. sdkmanager and
  avdmanager run by absolute path under your Android SDK, with an argument list (no shell),
  and only after your yes.
- **The GitHub Action.** Third-party actions are pinned to full commit SHAs, no expression
  is expanded inside a script, nothing runs with sudo, and GitHub workflow commands are
  paused while flenv prints the project's values.
- **A committed `.flenv/`.** `flenv create` warns when `.flenv/` is tracked by git and always
  rewrites `.flenv/bin/activate` with its own content.

## What flenv does not protect you from

- **Building an untrusted project runs its code.** Gradle scripts, the Gradle wrapper and
  plugins all execute on your machine. Read a project before you build it, and check its
  `gradle-wrapper.jar` (for example with Gradle's wrapper validation).
- **An `activate` script you did not create.** Never `source .flenv/bin/activate` in a project
  you just cloned: run `flenv create` first, which writes its own.

## Installing flenv

flenv is installed from this repository's source. Prefer a release tag over the moving
`main` branch:

```sh
dart pub global activate --source git https://github.com/rronaldo007/flenv --git-ref <tag>
```
