import '../../../../domain/entities/exercise.dart';

/// Where the camera should be relative to the lifter.
///
/// This matters more than any other single setup choice: velocity is measured as
/// vertical travel in the image, so a camera at 45° measures *part* of the motion and
/// silently reports every rep as slower than it was. The app cannot recover from a bad
/// angle, so it has to prevent one.
enum CameraView {
  /// Perpendicular to the lifter's sagittal plane. Required for all six lifts.
  side,

  /// Facing the lifter. Useful for spotting asymmetry, useless for velocity.
  front;

  String get label => switch (this) {
    CameraView.side => 'Side-on',
    CameraView.front => 'Front-on',
  };

  String get instruction => switch (this) {
    CameraView.side => 'Stand so the camera looks at your side.',
    CameraView.front => 'Stand facing the camera.',
  };
}

/// How much of the frame the lifter should fill.
enum FramingDistance {
  /// Camera roughly 2–3 m away, athlete fills the frame top-to-bottom.
  close,

  /// Camera 4 m or more away.
  far;

  String get instruction => switch (this) {
    FramingDistance.close =>
      'Move back until your whole body fits with a little headroom.',
    FramingDistance.far =>
      'Move closer — fill the frame with your body, not the room.',
  };
}

/// One actionable tip with a reason attached.
///
/// Tips carry [why] because a bare instruction ("put the phone lower") gets ignored,
/// while the reason ("otherwise the bar overlaps your head and the pose model loses
/// your shoulders") gets followed.
class FilmingTip {
  const FilmingTip({
    required this.title,
    required this.detail,
    required this.why,
    this.severity = TipSeverity.helpful,
  });

  final String title;
  final String detail;
  final String why;
  final TipSeverity severity;
}

/// How much a tip matters.
enum TipSeverity {
  /// Without this the analysis may fail outright.
  critical,

  /// Without this the measurement loses accuracy.
  important,

  /// Improves the experience.
  helpful;

  String get label => switch (this) {
    TipSeverity.critical => 'Required',
    TipSeverity.important => 'Recommended',
    TipSeverity.helpful => 'Tip',
  };
}

/// Filming instructions for one movement.
///
/// A value object rather than copy sprinkled through widgets, so the onboarding flow,
/// the record screen's overlay and the error-recovery cards all say the same thing.
class FilmingGuide {
  const FilmingGuide({
    required this.movement,
    required this.cameraView,
    required this.framing,
    required this.landmarksThatMustBeVisible,
    required this.tips,
  });

  final MovementPattern movement;
  final CameraView cameraView;
  final FramingDistance framing;

  /// Joints the pipeline needs; the record screen uses these for its overlay labels.
  final List<String> landmarksThatMustBeVisible;

  final List<FilmingTip> tips;

  /// Tips the athlete must satisfy for a trustworthy measurement.
  List<FilmingTip> get criticalTips =>
      tips.where((tip) => tip.severity == TipSeverity.critical).toList();

