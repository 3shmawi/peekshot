import 'package:peekshot_link/src/errors.dart';

/// Reads untrusted JSON: a wrong type, a missing key or a value out of range
/// is a [LinkFormatException], never a crash later on.
extension type JsonReader(Map<String, dynamic> _map) {
  static JsonReader of(Object? value, String what) {
    if (value is Map<String, dynamic>) return JsonReader(value);
    throw LinkFormatException(what);
  }

  bool has(String key) => _map[key] != null;

  int integer(String key, {int min = 0, int max = 0x1FFFFFFFFFFFFF}) {
    final value = _map[key];
    if (value is int && value >= min && value <= max) return value;
    throw LinkFormatException(key);
  }

  int? integerOrNull(String key, {int min = 0, int max = 0x1FFFFFFFFFFFFF}) =>
      has(key) ? integer(key, min: min, max: max) : null;

  bool boolean(String key) {
    final value = _map[key];
    if (value is bool) return value;
    throw LinkFormatException(key);
  }

  String string(String key, {int maxLength = 64}) {
    final value = _map[key];
    if (value is String && value.length <= maxLength) return value;
    throw LinkFormatException(key);
  }

  String? stringOrNull(String key, {int maxLength = 64}) =>
      has(key) ? string(key, maxLength: maxLength) : null;

  T oneOf<T extends Enum>(String key, List<T> values) {
    final name = string(key);
    for (final value in values) {
      if (value.name == name) return value;
    }
    throw LinkFormatException(key);
  }

  T? oneOfOrNull<T extends Enum>(String key, List<T> values) =>
      has(key) ? oneOf(key, values) : null;

  List<T> list<T>(
    String key,
    T Function(JsonReader item) read, {
    int maxLength = 32,
  }) {
    final value = _map[key];
    if (value is! List<dynamic> || value.length > maxLength) {
      throw LinkFormatException(key);
    }
    return [for (final item in value) read(of(item, key))];
  }

  JsonReader object(String key) => of(_map[key], key);
}
