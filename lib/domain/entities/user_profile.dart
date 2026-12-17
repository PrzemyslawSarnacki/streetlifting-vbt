import '../../core/constants/app_constants.dart';
import '../../core/constants/storage_keys.dart';
import '../../core/utils/json_reader.dart';

/// Self-reported training experience, used to pick default velocity zones and
/// to seed sensible starting loads.
enum ExperienceLevel {
  novice,
  intermediate,
  advanced;

  String get label => switch (this) {
    ExperienceLevel.novice => 'Novice',
    ExperienceLevel.intermediate => 'Intermediate',
    ExperienceLevel.advanced => 'Advanced',
  };

  String get description => switch (this) {
    ExperienceLevel.novice => 'Under 1 year of consistent lifting',
    ExperienceLevel.intermediate => '1–3 years, comfortable with the lifts',
    ExperienceLevel.advanced => '3+ years, competition experience',
  };
}

/// The (single, local) athlete profile.
///
/// LiftJudge is account-less by design: everything lives on the device. When
/// cloud sync lands in a later phase this entity becomes the sync unit.
///
/// The display unit lives in `AppSettings` (one source of truth), not here.
/// Weights in this entity and in logged sets are always kilograms.
class UserProfile {
  const UserProfile({
    required this.id,
    required this.displayName,
    required this.createdAt,
    this.bodyweightKg,
    this.heightCm,
    this.experience = ExperienceLevel.intermediate,
    this.personalRecords = const <String, double>{},
  });

  /// Creates the initial local profile on first launch.
  factory UserProfile.initial({DateTime? now}) {
    return UserProfile(
      id: StorageKeys.defaultProfileId,
      displayName: AppConstants.defaultAthleteName,
      createdAt: now ?? DateTime.now(),
    );
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: asString(json['id'], fallback: StorageKeys.defaultProfileId),
      displayName: asString(
        json['displayName'],
        fallback: AppConstants.defaultAthleteName,
      ),
      createdAt: asDateTime(json['createdAt']),
      bodyweightKg: asDoubleOrNull(json['bodyweightKg']),
      heightCm: asDoubleOrNull(json['heightCm']),
      experience: enumByNameOr(
        ExperienceLevel.values,
        json['experience'],
        ExperienceLevel.intermediate,
      ),
      personalRecords: _readRecords(json['personalRecords']),
    );
  }

  final String id;
  final String displayName;
  final DateTime createdAt;
  final double? bodyweightKg;

  /// Standing height in centimetres.
  ///
  /// Optional, but analysis quality depends on it: without a known plate the
  /// pixels-to-metres calibration is derived from the athlete's height in frame, and
  /// falls back to a population average when this is absent.
  final double? heightCm;

  final ExperienceLevel experience;

  /// Height in metres, or `null` when unknown.
  double? get heightMeters {
    final value = heightCm;
    if (value == null || value <= 0) {
      return null;
    }
    return value / 100;
  }

  /// Best successful load per exercise id, in kilograms.
  final Map<String, double> personalRecords;

  bool get hasBodyweight => (bodyweightKg ?? 0) > 0;

  double? personalRecordFor(String exerciseId) => personalRecords[exerciseId];

  UserProfile copyWith({
    String? id,
    String? displayName,
    DateTime? createdAt,
    double? bodyweightKg,
    bool clearBodyweight = false,
    double? heightCm,
    bool clearHeight = false,
    ExperienceLevel? experience,
    Map<String, double>? personalRecords,
  }) {
    return UserProfile(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      createdAt: createdAt ?? this.createdAt,
      // `null` cannot mean "clear" for a nullable field, so removing a measurement the
      // athlete no longer wants to store needs its own flag. Without this, clearing
      // height in the profile editor would silently keep the old value.
      bodyweightKg: clearBodyweight
          ? null
          : (bodyweightKg ?? this.bodyweightKg),
      heightCm: clearHeight ? null : (heightCm ?? this.heightCm),
      experience: experience ?? this.experience,
      personalRecords: personalRecords ?? this.personalRecords,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'displayName': displayName,
    'createdAt': dateToJson(createdAt),
    'bodyweightKg': bodyweightKg,
    'heightCm': heightCm,
    'experience': experience.name,
    'personalRecords': personalRecords,
  };

  static Map<String, double> _readRecords(Object? raw) {
    final map = asJsonMap(raw);
    final result = <String, double>{};
    map.forEach((key, value) {
      final parsed = asDoubleOrNull(value);
      if (parsed != null) {
        result[key] = parsed;
      }
    });
    return result;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is UserProfile &&
            other.id == id &&
            other.displayName == displayName &&
            other.createdAt == createdAt &&
            other.bodyweightKg == bodyweightKg &&
            other.experience == experience &&
            _sameRecords(other.personalRecords, personalRecords);
  }

  @override
  int get hashCode => Object.hash(
    id,
    displayName,
    createdAt,
    bodyweightKg,
    experience,
    Object.hashAll(
      personalRecords.entries.map((entry) => '${entry.key}:${entry.value}'),
    ),
  );

  static bool _sameRecords(Map<String, double> a, Map<String, double> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }
}
