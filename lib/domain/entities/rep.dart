import '../../core/utils/json_reader.dart';
import 'exercise.dart';
import 'metrics.dart';
import 'rep_quality.dart';

/// Outcome of a depth judgement.
enum DepthStatus { passed, failed, inconclusive }

/// Result of applying an exercise's [DepthRule] to a rep.
class DepthJudgement {
  const DepthJudgement({
    required this.status,
    required this.rule,
    this.marginMeters = 0,
    this.confidence = 0,
    this.note,
  });

  /// Used when tracking could not observe enough joints to decide.
  const DepthJudgement.unknown(DepthRule rule, {String? note})
    : this(status: DepthStatus.inconclusive, rule: rule, note: note);

  factory DepthJudgement.fromJson(Map<String, dynamic> json) {
    return DepthJudgement(
      status: enumByNameOr(
        DepthStatus.values,
        json['status'],
        DepthStatus.inconclusive,
      ),
      rule: enumByNameOr(DepthRule.values, json['rule'], DepthRule.none),
      marginMeters: asDouble(json['marginMeters']),
      confidence: asDouble(json['confidence']),
      note: json['note'] as String?,
    );
  }

  final DepthStatus status;
  final DepthRule rule;

  /// How far the rep went beyond (+) or short of (-) the required position,
  /// in metres. Zero when unknown.
  final double marginMeters;

  /// Detector confidence for this judgement, 0..1.
  final double confidence;

  /// Why the rep could not be judged, or that it was close. Shown to the athlete.
  final String? note;

  bool get isPassed => status == DepthStatus.passed;

  bool get isInconclusive => status == DepthStatus.inconclusive;

  String get label => switch (status) {
    DepthStatus.passed => 'Depth OK',
    DepthStatus.failed => 'Too high',
    DepthStatus.inconclusive => 'Unclear',
  };

  DepthJudgement copyWith({
    DepthStatus? status,
    DepthRule? rule,
    double? marginMeters,
    double? confidence,
    String? note,
  }) {
    return DepthJudgement(
      status: status ?? this.status,
      rule: rule ?? this.rule,
      marginMeters: marginMeters ?? this.marginMeters,
      confidence: confidence ?? this.confidence,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'status': status.name,
    'rule': rule.name,
    'marginMeters': marginMeters,
    'confidence': confidence,
    if (note != null) 'note': note,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DepthJudgement &&
            other.status == status &&
            other.rule == rule &&
            other.marginMeters == marginMeters &&
            other.confidence == confidence &&
            other.note == note;
  }

  @override
  int get hashCode => Object.hash(status, rule, marginMeters, confidence, note);
}

/// A technical rule judged in addition to depth.
enum LiftCheckKind {
  /// The rep finished locked out.
  lockout,

  /// The bar never moved down during the ascent.
  steadyAscent;

  String get label => switch (this) {
    LiftCheckKind.lockout => 'Lockout',
    LiftCheckKind.steadyAscent => 'No downward movement',
  };
}

/// The outcome of one [LiftCheckKind] for one rep.
class LiftCheck {
  const LiftCheck({required this.kind, required this.status, this.detail});

  factory LiftCheck.fromJson(Map<String, dynamic> json) => LiftCheck(
    kind: enumByNameOr(LiftCheckKind.values, json['kind'], LiftCheckKind.lockout),
    status: enumByNameOr(
      DepthStatus.values,
      json['status'],
      DepthStatus.inconclusive,
    ),
    detail: json['detail'] as String?,
  );

  final LiftCheckKind kind;
  final DepthStatus status;

  /// What was measured, in words the athlete can use.
  final String? detail;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'kind': kind.name,
    'status': status.name,
    if (detail != null) 'detail': detail,
  };

  @override
  bool operator ==(Object other) =>
      other is LiftCheck &&
      other.kind == kind &&
      other.status == status &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, status, detail);
}

/// A sampled barbell position along the movement path.
///
/// Coordinates are normalised (0..1) against the analysed video frame, so the
/// path survives rotation and resolution changes. Kept optional per rep to avoid
/// bloating storage; Phase 4 draws it over the video.
class BarPathPoint {
  const BarPathPoint({
    required this.x,
    required this.y,
    required this.timestampSeconds,
  });

  factory BarPathPoint.fromJson(Map<String, dynamic> json) {
    return BarPathPoint(
      x: asDouble(json['x']),
      y: asDouble(json['y']),
      timestampSeconds: asDouble(json['t']),
    );
  }

