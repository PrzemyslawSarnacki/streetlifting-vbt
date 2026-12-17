import 'package:uuid/uuid.dart';

/// Source of new entity identifiers.
///
/// Injected rather than called statically for one concrete reason: tests that
/// assert on stored documents are far more readable with `clip-1`, `clip-2`
/// than with UUIDs, and deterministic ids make failure output diffable.
abstract interface class IdGenerator {
  String generate();
}

/// Production generator: RFC 4122 v4 UUIDs.
///
/// v4 (random) rather than v7 (time-ordered) because ids travel inside JSON
/// documents that may later sync; random ids avoid leaking the training
/// schedule and avoid needing a clock that could go backwards when a device
/// syncs its time.
class UuidGenerator implements IdGenerator {
  UuidGenerator([Uuid? uuid]) : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;

  @override
  String generate() => _uuid.v4();
}

/// Test/preview generator producing `prefix-1`, `prefix-2`, …
///
/// Not exported from any production entry point.
class SequentialIdGenerator implements IdGenerator {
  SequentialIdGenerator({this.prefix = 'id'});

  final String prefix;
  int _next = 0;

  @override
  String generate() => '$prefix-${++_next}';
}