  /// One-line summary for list rows.
  String get summary => '${cameraView.label} · ${switch (movement) {
    MovementPattern.squat => 'full body in frame',
    MovementPattern.benchPress => 'bench and hands in frame',
    MovementPattern.deadlift => 'full body in frame',
    MovementPattern.pullUp => 'bar to feet in frame',
    MovementPattern.dip => 'bar to hips in frame',
    MovementPattern.muscleUp => 'bar to feet in frame',
  }}';

  /// Resolves the guide for a movement.
  static FilmingGuide forMovement(MovementPattern movement) {
    return switch (movement) {
      MovementPattern.squat => _squat,
      MovementPattern.benchPress => _bench,
      MovementPattern.deadlift => _deadlift,
      MovementPattern.pullUp => _pullUp,
      MovementPattern.dip => _dip,
      MovementPattern.muscleUp => _muscleUp,
    };
  }

  static const FilmingGuide _squat = FilmingGuide(
    movement: MovementPattern.squat,
    cameraView: CameraView.side,
    framing: FramingDistance.close,
    landmarksThatMustBeVisible: <String>[
      'shoulders',
      'hips',
      'knees',
      'ankles',
    ],
    tips: <FilmingTip>[
      FilmingTip(
        title: 'Film from the side',
        detail:
            'Place the phone at hip height, directly to your side, about 2–3 m away.',
        why:
            'Depth judgement compares your hip crease to the top of your knee. From '
            'the front those two points sit on top of each other.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Keep your whole body in frame',
        detail:
            'You should see the bar and both feet, with a little space above your head.',
        why:
            'The app uses your full height to convert pixels into metres. If your feet '
            'are cropped it has to guess, and every measurement scales with that guess.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Put the phone lower than your shoulders',
        detail: 'Waist or hip height is ideal.',
        why:
            'A high phone looks down on the bar, so the bar appears to move less than it '
            'does and your velocity reads slow.',
        severity: TipSeverity.important,
      ),
      FilmingTip(
        title: 'Light the lifter, not the room',
        detail:
            'Face a window or a light. Avoid filming with a bright window behind you.',
        why:
            'Backlighting turns you into a silhouette, and the pose model needs to see '
            'your joint outlines.',
        severity: TipSeverity.important,
      ),
    ],
  );

  static const FilmingGuide _bench = FilmingGuide(
    movement: MovementPattern.benchPress,
    cameraView: CameraView.side,
    framing: FramingDistance.close,
    landmarksThatMustBeVisible: <String>['wrists', 'elbows', 'shoulders'],
    tips: <FilmingTip>[
      FilmingTip(
        title: 'Film the end of the bench',
        detail:
            'Position the phone beside your head end, at bench height, looking along '
            'the bar.',
        why:
            'The bar must be visible for its full travel. Filming from the foot end '
            'hides the bar behind your arms at lockout.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Keep your hands in frame',
        detail: 'Both wrists should stay visible for every rep.',
        why:
            'On a bench press your hands follow the bar and your torso is pinned, so the '
            'wrists are the measurement. Cropped hands means no measurement.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Do not film from above',
        detail: 'A side view at bench height, not a standing view.',
        why:
            'From above, bar travel is foreshortened to almost nothing and velocity '
            'collapses toward zero.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Use a rack with clear access on one side',
        detail: 'Avoid uprights that sit between the phone and the bar.',
        why:
            'A rack upright in front of the bar splits the plate detection into two '
            'half-circles and it stops being recognised.',
        severity: TipSeverity.important,
      ),
    ],
  );

  static const FilmingGuide _deadlift = FilmingGuide(
    movement: MovementPattern.deadlift,
    cameraView: CameraView.side,
    framing: FramingDistance.far,
    landmarksThatMustBeVisible: <String>['shoulders', 'hips', 'knees', 'ankles'],
    tips: <FilmingTip>[
      FilmingTip(
        title: 'Film from the side, standing back',
        detail: 'About 3–4 m away at knee height.',
        why:
            'A deadlift travels further than a squat, and a plate at the bottom of the '
            'pull is close to the floor. Standing back keeps the whole path in frame.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Show the plates, not just the bar',
        detail: 'Both ends of the bar should be visible if possible.',
        why:
            'The plate is the app\'s ruler. A visible plate makes the metre conversion '
            'exact instead of estimated from body proportions.',
        severity: TipSeverity.important,
      ),
      FilmingTip(
        title: 'Do not stand in front of the lifter',
        detail: 'Front-on deadlift video cannot be measured.',
        why:
            'Bar travel is vertical, and from the front that motion is directly toward '
            'the camera — invisible.',
        severity: TipSeverity.critical,
      ),
    ],
  );

  static const FilmingGuide _pullUp = FilmingGuide(
    movement: MovementPattern.pullUp,
    cameraView: CameraView.side,
    framing: FramingDistance.close,
    landmarksThatMustBeVisible: <String>['shoulders', 'elbows', 'wrists'],
    tips: <FilmingTip>[
      FilmingTip(
        title: 'Frame the bar and your feet',
        detail: 'The bar must be visible above you and your feet below.',
        why:
            'Your height in the image is the metre scale. Cropping your feet makes the '
            'app overestimate how far you moved.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Film from the side, slightly back',
        detail: 'Your shoulders should be clearly visible.',
        why:
            'Your hands are fixed on the bar, so the shoulders are what the app tracks. '
            'From the front they are hidden behind your arms.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Keep the hanging weight out of the way',
        detail: 'A dip belt plate near your feet is fine — just do not strap it high.',
        why:
            'A plate at chest height gets mistaken for the load and produces a metre '
            'scale off by a factor of two.',
        severity: TipSeverity.important,
      ),
    ],
  );

  static const FilmingGuide _dip = FilmingGuide(
    movement: MovementPattern.dip,
    cameraView: CameraView.side,
    framing: FramingDistance.close,
    landmarksThatMustBeVisible: <String>[
      'shoulders',
      'elbows',
      'hips',
    ],
    tips: <FilmingTip>[
      FilmingTip(
        title: 'Film from the side',
        detail: 'Phone at chest height, about 2 m away.',
        why:
            'Depth in a dip is "upper arm parallel to the floor", which is only visible '
            'from the side.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Show the bar and your hips',
        detail: 'Frame from the top of the bar down to your hips.',
        why:
            'The app tracks your shoulders moving toward the bar. Without the bar in '
            'frame there is no reference for the bottom position.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Keep the hanging plate visible',
        detail:
            'Let the belt weight hang at your hips where the camera can see it, and '
            'avoid a towel covering it.',
        why:
            'The plate is the app\'s ruler and its most reliable measurement of how far '
            'you moved. Losing it falls back to joint tracking, which is noisier.',
        severity: TipSeverity.important,
      ),
      FilmingTip(
        title: 'Clear the dip bars of clutter',
        detail: 'No towel, bag or second person in frame.',
        why:
            'The pose model is allowed to see several bodies; the largest one wins. A '
            'bystander walking through can become the lifter.',
        severity: TipSeverity.important,
      ),
    ],
  );

  static const FilmingGuide _muscleUp = FilmingGuide(
    movement: MovementPattern.muscleUp,
    cameraView: CameraView.side,
    framing: FramingDistance.close,
    landmarksThatMustBeVisible: <String>[
      'shoulders',
      'elbows',
      'wrists',
      'hips',
    ],
    tips: <FilmingTip>[
      FilmingTip(
        title: 'Frame the bar, your feet, and everything between',
        detail: 'A muscle-up travels further than a pull-up — allow extra room.',
        why:
            'The rep spans a pull and a press. If the top of the press leaves the frame '
            'the rep is truncated and its ROM is under-reported.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Film from the side',
        detail: 'The bar and your shoulders must both be visible throughout.',
        why:
            'The transition is a rotation. From the side it is measurable motion; from '
            'the front it is depth.',
        severity: TipSeverity.critical,
      ),
      FilmingTip(
        title: 'Expect a longer rep than a pull-up',
        detail: 'The app counts a muscle-up only when the full pull-and-press completes.',
        why:
            'Partial reps that finish in the transition are excluded on purpose, so a set '
            'can report fewer reps than you feel you did.',
        severity: TipSeverity.helpful,
      ),
    ],
  );
}