  final double x;
  final double y;
  final double timestampSeconds;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'x': x,
    'y': y,
    't': timestampSeconds,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is BarPathPoint &&
            other.x == x &&
            other.y == y &&
            other.timestampSeconds == timestampSeconds;
  }

  @override
  int get hashCode => Object.hash(x, y, timestampSeconds);
}

/// A single repetition: its kinematics plus the depth verdict.
class Rep {
  const Rep({
    required this.index,
    required this.metrics,
    required this.depth,
    this.startOffset = Duration.zero,
    this.endOffset = Duration.zero,
    this.barPath = const <BarPathPoint>[],
    this.quality,
    this.checks = const <LiftCheck>[],
  });

  factory Rep.fromJson(Map<String, dynamic> json) {
    return Rep(
      index: asInt(json['index']),
      metrics: Metrics.fromJson(asJsonMap(json['metrics'])),
      depth: DepthJudgement.fromJson(asJsonMap(json['depth'])),
      startOffset: microsToDuration(json['startOffsetUs']),
      endOffset: microsToDuration(json['endOffsetUs']),
      barPath: asJsonList<BarPathPoint>(json['barPath'], BarPathPoint.fromJson),
      quality: json['quality'] == null
          ? null
          : RepQuality.fromJson(asJsonMap(json['quality'])),
      checks: asJsonList<LiftCheck>(json['checks'], LiftCheck.fromJson),
    );
  }

  /// 0-based index inside the set.
  final int index;

  final Metrics metrics;
  final DepthJudgement depth;

  /// Offsets relative to the start of the (trimmed) video.
  final Duration startOffset;
  final Duration endOffset;

  final List<BarPathPoint> barPath;

  /// Score and joint-angle extremes for this rep, when it was analysed by a
  /// build that computes them. `null` for reps logged before quality scoring
  /// existed or from an older stored set.
  final RepQuality? quality;

  /// Rules other than depth. Empty for reps stored before they were judged.
  final List<LiftCheck> checks;

  Duration get duration => endOffset - startOffset;

  bool get isDepthValid => depth.isPassed;

  /// The call on the whole rep.
  ///
  /// One broken rule fails it. It only passes when every rule was seen and met: a rep
  /// whose depth was hidden is "unclear", never "good".
  DepthStatus get verdict {
    if (depth.status == DepthStatus.failed ||
        checks.any((check) => check.status == DepthStatus.failed)) {
      return DepthStatus.failed;
    }
    final depthMet = depth.isPassed || depth.rule == DepthRule.none;
    final known = depth.isPassed || checks.isNotEmpty;
    return depthMet &&
            known &&
            checks.every((check) => check.status == DepthStatus.passed)
        ? DepthStatus.passed
        : DepthStatus.inconclusive;
  }

  Rep copyWith({
    int? index,
    Metrics? metrics,
    DepthJudgement? depth,
    Duration? startOffset,
    Duration? endOffset,
    List<BarPathPoint>? barPath,
    RepQuality? quality,
    List<LiftCheck>? checks,
  }) {
    return Rep(
      index: index ?? this.index,
      metrics: metrics ?? this.metrics,
      depth: depth ?? this.depth,
      startOffset: startOffset ?? this.startOffset,
      endOffset: endOffset ?? this.endOffset,
      barPath: barPath ?? this.barPath,
      quality: quality ?? this.quality,
      checks: checks ?? this.checks,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'index': index,
    'metrics': metrics.toJson(),
    'depth': depth.toJson(),
    'startOffsetUs': startOffset.inMicroseconds,
    'endOffsetUs': endOffset.inMicroseconds,
    'barPath': barPath.map((point) => point.toJson()).toList(growable: false),
    if (quality != null) 'quality': quality!.toJson(),
    if (checks.isNotEmpty)
      'checks': checks.map((check) => check.toJson()).toList(growable: false),
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! Rep) {
      return false;
    }
    if (other.index != index ||
        other.metrics != metrics ||
        other.depth != depth ||
        other.startOffset != startOffset ||
        other.endOffset != endOffset ||
        other.quality != quality ||
        other.checks.length != checks.length ||
        other.barPath.length != barPath.length) {
      return false;
    }
    for (var i = 0; i < checks.length; i++) {
      if (other.checks[i] != checks[i]) {
        return false;
      }
    }
    for (var i = 0; i < barPath.length; i++) {
      if (other.barPath[i] != barPath[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    index,
    metrics,
    depth,
    startOffset,
    endOffset,
    quality,
    Object.hashAll(checks),
    Object.hashAll(barPath),
  );
}
