/// Defensive JSON readers.
///
/// Entities own their (de)serialization so the project stays codegen-free, but
/// every read must survive missing, `null` or wrongly-typed values coming from
/// an older schema. Mapping that logic here keeps the entity files readable.
library;

/// Resolves an enum by its `name`, falling back when it is unknown or missing.
T enumByNameOr<T extends Enum>(List<T> values, Object? raw, T fallback) {
  if (raw is! String) {
    return fallback;
  }
  for (final value in values) {
    if (value.name == raw) {
      return value;
    }
  }
  return fallback;
}

double asDouble(Object? raw, {double fallback = 0}) {
  if (raw is num) {
    return raw.toDouble();
  }
  if (raw is String) {
    return double.tryParse(raw) ?? fallback;
  }
  return fallback;
}

double? asDoubleOrNull(Object? raw) {
  if (raw is num) {
    return raw.toDouble();
  }
  if (raw is String) {
    return double.tryParse(raw);
  }
  return null;
}

int asInt(Object? raw, {int fallback = 0}) {
  if (raw is int) {
    return raw;
  }
  if (raw is num) {
    return raw.round();
  }
  if (raw is String) {
    return int.tryParse(raw) ?? fallback;
  }
  return fallback;
}

int? asIntOrNull(Object? raw) {
  if (raw is int) {
    return raw;
  }
  if (raw is num) {
    return raw.round();
  }
  if (raw is String) {
    return int.tryParse(raw);
  }
  return null;
}

bool asBool(Object? raw, {bool fallback = false}) {
  if (raw is bool) {
    return raw;
  }
  if (raw is num) {
    return raw != 0;
  }
  if (raw is String) {
    return raw.toLowerCase() == 'true';
  }
  return fallback;
}

String asString(Object? raw, {String fallback = ''}) {
  if (raw is String) {
    return raw;
  }
  if (raw == null) {
    return fallback;
  }
  return raw.toString();
}

String? asStringOrNull(Object? raw) {
  if (raw is String && raw.isNotEmpty) {
    return raw;
  }
  return null;
}

DateTime asDateTime(Object? raw, {DateTime? fallback}) {
  if (raw is String) {
    return DateTime.tryParse(raw) ?? fallback ?? _epoch;
  }
  if (raw is int) {
    return DateTime.fromMillisecondsSinceEpoch(raw);
  }
  return fallback ?? _epoch;
}

DateTime? asDateTimeOrNull(Object? raw) {
  if (raw is String) {
    return DateTime.tryParse(raw);
  }
  if (raw is int) {
    return DateTime.fromMillisecondsSinceEpoch(raw);
  }
  return null;
}

/// Reads a nested JSON object, normalising Hive's dynamic-key maps.
Map<String, dynamic> asJsonMap(Object? raw) {
  if (raw is Map) {
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }
  return const <String, dynamic>{};
}

/// Reads a list of JSON objects, skipping malformed entries.
List<T> asJsonList<T>(
  Object? raw,
  T Function(Map<String, dynamic> json) fromJson,
) {
  if (raw is! List) {
    return <T>[];
  }
  final result = <T>[];
  for (final item in raw) {
    if (item is Map) {
      result.add(fromJson(asJsonMap(item)));
    }
  }
  return result;
}

/// Encodes a nullable date in ISO-8601 form (human-readable in the box dump).
String? dateToJson(DateTime? value) => value?.toIso8601String();

/// Encodes a `Duration` as integer microseconds to avoid precision loss.
int durationToMicros(Duration value) => value.inMicroseconds;

Duration microsToDuration(Object? raw) =>
    Duration(microseconds: asInt(raw));

final DateTime _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
