import '../../../domain/entities/load_velocity_profile.dart';

/// The estimated 1RM as it stood after one training day.
class OneRepMaxAt {
  const OneRepMaxAt({
    required this.day,
    required this.estimateKg,
    required this.lowKg,
    required this.highKg,
  });

  final DateTime day;
  final double estimateKg;
  final double lowKg;
  final double highKg;
}

/// The estimated 1RM after each day with logged sets: the profile fitted to what
/// had been logged by the end of that day, recent sets counting most.
///
/// Days before there was enough to estimate from are left out.
List<OneRepMaxAt> oneRepMaxHistory(
  LoadVelocityProfile profile, {
  double? Function(double velocity)? groupFraction,
}) {
  final byDay = <DateTime, DateTime>{};
  for (final point in profile.points) {
    final at = point.recordedAt;
    final day = DateTime(at.year, at.month, at.day);
    final latest = byDay[day];
    if (latest == null || at.isAfter(latest)) {
      byDay[day] = at;
    }
  }
  final days = byDay.keys.toList()..sort();
  return <OneRepMaxAt>[
    for (final day in days)
      if (LoadVelocityProfile.fit(
            exerciseId: profile.exerciseId,
            exerciseName: profile.exerciseName,
            points: profile.points,
            minimumVelocityThreshold: profile.minimumVelocityThreshold,
            asOf: byDay[day],
            groupFraction: groupFraction,
          )
          case LoadVelocityProfile(
            estimatedOneRepMaxKg: final estimate?,
            oneRepMaxLowKg: final low?,
            oneRepMaxHighKg: final high?,
          ))
        OneRepMaxAt(day: day, estimateKg: estimate, lowKg: low, highKg: high),
  ];
}
