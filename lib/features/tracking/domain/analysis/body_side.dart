import '../pose_estimator.dart';

/// Which side of the body the camera can see.
enum BodySide { left, right, both }

/// Finds the visible side and removes the other one.
///
/// ## Why the hidden side has to go
///
/// Filmed from the side, the far arm and leg are behind the athlete. The pose model does
/// not leave them out: it invents them, and reports the invented shoulder and hip with
/// confidence near 1.0. On real dips the invented shoulder sat about 10 cm below the real
/// one, so averaging the two turned every parallel dip into a deep one.
///
/// Elbows, wrists, knees and ankles do come back with an honest confidence, so they decide
/// which side is visible, and then the whole other side is dropped.
abstract final class BodySideSelector {
  static const List<String> _limbs = <String>['elbow', 'wrist', 'knee', 'ankle'];

  /// Confidence lead one side needs over the other to be called the visible one.
  static const double _minimumLead = 0.12;

  /// Decided once for the clip: the athlete does not turn round mid-set, and switching
  /// sides between frames would make the measured joint jump.
  static BodySide select(Iterable<PoseFrame> poses) {
    var left = 0.0;
    var right = 0.0;
    var count = 0;
    for (final pose in poses) {
      for (final limb in _limbs) {
        left += pose.jointNamed('left_$limb')?.confidence ?? 0;
        right += pose.jointNamed('right_$limb')?.confidence ?? 0;
        count++;
      }
    }
    if (count == 0) {
      return BodySide.both;
    }
    final lead = (left - right) / count;
    if (lead > _minimumLead) {
      return BodySide.left;
    }
    return lead < -_minimumLead ? BodySide.right : BodySide.both;
  }

  /// [pose] without the joints of the hidden side.
  static PoseFrame visible(PoseFrame pose, BodySide side) {
    final hidden = switch (side) {
      BodySide.left => 'right_',
      BodySide.right => 'left_',
      BodySide.both => null,
    };
    if (hidden == null) {
      return pose;
    }
    return PoseFrame(
      timestamp: pose.timestamp,
      joints: <Joint>[
        for (final joint in pose.joints)
          if (!joint.name.startsWith(hidden)) joint,
      ],
      bodyScaleMeters: pose.bodyScaleMeters,
    );
  }
}
