import '../../core/utils/json_reader.dart';

/// A training session: an ordered group of logged sets.
///
/// Sessions are a thin container on purpose — the set holds all kinematics, so
/// a session stays cheap to load and can later sync independently of video.
class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.startedAt,
    required this.title,
    this.finishedAt,
    this.liftSetIds = const <String>[],
    this.note,
  });

  factory WorkoutSession.fromJson(Map<String, dynamic> json) {
    return WorkoutSession(
      id: asString(json['id']),
      startedAt: asDateTime(json['startedAt']),
      title: asString(json['title'], fallback: 'Training session'),
      finishedAt: asDateTimeOrNull(json['finishedAt']),
      liftSetIds: _readIds(json['liftSetIds']),
      note: asStringOrNull(json['note']),
    );
  }

  final String id;
  final DateTime startedAt;

  /// Display title, e.g. `Tuesday · Streetlifting`.
  final String title;

  final DateTime? finishedAt;

  /// Ordered ids of the sets performed in this session.
  final List<String> liftSetIds;

  final String? note;

  bool get isFinished => finishedAt != null;

  int get setCount => liftSetIds.length;

  /// Wall-clock duration. For an open session this keeps counting, which is the
  /// desired behaviour for the live workout header.
  Duration get elapsed => (finishedAt ?? DateTime.now()).difference(startedAt);

  WorkoutSession copyWith({
    String? id,
    DateTime? startedAt,
    String? title,
    DateTime? finishedAt,
    List<String>? liftSetIds,
    String? note,
  }) {
    return WorkoutSession(
      id: id ?? this.id,
      startedAt: startedAt ?? this.startedAt,
      title: title ?? this.title,
      finishedAt: finishedAt ?? this.finishedAt,
      liftSetIds: liftSetIds ?? this.liftSetIds,
      note: note ?? this.note,
    );
  }

  WorkoutSession addSet(String liftSetId) {
    if (liftSetIds.contains(liftSetId)) {
      return this;
    }
    return copyWith(liftSetIds: <String>[...liftSetIds, liftSetId]);
  }

  WorkoutSession finish({DateTime? at}) =>
      copyWith(finishedAt: at ?? DateTime.now());

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'startedAt': dateToJson(startedAt),
    'title': title,
    'finishedAt': dateToJson(finishedAt),
    'liftSetIds': liftSetIds,
    'note': note,
  };

  static List<String> _readIds(Object? raw) {
    if (raw is! List) {
      return const <String>[];
    }
    return raw.whereType<String>().toList(growable: false);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is WorkoutSession &&
            other.id == id &&
            other.startedAt == startedAt &&
            other.title == title &&
            other.finishedAt == finishedAt &&
            other.note == note &&
            _sameIds(other.liftSetIds, liftSetIds);
  }

  @override
  int get hashCode => Object.hash(
    id,
    startedAt,
    title,
    finishedAt,
    note,
    Object.hashAll(liftSetIds),
  );

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}
