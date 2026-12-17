import 'dart:convert';

import '../../../../core/constants/rpe_constants.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../../../domain/entities/rep.dart';

/// One value that a CSV column can produce for a set.
///
/// A column is a (header, accessor) pair rather than a hand-written row builder so the
/// set of exported columns is composable: the athlete can export just what they need,
/// and adding a metric never means touching the serialisation code.
class CsvColumn {
  const CsvColumn(this.header, this.read, {this.decimals});

  /// Column header, written into the first row verbatim.
  final String header;

  /// Extracts the raw cell value. `null` becomes an empty cell.
  final Object? Function(LiftSet set) read;

  /// Fixed decimal places for numeric values; `null` keeps the raw form.
  final int? decimals;
}

/// Builds a spreadsheet-friendly CSV of logged sets.
///
/// ## Why the format is what it is
///
/// * **RFC 4180 quoting.** Fields containing a comma, quote or newline are wrapped in
///   quotes with inner quotes doubled. Athlete notes contain all three, and a broken
///   CSV is worse than no CSV because it looks fine until a column shifts.
/// * **CRLF line endings.** What Excel expects regardless of platform.
/// * **ISO-8601 timestamps.** Unambiguous, sorts lexicographically, and parses in every
///   spreadsheet and scripting language without locale guesswork.
/// * **Muscle-grid header row.** One row per set with a fixed column order, so the data
///   can be pivoted; per-rep detail is offered separately by [repCsv] rather than
///   flattened into a ragged file.
class CsvExporter {
  const CsvExporter();

  /// Default set-level columns.
  ///
  /// Ordered so the first few columns answer "what, when, how heavy, how many" — the
  /// questions a coach asks first — and derived metrics follow.
  static const List<CsvColumn> defaultColumns = <CsvColumn>[
    CsvColumn('set_id', _setId),
    CsvColumn('performed_at', _performedAt),
    CsvColumn('exercise', _exerciseName),
    CsvColumn('exercise_id', _exerciseId),
    CsvColumn('load_kg', _loadKg),
    CsvColumn('reps', _reps),
    CsvColumn('volume_kg', _volumeKg, decimals: 2),
    CsvColumn(
      'mean_velocity_mps',
      _meanVelocity,
      decimals: CsvExportConstants.velocityDecimals,
    ),
    CsvColumn(
      'peak_velocity_mps',
      _peakVelocity,
      decimals: CsvExportConstants.velocityDecimals,
    ),
    CsvColumn(
      'rom_m',
      _romMeters,
      decimals: CsvExportConstants.velocityDecimals,
    ),
    CsvColumn(
      'velocity_loss_pct',
      _velocityLoss,
      decimals: CsvExportConstants.rpeDecimals,
    ),
    CsvColumn(
      'rpe',
      _rpe,
      decimals: CsvExportConstants.rpeDecimals,
    ),
    CsvColumn('depth_pass', _depthPass),
    CsvColumn('bodyweight_kg', _bodyweight),
    CsvColumn('session_id', _sessionId),
    CsvColumn('note', _note),
  ];

  /// Renders [sets] as a CSV document.
  ///
  /// Throws [CsvExportException] when the row count exceeds
  /// [CsvExportConstants.maximumExportRows] — refusing loudly beats handing the athlete
  /// a silently truncated file they might act on.
  /// [maximumRows] defaults to the production cap and exists so the guard is testable
  /// without building tens of thousands of fixtures.
  String exportSets(
    Iterable<LiftSet> sets, {
    List<CsvColumn> columns = defaultColumns,
    int maximumRows = CsvExportConstants.maximumExportRows,
  }) {
    final ordered = sets.toList(growable: false)
      ..sort((a, b) => a.performedAt.compareTo(b.performedAt));

    if (ordered.length > maximumRows) {
      throw CsvExportException(
        'This export would contain ${ordered.length} sets, more than the '
        '$maximumRows row limit. '
        'Narrow the date range and export again.',
      );
    }

    final buffer = StringBuffer()
      ..write(columns.map((column) => _quote(column.header)).join(
        CsvExportConstants.separator,
      ))
      ..write(CsvExportConstants.lineEnding);

    for (final set in ordered) {
      final cells = columns.map((column) {
        return _quote(_format(column.read(set), column.decimals));
      }).join(CsvExportConstants.separator);
      buffer
        ..write(cells)
        ..write(CsvExportConstants.lineEnding);
    }

    return buffer.toString();
  }

