/// Where the Java that runs Gradle comes from, strongest first.
enum JavaSource {
  gradleOpts,
  javaOpts,
  userGradleProperties,
  projectGradleProperties,
  flutterInjected,
  javaHomeVariable,
  path,
}

/// What `flutter` itself passes to gradlew as JAVA_HOME.
sealed class FlutterJavaInjection {
  const FlutterJavaInjection();
}

class NoInjection extends FlutterJavaInjection {
  const NoInjection();
}

class InjectedJavaHome extends FlutterJavaInjection {
  const InjectedJavaHome(this.javaHome);

  final String javaHome;
}

class UnknownInjection extends FlutterJavaInjection {
  const UnknownInjection(this.reason);

  final String reason;
}

class JavaResolution {
  const JavaResolution({
    this.source,
    this.declaredValue,
    this.javaHome,
    this.major,
    this.problem,
  });

  /// Null when flenv cannot tell which source wins.
  final JavaSource? source;

  /// The value as written in its source, before resolution.
  final String? declaredValue;

  /// Absolute and normalized, symlinks kept as written.
  final String? javaHome;

  final int? major;

  /// Why Gradle would refuse this Java, or why the source is unknown.
  final String? problem;

  bool get isKnown => source != null;
}
