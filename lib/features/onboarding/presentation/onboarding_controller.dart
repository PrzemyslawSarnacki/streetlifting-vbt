import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../domain/entities/measurement_unit.dart';
import '../../../domain/entities/user_profile.dart';
import '../domain/usecases/complete_onboarding.dart';

/// Immutable UI state for the first-run flow.
class OnboardingDraft {
  const OnboardingDraft({
    this.pageIndex = 0,
    this.weightUnit = MeasurementUnit.kilograms,
    this.experience = ExperienceLevel.intermediate,
    this.heightCm,
    this.isSubmitting = false,
    this.errorMessage,
  });

  final int pageIndex;
  final MeasurementUnit weightUnit;
  final ExperienceLevel experience;

  /// Standing height in centimetres, when the athlete supplied it.
  ///
  /// Optional because the flow must not be blocked by a number the app can fall back
  /// on — but asked here because it is the ruler every plate-less clip depends on, and
  /// an athlete who is never asked will never find it later.
  final double? heightCm;

  final bool isSubmitting;
  final String? errorMessage;

  bool get isFirstPage => pageIndex == 0;

  OnboardingDraft copyWith({
    int? pageIndex,
    MeasurementUnit? weightUnit,
    ExperienceLevel? experience,
    double? heightCm,
    bool clearHeight = false,
    bool? isSubmitting,
    String? errorMessage,
    bool clearError = false,
  }) {
    return OnboardingDraft(
      pageIndex: pageIndex ?? this.pageIndex,
      weightUnit: weightUnit ?? this.weightUnit,
      experience: experience ?? this.experience,
      heightCm: clearHeight ? null : (heightCm ?? this.heightCm),
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final completeOnboardingProvider = Provider<CompleteOnboarding>(
  (ref) => CompleteOnboarding(
    profileRepository: ref.watch(userProfileRepositoryProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
  ),
);

/// Owns the first-run flow: page navigation plus the final commit.
///
/// Kept separate from the widget so the flow is testable without pumping a
/// `PageView`, and so it can be resumed/replayed later (e.g. "redo setup").
class OnboardingController extends Notifier<OnboardingDraft> {
  @override
  OnboardingDraft build() => const OnboardingDraft();

  void goToPage(int index) {
    if (index == state.pageIndex) {
      return;
    }
    state = state.copyWith(pageIndex: index);
  }

  void selectUnit(MeasurementUnit unit) {
    state = state.copyWith(weightUnit: unit);
  }

  void selectExperience(ExperienceLevel level) {
    state = state.copyWith(experience: level);
  }

  /// Records a height in centimetres, or clears it when [centimetres] is `null`.
  void selectHeight(double? centimetres) {
    state = centimetres == null
        ? state.copyWith(clearHeight: true)
        : state.copyWith(heightCm: centimetres);
  }

  /// Commits the draft. Returns `true` when onboarding was persisted.
  Future<bool> complete() async {
    if (state.isSubmitting) {
      return false;
    }
    state = state.copyWith(isSubmitting: true, clearError: true);

    final result = await ref.read(completeOnboardingProvider)(
      CompleteOnboardingInput(
        weightUnit: state.weightUnit,
        experience: state.experience,
        heightCm: state.heightCm,
      ),
    );

    return result.when(
      success: (_) {
        state = state.copyWith(isSubmitting: false);
        // Settings drive the routing decision on next launch.
        ref
          ..invalidate(appSettingsProvider)
          ..invalidate(userProfileProvider);
        return true;
      },
      failure: (failure) {
        state = state.copyWith(
          isSubmitting: false,
          errorMessage: failure.userMessage,
        );
        return false;
      },
    );
  }
}

final onboardingControllerProvider =
    NotifierProvider<OnboardingController, OnboardingDraft>(
      OnboardingController.new,
    );
