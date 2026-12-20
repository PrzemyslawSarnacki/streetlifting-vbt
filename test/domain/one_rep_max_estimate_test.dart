import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/rpe_constants.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/load_velocity_profile.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/analysis/domain/build_velocity_profile.dart';
import 'package:lift_judge/features/analysis/domain/general_load_velocity.dart';
import 'package:lift_judge/features/analysis/domain/one_rep_max_history.dart';

import '../support/fixtures.dart';

const double _mvt = MinimumVelocityThresholds.squat;

ProfilePoint _set(double kg, double velocity, DateTime at) => ProfilePoint(
  loadKg: kg,
  meanVelocity: velocity,
  repCount: 3,
  recordedAt: at,
);

/// Three sets on the line `v = intercept + slope·kg`, one a week from [start].
List<ProfilePoint> _block(
  DateTime start, {
  required double intercept,
  required double slope,
}) => <ProfilePoint>[
  for (final (i, kg) in <double>[100, 130, 160].indexed)
    _set(kg, intercept + slope * kg, start.add(Duration(days: 7 * i))),
];

LoadVelocityProfile _fit(
  List<ProfilePoint> points, {
  DateTime? asOf,
  bool group = false,
}) => LoadVelocityProfile.fit(
  exerciseId: 'barbell-back-squat',
  exerciseName: 'Barbell Back Squat',
  points: points,
  minimumVelocityThreshold: _mvt,
  asOf: asOf,
  groupFraction: group
      ? BuildVelocityProfile.groupFractionFor(MovementPattern.squat)
      : null,
);

void main() {
  // The weaker line reaches 0.32 m/s at 160 kg, the stronger one at 180 kg.
  final weaker = _block(
    DateTime(2026, 6, 1),
    intercept: 1.42,
    slope: -1.1 / 160,
  );
  final stronger = _block(
    DateTime(2026, 10, 1),
    intercept: 1.42,
    slope: -1.1 / 180,
  );

  test('recent sets outweigh old ones', () {
    final profile = _fit(<ProfilePoint>[...weaker, ...stronger]);

    // Four months on, the old block counts about 1/16 as much.
    expect(profile.estimatedOneRepMaxKg, closeTo(180, 3));
    expect(profile.asOf, stronger.last.recordedAt);
  });

  test('an estimate as of an earlier date ignores the sets after it', () {
    final profile = _fit(<ProfilePoint>[
      ...weaker,
      ...stronger,
    ], asOf: weaker.last.recordedAt);

    expect(profile.estimatedOneRepMaxKg, closeTo(160, 0.5));
  });

  test('the likely range holds the estimate and starts at what was lifted', () {
    final profile = _fit(stronger);

    expect(profile.oneRepMaxLowKg, lessThan(profile.estimatedOneRepMaxKg!));
    expect(profile.oneRepMaxHighKg, greaterThan(profile.estimatedOneRepMaxKg!));
    expect(profile.oneRepMaxLowKg, greaterThanOrEqualTo(160));
  });

  test('scattered sets widen the range', () {
    final clean = _fit(stronger);
    final scattered = _fit(<ProfilePoint>[
      for (final (i, p) in stronger.indexed)
        _set(
          p.loadKg,
          p.meanVelocity + (i.isEven ? 0.06 : -0.06),
          p.recordedAt,
        ),
      _set(115, 1.42 - 1.1 / 180 * 115 - 0.06, DateTime(2026, 10, 16)),
    ]);

    double width(LoadVelocityProfile p) =>
        p.oneRepMaxHighKg! - p.oneRepMaxLowKg!;
    expect(width(scattered), greaterThan(width(clean)));
  });

  test('sets at one load lean on the group equation alone', () {
    final day = DateTime(2026, 12, 1);
    final profile = _fit(<ProfilePoint>[
      for (var i = 0; i < 3; i++)
        _set(150, 0.55, day.add(Duration(minutes: 10 * i))),
    ], group: true);

    final share = GeneralLoadVelocity.fractionOfOneRepMax(
      MovementPattern.squat,
      0.55,
    )!;
    expect(profile.estimatedOneRepMaxKg, closeTo(150 / share, 0.1));
    expect(profile.quality, ProfileQuality.low);
    // No line of the athlete's own to draw.
    expect(profile.velocityAt(150), isNull);
  });

  test('without the group equation sets at one load give no estimate', () {
    final day = DateTime(2026, 12, 1);
    final profile = _fit(<ProfilePoint>[
      for (var i = 0; i < 3; i++)
        _set(150, 0.55, day.add(Duration(minutes: 10 * i))),
    ]);

    expect(profile.estimatedOneRepMaxKg, isNull);
  });

  test('clean data at several loads mostly speaks for itself', () {
    final own = _fit(stronger).estimatedOneRepMaxKg!;
    final combined = _fit(stronger, group: true).estimatedOneRepMaxKg!;
    final groupOnly = <double>[
      for (final p in stronger)
        p.loadKg /
            GeneralLoadVelocity.fractionOfOneRepMax(
              MovementPattern.squat,
              p.meanVelocity,
            )!,
    ];
    final group = groupOnly.reduce((a, b) => a + b) / groupOnly.length;

    // Between the two, and nearer the athlete's own line.
    expect((combined - own).abs(), lessThan((combined - group).abs()));
  });

  test('history follows a block getting stronger', () {
    final history = oneRepMaxHistory(
      _fit(<ProfilePoint>[...weaker, ...stronger]),
    );

    // One estimate per day once three sets are in.
    expect(history.map((h) => h.day), <DateTime>[
      DateTime(2026, 6, 15),
      DateTime(2026, 10, 1),
      DateTime(2026, 10, 8),
      DateTime(2026, 10, 15),
    ]);
    expect(history.first.estimateKg, closeTo(160, 0.5));
    expect(history.last.estimateKg, greaterThan(history.first.estimateKg + 15));
  });

  group('fastest valid rep', () {
    test('takes the fastest rep, not the set average', () {
      final set = buildLiftSet(
        reps: <Rep>[
          for (final (i, v) in <double>[0.62, 0.55, 0.48].indexed)
            buildRep(
              index: i,
              metrics: buildMetrics(meanConcentricVelocity: v),
            ),
        ],
      );

      expect(BuildVelocityProfile.fastestValidRep(set), 0.62);
    });

    test('skips a failed rep, which moved less far and faster', () {
      final set = buildLiftSet(
        reps: <Rep>[
          buildRep(
            metrics: buildMetrics(meanConcentricVelocity: 0.70),
            status: DepthStatus.failed,
          ),
          buildRep(
            index: 1,
            metrics: buildMetrics(meanConcentricVelocity: 0.58),
          ),
        ],
      );

      expect(BuildVelocityProfile.fastestValidRep(set), 0.58);
    });
  });
}