  /// Renders per-rep detail for one or more sets.
  ///
  /// Separate from [exportSets] because the two have different shapes: sets are one row
  /// each, reps are one row per rep with the set's identity repeated. Flattening them
  /// into a single file produces rows whose meaning depends on which columns are empty.
  String exportReps(Iterable<LiftSet> sets) {
    final buffer = StringBuffer()
      ..write(
        <String>[
          'set_id',
          'performed_at',
          'exercise',
          'load_kg',
          'rep_index',
          'mean_velocity_mps',
          'peak_velocity_mps',
          'rom_m',
          'concentric_s',
          'pause_s',
          'velocity_loss_pct',
          'depth_status',
          'depth_rule',
          'depth_margin_m',
        ].map(_quote).join(CsvExportConstants.separator),
      )
      ..write(CsvExportConstants.lineEnding);

    final ordered = sets.toList(growable: false)
      ..sort((a, b) => a.performedAt.compareTo(b.performedAt));

    var rows = 0;
    for (final set in ordered) {
      for (final rep in set.reps) {
        if (++rows > CsvExportConstants.maximumExportRows) {
          throw CsvExportException(
            'This export would contain more than '
            '${CsvExportConstants.maximumExportRows} rep rows. '
            'Narrow the date range and export again.',
          );
        }
        final metrics = rep.metrics;
        final cells = <String>[
          set.id,
          set.performedAt.toIso8601String(),
          set.exerciseName,
          _format(set.weightKg, null),
          '${rep.index}',
          _format(
            metrics.meanConcentricVelocity,
            CsvExportConstants.velocityDecimals,
          ),
          _format(
            metrics.peakConcentricVelocity,
            CsvExportConstants.velocityDecimals,
          ),
          _format(metrics.romMeters, CsvExportConstants.velocityDecimals),
          _format(
            metrics.concentricDuration.inMilliseconds / 1000,
            CsvExportConstants.rpeDecimals,
          ),
          _format(
            metrics.pauseDuration.inMilliseconds / 1000,
            CsvExportConstants.rpeDecimals,
          ),
          _format(
            metrics.velocityLossPercent * 100,
            CsvExportConstants.rpeDecimals,
          ),
          rep.depth.status.name,
          rep.depth.rule.name,
          // A zero margin is meaningful (exactly on the line), so it is exported
          // rather than blanked; only an inconclusive rep has nothing to say.
          rep.depth.isInconclusive
              ? ''
              : _format(rep.depth.marginMeters, CsvExportConstants.velocityDecimals),
        ];
        buffer
          ..write(cells.map(_quote).join(CsvExportConstants.separator))
          ..write(CsvExportConstants.lineEnding);
      }
    }

    return buffer.toString();
  }

  /// A suggested file name, unique to the second.
  String fileName(DateTime now) {
    final stamp = _stamp(now);
    return '${CsvExportConstants.fileNamePrefix}$stamp.csv';
  }

  /// Timestamp suffix in [CsvExportConstants.fileNameTimestampFormat].
  ///
  /// Hand-rolled rather than pulled from `intl` so the exporter stays free of any
  /// Flutter or locale dependency and can run in a plain Dart test.
  static String _stamp(DateTime now) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }

  /// Formats a cell value, applying [decimals] when the value is numeric.
  static String _format(Object? value, int? decimals) {
    if (value == null) {
      return '';
    }
    if (value is double) {
      if (decimals == null) {
        return value.toString();
      }
      return value.toStringAsFixed(decimals);
    }
    if (value is num) {
      return value.toString();
    }
    return value.toString();
  }

  /// RFC 4180 quoting.
  static String _quote(String value) {
    final needsQuotes =
        value.contains(CsvExportConstants.separator) ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuotes) {
      return value;
    }
    return '"${value.replaceAll('"', '""')}"';
  }

  /// UTF-8 bytes with a BOM.
  ///
  /// The BOM is what makes Excel open the file as UTF-8 instead of the system code
  /// page — without it, an accented exercise name or a note with an emoji produces
  /// mojibake in the most common consumer of this format.
  List<int> toBytes(String csv) =>
      <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(csv)];

  // --- Column accessors -------------------------------------------------------
  //
  // Small named functions rather than inline closures so stack traces point at a
  // name when one of them trips over unusual data.

  static Object? _setId(LiftSet set) => set.id;
  static Object? _performedAt(LiftSet set) => set.performedAt.toIso8601String();
  static Object? _exerciseName(LiftSet set) => set.exerciseName;
  static Object? _exerciseId(LiftSet set) => set.exerciseId;
  static Object? _loadKg(LiftSet set) => set.weightKg;
  static Object? _reps(LiftSet set) => set.repCount;
  static Object? _volumeKg(LiftSet set) => set.volumeKg;
  static Object? _meanVelocity(LiftSet set) =>
      set.aggregateMetrics.meanConcentricVelocity;
  static Object? _peakVelocity(LiftSet set) =>
      set.aggregateMetrics.peakConcentricVelocity;
  static Object? _romMeters(LiftSet set) => set.aggregateMetrics.romMeters;
  static Object? _velocityLoss(LiftSet set) =>
      set.aggregateMetrics.velocityLossPercent * 100;

  /// Prefers the athlete's manual RPE, falling back to the velocity estimate.
  static Object? _rpe(LiftSet set) =>
      set.rpe ?? set.aggregateMetrics.estimatedRpe;

  static Object? _depthPass(LiftSet set) {
    final judged = set.reps.where(
      (Rep rep) => !rep.depth.isInconclusive,
    );
    if (judged.isEmpty) {
      return '';
    }
    return judged.every((rep) => rep.isDepthValid) ? 'yes' : 'no';
  }

  static Object? _bodyweight(LiftSet set) => set.bodyweightKg;
  static Object? _sessionId(LiftSet set) => set.sessionId;
  static Object? _note(LiftSet set) => set.note;
}

/// Thrown when an export cannot be produced faithfully.
class CsvExportException implements Exception {
  const CsvExportException(this.message);

  final String message;

  @override
  String toString() => message;
}
