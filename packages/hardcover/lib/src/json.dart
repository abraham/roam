import 'exceptions.dart';

typedef Json = Map<String, Object?>;

/// Reads required values, which throw when they are missing or malformed, and
/// optional ones, which are null instead.
extension JsonReader on Json {
  Never _fail(String key) =>
      throw HardcoverFormatException('"$key" is invalid');

  String string(String key) => optionalString(key) ?? _fail(key);

  int integer(String key) => optionalInt(key) ?? _fail(key);

  List<Json> objects(String key) => switch (this[key]) {
    final List<Object?> values when values.every((v) => v is Json) =>
      values.cast<Json>(),
    _ => _fail(key),
  };

  String? optionalString(String key) => switch (this[key]) {
    final String value when value.isNotEmpty => value,
    _ => null,
  };

  int? optionalInt(String key) => switch (this[key]) {
    final int value => value,
    _ => null,
  };

  double? optionalDouble(String key) => switch (this[key]) {
    final num value => value.toDouble(),
    _ => null,
  };

  /// A day without a time, such as `2026-01-31`, in UTC.
  DateTime? optionalDay(String key) => switch (optionalString(key)) {
    final value? => DateTime.tryParse('${value}T00Z'),
    null => null,
  };

  Uri? optionalSecureUrl(String key) {
    final url = Uri.tryParse(optionalString(key) ?? '');
    return url != null && url.isScheme('https') && url.host.isNotEmpty
        ? url
        : null;
  }

  Json? optionalObject(String key) => switch (this[key]) {
    final Json value => value,
    _ => null,
  };
}
