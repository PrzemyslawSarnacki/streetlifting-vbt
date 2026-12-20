import 'dart:math' as math;

import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

/// Seconds of standing still in the start position before a scripted movement.
const double setupLead = 4;

/// Synthetic side-on athletes for the live referee's tests, in isotropic coordinates.

typedef P = ({double x, double y});

/// A movement as key positions over time: `(seconds, q)`, played at [fps].
///
/// `q` is how far into the rep the athlete is, `0` the start position and `1` the
/// deepest (or highest) point of a full rep.
///
/// The athlete first holds the first position for [lead] seconds: with no setup seen
/// (no walk-out, no getting onto the bars), the referee wants the start position held
/// for [RefereeTuning.settleWithoutSetup] before the start command.
List<(Duration, double)> script(
  List<(double, double)> keys, {
  double fps = 10,
  double lead = setupLead,
}) {
  if (lead > 0) {
    keys = <(double, double)>[
      (0, keys.first.$2),
      for (final (t, q) in keys) (t + lead, q),
    ];
  }
  final out = <(Duration, double)>[];
  final end = keys.last.$1;
  for (var frame = 0; frame / fps <= end + 1e-9; frame++) {
    final t = frame / fps;
    var q = keys.last.$2;
    for (var i = 0; i + 1 < keys.length; i++) {
      final (t0, q0) = keys[i];
      final (t1, q1) = keys[i + 1];
      if (t >= t0 && t <= t1) {
        q = t1 == t0 ? q1 : q0 + (q1 - q0) * (t - t0) / (t1 - t0);
        break;
      }
    }
    out.add((Duration(microseconds: (t * 1e6).round()), q));
  }
  return out;
}

/// The elbow of an arm from [shoulder] to [wrist], bent towards negative x.
P elbowFor(P shoulder, P wrist, {double upper = 0.16, double fore = 0.15}) {
  final dx = wrist.x - shoulder.x;
  final dy = wrist.y - shoulder.y;
  final d = math.min(math.sqrt(dx * dx + dy * dy), upper + fore - 1e-6);
  final a = (upper * upper - fore * fore + d * d) / (2 * d);
  final h = math.sqrt(math.max(0, upper * upper - a * a));
  final mx = shoulder.x + a * dx / d;
  final my = shoulder.y + a * dy / d;
  final first = (x: mx + h * dy / d, y: my - h * dx / d);
  final second = (x: mx - h * dy / d, y: my + h * dx / d);
  return first.x < second.x ? first : second;
}

PoseFrame poseAt(Duration at, Map<String, P> joints) => PoseFrame(
  timestamp: at,
  joints: <Joint>[
    for (final MapEntry(:key, :value) in joints.entries)
      Joint(name: key, x: value.x, y: value.y, confidence: 0.95),
  ],
);

Map<String, P> limbs(P shoulder, P? elbow, P? wrist, P hip, P knee, P ankle, {P? nose}) => {
  JointNames.leftShoulder: shoulder,
  JointNames.leftElbow: ?elbow,
  JointNames.leftWrist: ?wrist,
  JointNames.leftHip: hip,
  JointNames.leftKnee: knee,
  JointNames.leftAnkle: ankle,
  JointNames.nose: ?nose,
};

/// Dip: hands on the bars; [depth] is how far the shoulder ends below the elbow at
/// q = 1, in torso lengths (negative: above it).
Map<String, P> dipPose(double q, {double depth = 0.10}) {
  const wrist = (x: 0.50, y: 0.60);
  // Straight arms put the shoulder 0.305 above the wrists; at q = 1 the shoulder is
  // `depth` torsos (0.25) below the elbow.
  final bottom = bottomForDepth(wrist, depth * 0.25);
  final shoulderY = wrist.y - 0.305 + q * (bottom - (wrist.y - 0.305));
  final shoulder = (x: 0.52, y: shoulderY);
  final hip = (x: 0.52, y: shoulderY + 0.25);
  return limbs(
    shoulder,
    elbowFor(shoulder, wrist),
    wrist,
    hip,
    (x: 0.52, y: hip.y + 0.22),
    (x: 0.52, y: hip.y + 0.44),
  );
}

