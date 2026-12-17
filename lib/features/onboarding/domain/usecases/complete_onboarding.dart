import '../../../../core/usecases/use_case.dart';
import '../../../../domain/entities/measurement_unit.dart';
import '../../../../domain/entities/user_profile.dart';
import '../../../../domain/repositories/settings_repository.dart';
import '../../../../domain/repositories/user_profile_repository.dart';

/// Input for [CompleteOnboarding].
class CompleteOnboardingInput {
  const CompleteOnboardingInput({
    required this.weightUnit,
    required this.experience,
    this.heightCm,
  });

  final MeasurementUnit weightUnit;
  final ExperienceLevel experience;

  /// Optional standing height in centimetres, used for scale calibration.
  final double? heightCm;
}

/// Persists the athlete's onboarding choices and flips the first-run flag.
///
/// Written as a use case (not two repository calls in the widget) because it is
/// a single business transaction: if saving the profile fails, onboarding must
/// not be marked complete.
class CompleteOnboarding
    extends GuardedUseCase<UserProfile, CompleteOnboardingInput> {
  const CompleteOnboarding({
    required this._profileRepository,
    required this._settingsRepository,
  });

  final UserProfileRepository _profileRepository;
  final SettingsRepository _settingsRepository;

  @override
  Future<UserProfile> execute(CompleteOnboardingInput input) async {
    final profile = await _profileRepository.update(
      (current) => current.copyWith(
        experience: input.experience,
        heightCm: input.heightCm,
      ),
    );

    // Units are an app preference, and completing this write also flips the
    // first-run flag — one atomic settings document instead of two writes.
    await _settingsRepository.update(
      (settings) => settings.copyWith(
        weightUnit: input.weightUnit,
        onboardingCompleted: true,
      ),
    );

    return profile;
  }
}
