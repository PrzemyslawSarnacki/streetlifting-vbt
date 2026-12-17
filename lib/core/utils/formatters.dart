import 'package:intl/intl.dart';

import '../constants/app_constants.dart';

/// Presentation formatters.
///
/// Centralised so that units, decimals and separators stay consistent across
/// the tracker, the log and the analysis screens — and so tests can assert on
/// exactly one implementation.
abstract final class Formatters {
  static final DateFormat _shortDate = DateFormat.yMMMd();
  static final DateFormat _timeOfDay = DateFormat.Hm();

  static String date(DateTime value) => _shortDate.format(value.toLocal());

  static String time(DateTime value) => _timeOfDay.format(value.toLocal());

  static String dateTime(DateTime value) =>
      '${_shortDate.format(value.toLocal())} · ${_timeOfDay.format(value.toLocal())}';

  /// Weight with the correct unit suffix. Stored values are always kilograms.
  static String weight(double kilograms, {required bool imperial}) {
    if (imperial) {
      return '${(kilograms * AppConstants.poundsPerKilogram).toStringAsFixed(1)} lb';
    }
    return '${kilograms.toStringAsFixed(1)} kg';
  }

  /// Raw weight value (no unit) for compact metric tiles.
  static String weightValue(double kilograms, {required bool imperial}) {
    if (imperial) {
      return (kilograms * AppConstants.poundsPerKilogram).toStringAsFixed(1);
    }
    return kilograms.toStringAsFixed(1);
  }

  static String weightUnit({required bool imperial}) => imperial ? 'lb' : 'kg';

  /// Height with a unit suffix. Stored values are always centimetres.
  ///
  /// Imperial height is feet and inches because that is how it is written in the
  /// countries that use it — a 5.9 ft reading means nothing to someone who says
  /// "five eleven".
  static String height(double centimetres, {required bool imperial}) {
    if (!imperial) {
      return '${centimetres.round()} cm';
    }
    final totalInches = centimetres / 2.54;
    final feet = (totalInches / 12).floor();
    final inches = (totalInches - feet * 12).round();
    // Rounds up to the next foot rather than showing 5 ft 12 in.
    return inches == 12
        ? '${feet + 1} ft 0 in'
        : '$feet ft $inches in';
  }

  /// Height value with no unit, for editable fields.
  static String heightValue(double centimetres, {required bool imperial}) {
    if (!imperial) {
      return centimetres.toStringAsFixed(0);
    }
    return (centimetres / 2.54).toStringAsFixed(1);
  }

  static String heightUnit({required bool imperial}) => imperial ? 'in' : 'cm';

  /// Mean/peak velocity, always two decimals — the resolution athletes expect.
  static String velocity(double metersPerSecond) =>
      metersPerSecond.toStringAsFixed(2);

  static const String velocityUnit = 'm/s';

  static String meters(double value) => value.toStringAsFixed(2);

  static const String metersUnit = 'm';

  /// Formats a metre value in centimetres, one decimal.
  ///
  /// Depth margins live in the 1–10 cm range, where `0.04 m` reads as noise and `4.0 cm`
  /// reads as an instruction. Used only where the value is small by nature — not as a
  /// general length formatter.
  static String centimetres(double metersValue) =>
      (metersValue * 100).toStringAsFixed(1);

  static const String centimetresUnit = 'cm';

  /// Formats a 0..1 ratio (e.g. velocity loss) as a percentage.
  static String percent(double ratio) => '${(ratio * 100).round()}%';

  static String percentValue(double ratio) => (ratio * 100).round().toString();

  /// Duration in seconds with two decimals, e.g. `1.24`.
  static String durationSeconds(Duration duration) =>
      (duration.inMilliseconds / 1000).toStringAsFixed(2);

  static const String secondsUnit = 's';

  /// Stopwatch-style duration, e.g. `0:07` or `1:23.4`.
  ///
  /// Shows tenths only under a minute: while filming a set the athlete needs
  /// "am I near the limit?" at a glance, not millisecond precision.
  static String clock(Duration duration) {
    final safe = duration.isNegative ? Duration.zero : duration;
    final minutes = safe.inMinutes;
    final seconds = safe.inSeconds % 60;
    final tenths = (safe.inMilliseconds % 1000) ~/ 100;
    if (minutes == 0) {
      return '$seconds.${tenths}s';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  /// Compact duration for clip cards, e.g. `12s` or `1:04`.
  static String clipDuration(Duration duration) {
    final safe = duration.isNegative ? Duration.zero : duration;
    if (safe.inMinutes == 0) {
      return '${safe.inSeconds}s';
    }
    return '${safe.inMinutes}:${(safe.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  /// Truncates a long text to [maxLength] characters with an ellipsis.
  static String ellipsis(String value, {required int maxLength}) {
    if (value.length <= maxLength) {
      return value;
    }
    return '${value.substring(0, maxLength - 1)}…';
  }

  /// Estimated 1RM is intentionally *not* computed here: the formula choice
  /// depends on the lift family and belongs to the analysis domain (Phase 3).
  static String reps(int count) => count == 1 ? '1 rep' : '$count reps';
}
