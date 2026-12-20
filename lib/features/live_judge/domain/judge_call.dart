import 'competition_lift.dart';
import 'set_plan.dart';

/// What a referee call is.
enum JudgeCallKind {
  /// A command: "Start!", "Squat!", "Press!", "Rack!", "Finish!".
  command,

  /// A counted rep, or the previous count repeated with a fault.
  count,

  /// The verdict on a single attempt: "Good lift!" or "No lift! Depth!".
  verdict;

  static JudgeCallKind fromName(String? name) {
    for (final kind in values) {
      if (kind.name == name) {
        return kind;
      }
    }
    return JudgeCallKind.command;
  }
}

/// Why a rep does not count, with the word the referee says.
enum JudgeFault {
  /// Squat not deep enough.
  depth('Depth!'),

  /// Dip not deep enough (ISF: "Angle!").
  angle('Angle!'),

  /// Chin not over the bar (ISF: "Chin!").
  chin('Chin!'),

  /// Muscle-up that did not get above the bar.
  transition('Transition!'),

  /// Arms not locked at the end of the rep (ISF: "Elbows!").
  elbows('Elbows!'),

  /// Knees not locked at the end of a squat.
  knees('Knees!'),

  /// Down again during the way up (ISF: "Double move!").
  doubleMove('Double move!'),

  /// Bench pressed before the bar was still on the chest.
  press('Press!'),

  /// Moved before the pause was over.
  pause('Pause!'),

  /// Lowered faster than the planned tempo.
  tempo('Tempo!'),

  /// Deadlift not locked out at the top: knees or hips still bent.
  lockout('Lockout!'),

  /// Deadlift lowered before the "Down!" command.
  early('Too early!'),

  /// Competition: the attempt did not start within the time allowed.
  time('Time!');

  const JudgeFault(this.word);

  final String word;

  static JudgeFault? fromName(String? name) {
    for (final fault in values) {
      if (fault.name == name) {
        return fault;
      }
    }
    return null;
  }
}

/// One thing the referee said, at a moment of the recording.
class JudgeCall {
  const JudgeCall({
    required this.at,
    required this.kind,
    required this.text,
    this.rep,
    this.isGood,
    this.fault,
    this.tempo,
  });

  factory JudgeCall.fromJson(Map<String, dynamic> json) => JudgeCall(
    at: Duration(microseconds: (json['atUs'] as num?)?.toInt() ?? 0),
    kind: JudgeCallKind.fromName(json['kind'] as String?),
    text: json['text'] as String? ?? '',
    rep: (json['rep'] as num?)?.toInt(),
    isGood: json['good'] as bool?,
    fault: JudgeFault.fromName(json['fault'] as String?),
    tempo: json['tempo'] is Map
        ? RepTempo.fromJson((json['tempo'] as Map).cast<String, dynamic>())
        : null,
  );

  /// Time from the start of judging (and of the recording, when one was made).
  final Duration at;
  final JudgeCallKind kind;

  /// What was said.
  final String text;

  /// Which rep the call is about, from 1.
  final int? rep;

  /// For a count or a verdict: whether the rep counted.
  final bool? isGood;
  final JudgeFault? fault;

  /// For a count or a verdict: how long the rep took.
  final RepTempo? tempo;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'atUs': at.inMicroseconds,
    'kind': kind.name,
    'text': text,
    'rep': ?rep,
    'good': ?isGood,
    'fault': ?fault?.name,
    'tempo': ?tempo?.toJson(),
  };

  @override
  String toString() =>
      '${(at.inMilliseconds / 1000).toStringAsFixed(2)}s "$text"';
}

/// The referee's calls on one recording: the athlete's VAR.
class JudgeLog {
  const JudgeLog({
    required this.clipId,
    required this.lift,
    required this.mode,
    required this.calls,
    required this.recordedAt,
    this.plan = SetPlan.free,
    this.attempt,
    this.kg,
  });

  factory JudgeLog.fromJson(Map<String, dynamic> json) => JudgeLog(
    clipId: json['clipId'] as String? ?? '',
    lift:
        CompetitionLift.fromName(json['lift'] as String?) ??
        CompetitionLift.squat,
    mode: JudgingMode.fromName(json['mode'] as String?),
    calls: <JudgeCall>[
      for (final call in (json['calls'] as List?) ?? const <Object?>[])
        if (call is Map) JudgeCall.fromJson(call.cast<String, dynamic>()),
    ],
    recordedAt:
        DateTime.tryParse(json['recordedAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    plan: json['plan'] is Map
        ? SetPlan.fromJson((json['plan'] as Map).cast<String, dynamic>())
        : SetPlan.free,
    attempt: (json['attempt'] as num?)?.toInt(),
    kg: (json['kg'] as num?)?.toDouble(),
  );

  final String clipId;
  final CompetitionLift lift;
  final JudgingMode mode;
  final List<JudgeCall> calls;
  final DateTime recordedAt;

  /// The pause, tempo and reps the set was judged against.
  final SetPlan plan;

  /// The competition attempt this was, numbered in the order judged; `null` in
  /// training.
  final int? attempt;

  /// The weight declared for the competition attempt. Only on recordings from
  /// before the meet's own software kept the weights.
  final double? kg;

  /// Reps judged, counted and failed.
  Iterable<JudgeCall> get judged => calls.where(
    (call) => call.kind != JudgeCallKind.command && call.isGood != null,
  );
  int get goodReps => judged.where((call) => call.isGood!).length;
  int get noReps => judged.where((call) => !call.isGood!).length;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'clipId': clipId,
    'lift': lift.name,
    'mode': mode.name,
    'calls': <Map<String, dynamic>>[for (final call in calls) call.toJson()],
    'recordedAt': recordedAt.toIso8601String(),
    'plan': plan.toJson(),
    'attempt': ?attempt,
    'kg': ?kg,
  };
}
