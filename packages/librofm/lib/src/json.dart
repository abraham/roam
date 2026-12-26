import 'exceptions.dart';

typedef Json = Map<String, Object?>;

/// Reads required values, which throw when they are missing or malformed, and
/// optional ones, which are null instead.
extension JsonReader on Json {
  Never _fail(String key) => throw LibroFmFormatException('"$key" is invalid');

  /// Libro.fm sends some IDs as numbers.
  String id(String key) => switch (this[key]) {
    final String value when value.isNotEmpty => value,
    final int value => '$value',
    _ => _fail(key),
  };

  String string(String key) => optionalString(key) ?? _fail(key);

  int integer(String key) => optionalInt(key) ?? _fail(key);

  Json object(String key) => optionalObject(key) ?? _fail(key);

  List<Json> objects(String key) => switch (this[key]) {
    final List<Object?> values when values.every((v) => v is Json) =>
      values.cast<Json>(),
    _ => _fail(key),
  };

  Uri secureUrl(String key) {
    final url = Uri.tryParse(string(key));
    return url != null && url.isScheme('https') && url.host.isNotEmpty
        ? url
        : _fail(key);
  }

  /// Null only when the value is missing. Throws when [read] can't read it, for
  /// values that must not be mistaken for missing ones.
  T? checked<T extends Object>(String key, T? Function(String key) read) =>
      this[key] == null ? null : read(key) ?? _fail(key);

  String? optionalString(String key) => switch (this[key]) {
    final String value when value.isNotEmpty => value,
    _ => null,
  };

  num? optionalNumber(String key) => switch (this[key]) {
    final num value => value,
    final String value => num.tryParse(value),
    _ => null,
  };

  int? optionalInt(String key) => switch (this[key]) {
    final int value => value,
    _ => null,
  };

  bool? optionalBool(String key) => switch (this[key]) {
    final bool value => value,
    _ => null,
  };

  /// Dates without a time zone are taken to be UTC.
  DateTime? optionalDate(String key) {
    final value = optionalString(key) ?? '';
    final date = DateTime.tryParse(value);
    if (date == null || date.isUtc) return date;
    return DateTime.tryParse('${value}Z') ?? DateTime.tryParse('${value}T00Z');
  }

  Duration? optionalSeconds(String key) => switch (optionalNumber(key)) {
    final value? when value.isFinite => Duration(
      milliseconds: (value * 1000).round(),
    ),
    _ => null,
  };

  Json? optionalObject(String key) => switch (this[key]) {
    final Json value => value,
    _ => null,
  };

  List<String> strings(String key) => switch (this[key]) {
    final List<Object?> values => List.unmodifiable(values.whereType<String>()),
    _ => const [],
  };
}
