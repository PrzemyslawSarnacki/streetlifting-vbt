import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/metrics.dart';

import '../support/fixtures.dart';

void main() {
  group('Metrics.aggregate', () {
    test('returns empty metrics for an empty input', () {
      expect(Metrics.aggregate(const <Metrics>[]), Metrics.empty);
    });

    test('averages velocity and ROM, sums duration, keeps worst loss', () {
      final aggregate = Metrics.aggregate(<Metrics>[
        buildMetrics(
          meanConcentricVelocity: 0.90,
          peakConcentricVelocity: 1.20,
          romMeters: 0.60,
          concentricDuration: const Duration(milliseconds: 800),
          pauseDuration: const Duration(milliseconds: 100),
          velocityLossPercent: 0,
        ),
        buildMetrics(
          meanConcentricVelocity: 0.70,
          peakConcentricVelocity: 1.00,
          romMeters: 0.64,
          concentricDuration: const Duration(milliseconds: 1000),
          pauseDuration: const Duration(milliseconds: 300),
          velocityLossPercent: 0.22,
          estimatedRpe: 9.0,
        ),
      ]);

      expect(aggregate.meanConcentricVelocity, closeTo(0.80, 1e-9));
      expect(aggregate.peakConcentricVelocity, closeTo(1.20, 1e-9));
      expect(aggregate.romMeters, closeTo(0.62, 1e-9));
      expect(aggregate.concentricDuration, const Duration(milliseconds: 1800));
      expect(aggregate.pauseDuration, const Duration(milliseconds: 200));
      expect(aggregate.velocityLossPercent, closeTo(0.22, 1e-9));
      expect(aggregate.estimatedRpe, 9.0);
    });

    test('ignores missing eccentric velocity', () {
      final aggregate = Metrics.aggregate(<Metrics>[
        buildMetrics(),
        buildMetrics(meanEccentricVelocity: 0.40),
      ]);

      expect(aggregate.meanEccentricVelocity, closeTo(0.40, 1e-9));
    });
  });

  group('VelocityZone', () {
    test('classifies according to the configured thresholds', () {
      expect(VelocityZone.fromMeanVelocity(1.20), VelocityZone.speed);
      expect(VelocityZone.fromMeanVelocity(1.00), VelocityZone.speed);
      expect(VelocityZone.fromMeanVelocity(0.90), VelocityZone.strengthSpeed);
      expect(VelocityZone.fromMeanVelocity(0.75), VelocityZone.strengthSpeed);
      expect(VelocityZone.fromMeanVelocity(0.60), VelocityZone.speedStrength);
      expect(VelocityZone.fromMeanVelocity(0.50), VelocityZone.speedStrength);
      expect(VelocityZone.fromMeanVelocity(0.30), VelocityZone.strength);
      expect(VelocityZone.fromMeanVelocity(0), VelocityZone.strength);
    });
  });

  group('Metrics JSON', () {
    test('round-trips exactly through a JSON string', () {
      final metrics = buildMetrics(
        meanConcentricVelocity: 0.731,
        peakConcentricVelocity: 1.402,
        romMeters: 0.588,
        concentricDuration: const Duration(milliseconds: 1234),
        pauseDuration: const Duration(milliseconds: 250),
        velocityLossPercent: 0.18,
        estimatedRpe: 8.5,
        meanEccentricVelocity: 0.42,
      );

      // Through utf8/json to prove the payload is truly JSON-safe for Hive.
      final encoded = jsonEncode(metrics.toJson());
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;

      expect(Metrics.fromJson(decoded), metrics);
    });

    test('tolerates missing and malformed fields', () {
      final metrics = Metrics.fromJson(<String, dynamic>{
        'meanConcentricVelocity': '0.5',
        'romMeters': null,
        'concentricDurationUs': 'nope',
        'estimatedRpe': 'high',
      });

      expect(metrics.meanConcentricVelocity, 0.5);
      expect(metrics.romMeters, 0);
      expect(metrics.concentricDuration, Duration.zero);
      expect(metrics.estimatedRpe, isNull);
    });
  });
}