/// Shoulder height at which it sits [drop] below the elbow.
double bottomForDepth(P wrist, double drop) {
  var low = wrist.y - 0.305;
  var high = wrist.y;
  for (var i = 0; i < 60; i++) {
    final mid = (low + high) / 2;
    final shoulder = (x: 0.52, y: mid);
    final elbow = elbowFor(shoulder, wrist);
    if (shoulder.y - elbow.y < drop) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return (low + high) / 2;
}

/// Squat: [bottom] is the hip height at q = 1 relative to the knee (positive: below).
Map<String, P> squatPose(double q, {double bottom = 0.05}) {
  final knee = (x: 0.50 + 0.10 * q, y: 0.68 + 0.02 * q);
  final hipTop = 0.45;
  final hipBottom = knee.y + bottom;
  final hip = (x: 0.50 - 0.05 * q, y: hipTop + q * (hipBottom - hipTop));
  final shoulder = (x: hip.x + 0.10 * q, y: hip.y - 0.25);
  return limbs(shoulder, (x: shoulder.x + 0.05, y: shoulder.y + 0.1),
      (x: shoulder.x + 0.02, y: shoulder.y), hip, knee, (x: 0.50, y: 0.90));
}

/// Pull-up or muscle-up: hands on the bar at y 0.20. [top] is where the shoulder ends
/// at q = 1, measured as its height below the hands (negative: above the bar).
Map<String, P> hangPose(double q, {double top = 0.02}) {
  const wrist = (x: 0.50, y: 0.20);
  final shoulderY = wrist.y + 0.305 + q * (top - 0.305);
  final shoulder = (x: 0.52, y: shoulderY);
  final hip = (x: 0.52, y: shoulderY + 0.25);
  return limbs(
    shoulder,
    elbowFor(shoulder, wrist),
    wrist,
    hip,
    (x: 0.52, y: hip.y + 0.22),
    (x: 0.52, y: hip.y + 0.44),
    nose: (x: 0.56, y: shoulderY - 0.11),
  );
}


/// Deadlift, side on, the arms hanging straight from the shoulders. q = 0 is set at the
/// bar on the floor (the wrists well below the knee), q = 1 standing tall. [from] is
/// how far up the pull the bar starts (0.6: a rack pull, the wrists above the knee),
/// [top] how far it gets (under 0.9: not locked out).
Map<String, P> deadliftPose(double q, {double from = 0, double top = 1}) {
  final u = from + (top - from) * q;
  double rad(double degrees) => degrees * math.pi / 180;
  final shin = rad(25 * (1 - u));
  final thigh = rad(70 * (1 - u));
  final back = rad(60 * (1 - u));
  const ankle = (x: 0.50, y: 0.90);
  final knee = (x: ankle.x + 0.22 * math.sin(shin), y: ankle.y - 0.22 * math.cos(shin));
  final hip = (x: knee.x - 0.22 * math.sin(thigh), y: knee.y - 0.22 * math.cos(thigh));
  final shoulder = (x: hip.x + 0.25 * math.sin(back), y: hip.y - 0.25 * math.cos(back));
  return limbs(
    shoulder,
    (x: shoulder.x, y: shoulder.y + 0.16),
    (x: shoulder.x, y: shoulder.y + 0.30),
    hip,
    knee,
    ankle,
  );
}

/// [pose] moved by [dx], [dy]: walking out of the rack, standing below the dip bars.
Map<String, P> moved(Map<String, P> pose, {double dx = 0, double dy = 0}) => {
  for (final MapEntry(:key, :value) in pose.entries)
    key: (x: value.x + dx, y: value.y + dy),
};
