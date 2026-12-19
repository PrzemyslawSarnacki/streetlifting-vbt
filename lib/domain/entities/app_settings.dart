import '../../core/constants/analysis_constants.dart';
import '../../core/utils/json_reader.dart';
import 'depth_standard.dart';
import 'measurement_unit.dart';

/// Which on-device pose engine to run.
enum PoseEngineKind {
  /// Deterministic synthetic poses — no native dependencies, used in Phase 1
  /// and in tests so the pipeline is verifiable without hardware.
  mock,

  /// MediaPipe BlazePose through ML Kit's Pose Detection.
  mlKit;

  String get label => switch (this) {
    PoseEngineKind.mock => 'Mock (deterministic)',
    PoseEngineKind.mlKit => 'MediaPipe BlazePose (on-device)',
  };
}

/// User- and app-level preferences.
///
/// [onboardingCompleted] lives here (not on the profile) because it describes
/// the app installation rather than the athlete.
class AppSettings {
  const AppSettings({
    this.weightUnit = MeasurementUnit.kilograms,
    this.poseEngine = PoseEngineKind.mlKit,
    this.autoTrimVideo = true,
    this.targetFrameRate = TrackingLimits.preferredFrameRate,
    this.hapticsEnabled = true,
    this.onboardingCompleted = false,
    this.dipDepthStandard = DipDepthStandard.upperArmBelowHorizontal,
    this.rpeEstimationEnabled = true,
    this.showRepsInReserve = true,
    this.lastExerciseId,
  });

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    const defaults = AppSettings();
    return AppSettings(
      weightUnit: enumByNameOr(
        MeasurementUnit.values,
        json['weightUnit'],
        defaults.weightUnit,
      ),
      poseEngine: enumByNameOr(
        PoseEngineKind.values,
        json['poseEngine'],
        defaults.poseEngine,
      ),
      autoTrimVideo: asBool(
        json['autoTrimVideo'],
        fallback: defaults.autoTrimVideo,
      ),
      targetFrameRate: asInt(
        json['targetFrameRate'],
        fallback: defaults.targetFrameRate,
      ),
      hapticsEnabled: asBool(
        json['hapticsEnabled'],
        fallback: defaults.hapticsEnabled,
      ),
      onboardingCompleted: asBool(json['onboardingCompleted']),
      dipDepthStandard: enumByNameOr(
        DipDepthStandard.values,
        json['dipDepthStandard'],
        defaults.dipDepthStandard,
      ),
      rpeEstimationEnabled: asBool(
        json['rpeEstimationEnabled'],
        fallback: defaults.rpeEstimationEnabled,
      ),
      showRepsInReserve: asBool(
        json['showRepsInReserve'],
        fallback: defaults.showRepsInReserve,
      ),
      lastExerciseId: json['lastExerciseId'] is String
          ? json['lastExerciseId'] as String
          : null,
    );
  }

  final MeasurementUnit weightUnit;
  final PoseEngineKind poseEngine;

  /// Keep only the lift window in the stored clip (Phase 3).
  final bool autoTrimVideo;

  /// Capture rate in fps; clamped to the supported range on read.
  final int targetFrameRate;

  final bool hapticsEnabled;

  /// Whether the first-run flow has been completed.
  final bool onboardingCompleted;

  /// Which depth standard a dip is judged against.
  ///
  /// Lives in settings rather than on the exercise because it is a competition
  /// rule the athlete trains under, not a property of the movement: the same
  /// weighted dip is judged differently by different federations.
  final DipDepthStandard dipDepthStandard;

  /// Whether the app estimates RPE from velocity at all.
  ///
  /// Off means the athlete rates every set themselves and the app never offers a
  /// number. Some lifters find a velocity-derived RPE actively distracting, and an
  /// estimate they do not trust is worse than no estimate — so this is a real switch,
  /// not a display toggle. Manual RPE entry keeps working either way.
  final bool rpeEstimationEnabled;

  /// Whether to show reps in reserve next to the RPE.
  ///
  /// Purely presentational, unlike [rpeEstimationEnabled]: RIR is the same information
  /// as RPE expressed differently, so hiding it hides nothing.
  final bool showRepsInReserve;

  /// The exercise last chosen on the Train screen, so a restart does not quietly
  /// switch the athlete back to the first one in the list.
  final String? lastExerciseId;

  bool get isImperial => weightUnit.isImperial;

  /// Capture rate guaranteed to be inside the supported range.
  ///
  /// `num.clamp` returns `num`, hence the explicit `toInt()`; the clamp also
  /// protects the pipeline from a hand-edited or migrated settings document.
  int get effectiveFrameRate => targetFrameRate
      .clamp(
        TrackingLimits.minimumFrameRate,
        TrackingLimits.preferredFrameRate,
      )
      .toInt();

  AppSettings copyWith({
    MeasurementUnit? weightUnit,
    PoseEngineKind? poseEngine,
    bool? autoTrimVideo,
    int? targetFrameRate,
    bool? hapticsEnabled,
    bool? onboardingCompleted,
    DipDepthStandard? dipDepthStandard,
    bool? rpeEstimationEnabled,
    bool? showRepsInReserve,
    String? lastExerciseId,
  }) {
    return AppSettings(
      weightUnit: weightUnit ?? this.weightUnit,
      poseEngine: poseEngine ?? this.poseEngine,
      autoTrimVideo: autoTrimVideo ?? this.autoTrimVideo,
      targetFrameRate: targetFrameRate ?? this.targetFrameRate,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      dipDepthStandard: dipDepthStandard ?? this.dipDepthStandard,
      rpeEstimationEnabled: rpeEstimationEnabled ?? this.rpeEstimationEnabled,
      showRepsInReserve: showRepsInReserve ?? this.showRepsInReserve,
      lastExerciseId: lastExerciseId ?? this.lastExerciseId,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'weightUnit': weightUnit.name,
    'poseEngine': poseEngine.name,
    'autoTrimVideo': autoTrimVideo,
    'targetFrameRate': targetFrameRate,
    'hapticsEnabled': hapticsEnabled,
    'onboardingCompleted': onboardingCompleted,
    'dipDepthStandard': dipDepthStandard.name,
    'rpeEstimationEnabled': rpeEstimationEnabled,
    'showRepsInReserve': showRepsInReserve,
    'lastExerciseId': lastExerciseId,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppSettings &&
            other.weightUnit == weightUnit &&
            other.poseEngine == poseEngine &&
            other.autoTrimVideo == autoTrimVideo &&
            other.targetFrameRate == targetFrameRate &&
            other.hapticsEnabled == hapticsEnabled &&
            other.onboardingCompleted == onboardingCompleted &&
            other.dipDepthStandard == dipDepthStandard &&
            other.rpeEstimationEnabled == rpeEstimationEnabled &&
            other.showRepsInReserve == showRepsInReserve &&
            other.lastExerciseId == lastExerciseId;
  }

  @override
  int get hashCode => Object.hash(
    weightUnit,
    poseEngine,
    autoTrimVideo,
    targetFrameRate,
    hapticsEnabled,
    onboardingCompleted,
    dipDepthStandard,
    rpeEstimationEnabled,
    showRepsInReserve,
    lastExerciseId,
  );
}
