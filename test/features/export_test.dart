import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/analysis/domain/export/csv_exporter.dart';
import 'package:lift_judge/features/analysis/domain/export/overlay_video_exporter.dart';
import 'package:lift_judge/domain/entities/lift_set.dart';
import 'package:lift_judge/domain/entities/rep.dart';

import '../support/fixtures.dart';

void main() {
  const exporter = CsvExporter();

  group('CsvExporter.exportSets', () {
    test('writes a header even with no rows', () {
      final csv = exporter.exportSets(const []);

      expect(csv, endsWith('\r\n'));
      expect(csv.split('\r\n').first, contains('exercise'));
      expect(csv.split('\r\n').first, contains('mean_velocity_mps'));
    });

    test('writes one row per set, oldest first', () {
      final csv = exporter.exportSets(<LiftSet>[
        buildLiftSet(id: 'later', performedAt: DateTime(2024, 2, 1)),
        buildLiftSet(id: 'earlier', performedAt: DateTime(2024, 1, 1)),
      ]);

      final lines = csv.trim().split('\r\n');
      expect(lines, hasLength(3));
      expect(lines[1], contains('earlier'));
      expect(lines[2], contains('later'));
    });

    test('quotes fields containing a comma', () {
      final csv = exporter.exportSets(<LiftSet>[
        buildLiftSet(note: 'felt good, went up'),
      ]);

      expect(csv, contains('"felt good, went up"'));
    });

    test('doubles embedded quotes', () {
      final csv = exporter.exportSets(<LiftSet>[
        buildLiftSet(note: 'coach said "deeper"'),
      ]);

      expect(csv, contains('"coach said ""deeper"""'));
    });

    test('quotes fields containing a newline', () {
      final csv = exporter.exportSets(<LiftSet>[
        buildLiftSet(note: 'line one\nline two'),
      ]);

      expect(csv, contains('"line one\nline two"'));
    });

    test('empty optional fields become empty cells, not the word null', () {
      final csv = exporter.exportSets(<LiftSet>[buildLiftSet()]);

      expect(csv, isNot(contains('null')));
    });

    test('prefers the manual RPE and falls back to the estimate', () {
      final manual = buildLiftSet(id: 'a').copyWith(rpe: 9);
      final estimated = buildLiftSet(
        id: 'b',
        reps: <Rep>[buildRep(metrics: buildMetrics(estimatedRpe: 7.5))],
      );

      final csv = exporter.exportSets(<LiftSet>[manual, estimated]);
      final lines = csv.trim().split('\r\n');
      final header = lines.first.split(',');

      expect(lines[1].split(',')[header.indexOf('rpe')], '9.0');
      expect(lines[2].split(',')[header.indexOf('rpe')], '7.5');
    });

    test('reports the depth verdict', () {
      final passing = buildLiftSet(
        id: 'a',
        reps: <Rep>[buildRep(status: DepthStatus.passed)],
      );
      final failing = buildLiftSet(
        id: 'b',
        reps: <Rep>[buildRep(status: DepthStatus.failed)],
      );

      final csv = exporter.exportSets(<LiftSet>[passing, failing]);
      final lines = csv.trim().split('\r\n');
      final column = lines.first.split(',').indexOf('depth_pass');

      expect(lines[1].split(',')[column], 'yes');
      expect(lines[2].split(',')[column], 'no');
    });

    test('leaves the depth cell blank when nothing could be judged', () {
      final unjudged = buildLiftSet(
        reps: <Rep>[buildRep(status: DepthStatus.inconclusive)],
      );

      final csv = exporter.exportSets(<LiftSet>[unjudged]);
      final lines = csv.trim().split('\r\n');
      final column = lines.first.split(',').indexOf('depth_pass');

      expect(lines[1].split(',')[column], '');
    });

    test('refuses more rows than the limit rather than truncating silently', () {
      final sets = <LiftSet>[
        for (var index = 0; index < 4; index++) buildLiftSet(id: 'set-$index'),
      ];

      expect(
        () => exporter.exportSets(sets, maximumRows: 3),
        throwsA(
          isA<CsvExportException>().having(
            (error) => error.message,
            'message',
            contains('4 sets'),
          ),
        ),
      );
      // At the limit exactly, nothing is refused.
      expect(() => exporter.exportSets(sets, maximumRows: 4), returnsNormally);
    });
  });

  group('CsvExporter.exportReps', () {
    test('writes one row per rep with the depth margin', () {
      final set = buildLiftSet(
        reps: <Rep>[
          buildRep(index: 0, status: DepthStatus.passed),
          buildRep(index: 1, status: DepthStatus.failed),
        ],
      );

      final csv = exporter.exportReps(<LiftSet>[set]);
      final lines = csv.trim().split('\r\n');

      expect(lines, hasLength(3));
      expect(lines.first, contains('depth_margin_m'));
      expect(lines[1], contains('passed'));
      expect(lines[2], contains('failed'));
    });
  });

  group('CsvExporter.toBytes', () {
    test('prefixes a UTF-8 BOM so Excel does not mangle accents', () {
      final bytes = exporter.toBytes('é');

      expect(bytes.take(3), <int>[0xEF, 0xBB, 0xBF]);
      expect(utf8.decode(bytes.skip(3).toList()), 'é');
    });
  });

  group('CsvExporter.fileName', () {
    test('is timestamped and ends in .csv', () {
      final name = exporter.fileName(DateTime(2024, 3, 4, 5, 6, 7));

      expect(name, endsWith('.csv'));
      expect(name, contains('20240304-050607'));
    });
  });

  group('buildOverlayFilter', () {
    test('returns null for an empty path so FFmpeg passes the video through', () {
      expect(
        buildOverlayFilter(points: const [], width: 1920, height: 1080),
        'null',
      );
    });

    test('draws one accumulating box per point', () {
      final filter = buildOverlayFilter(
        points: const <OverlayPoint>[
          OverlayPoint(x: 0.5, y: 0.5, timestampSeconds: 1.0),
          OverlayPoint(x: 0.5, y: 0.4, timestampSeconds: 1.5),
        ],
        width: 1000,
        height: 1000,
      );

      expect('drawbox'.allMatches(filter), hasLength(2));
      expect(filter, contains("enable='gte(t,1.000)'"));
      expect(filter, contains("enable='gte(t,1.500)'"));
    });

    test('scales the stroke with the video so 720p and 4K look alike', () {
      String sizeOf(int width, int height) {
        final filter = buildOverlayFilter(
          points: const <OverlayPoint>[
            OverlayPoint(x: 0.5, y: 0.5, timestampSeconds: 0),
          ],
          width: width,
          height: height,
        );
        final match = RegExp(r'w=(\d+)').firstMatch(filter);
        return match?.group(1) ?? '';
      }

      final small = int.parse(sizeOf(720, 1280));
      final large = int.parse(sizeOf(2160, 3840));

      expect(small, lessThan(large));
      expect(small, greaterThanOrEqualTo(2));
    });

    test('uses the shortest edge, so portrait video is not undersized', () {
      String sizeOf(int width, int height) {
        final filter = buildOverlayFilter(
          points: const <OverlayPoint>[
            OverlayPoint(x: 0.5, y: 0.5, timestampSeconds: 0),
          ],
          width: width,
          height: height,
        );
        return RegExp(r':w=(\d+):').firstMatch(filter)?.group(1) ?? '';
      }

      // 1080×1920 and 1920×1080 share a shortest edge, so the stroke must match even
      // though the box coordinates differ.
      expect(sizeOf(1080, 1920), sizeOf(1920, 1080));
    });
  });

  group('OverlayExportRequest', () {
    test('downsamples to the renderable cap while keeping the shape', () {
      final points = <OverlayPoint>[
        for (var index = 0; index < 5000; index++)
          OverlayPoint(
            x: index / 5000,
            y: 0.5,
            timestampSeconds: index / 100,
          ),
      ];
      final request = OverlayExportRequest(
        sourcePath: '/tmp/a.mp4',
        outputPath: '/tmp/b.mp4',
        points: points,
        durationSeconds: 50,
      );

      final renderable = request.renderablePoints;
      expect(renderable.length, lessThanOrEqualTo(400));
      expect(renderable.first.timestampSeconds, closeTo(0, 0.001));
      expect(renderable.last.x, greaterThan(0.9));
    });

    test('clamps out-of-range coordinates', () {
      final request = OverlayExportRequest(
        sourcePath: '/tmp/a.mp4',
        outputPath: '/tmp/b.mp4',
        points: const <OverlayPoint>[
          OverlayPoint(x: -2, y: 3, timestampSeconds: 1),
        ],
        durationSeconds: 10,
      );

      final point = request.renderablePoints.single;
      expect(point.x, 0);
      expect(point.y, 1);
    });

    test('is not exportable without points or a duration', () {
      expect(
        const OverlayExportRequest(
          sourcePath: '/tmp/a.mp4',
          outputPath: '/tmp/b.mp4',
          points: <OverlayPoint>[],
          durationSeconds: 10,
        ).isExportable,
        isFalse,
      );
    });
  });

  group('overlayOutputPathFor', () {
    test('sits next to the source and never collides with a previous export', () {
      final path = overlayOutputPathFor(
        '/media/clips/set-1.mp4',
        DateTime(2024, 3, 4, 5, 6, 7),
      );

      expect(path, contains('clips/'));
      expect(path, contains('set-1_overlay_20240304-050607.mp4'));
    });
  });
}
