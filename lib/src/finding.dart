sealed class Finding<T> {
  const Finding();
}

class Known<T> extends Finding<T> {
  const Known(this.value, {required this.origin});

  final T value;

  /// Where the value was read, e.g. `android/gradle/wrapper/gradle-wrapper.properties`.
  final String origin;
}

class Unknown<T> extends Finding<T> {
  const Unknown(this.reason);

  final String reason;
}
