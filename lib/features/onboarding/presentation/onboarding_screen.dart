import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/build_context_extensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../domain/entities/measurement_unit.dart';
import '../../../domain/entities/user_profile.dart';
import 'onboarding_controller.dart';

/// First-run flow: promise of the product, how to film, then the two choices that
/// actually change behaviour (units and experience level).
///
/// Four pages, and the filming page is non-negotiable: velocity is only as good as the
/// camera angle, and an athlete who films front-on gets confidently wrong numbers on
/// their first set and never comes back. Teaching it here costs one swipe and prevents
/// the app's most damaging first impression.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  static const int _pageCount = 4;
  static const Duration _pageAnimation = Duration(milliseconds: 320);

  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int index) {
    ref.read(onboardingControllerProvider.notifier).goToPage(index);
  }

  Future<void> _finish() async {
    final success = await ref
        .read(onboardingControllerProvider.notifier)
        .complete();
    if (!mounted) {
      return;
    }
    if (success) {
      context.go(AppRoutes.tracking);
      return;
    }
    final message = ref.read(onboardingControllerProvider).errorMessage;
    if (message != null) {
      context.showSnack(message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(onboardingControllerProvider);
    final isLastPage = draft.pageIndex == _pageCount - 1;

    // Keep the PageView in sync when the controller moves the index.
    ref.listen<int>(
      onboardingControllerProvider.select((state) => state.pageIndex),
      (previous, next) {
        if (!_pageController.hasClients || previous == next) {
          return;
        }
        _pageController.animateToPage(
          next,
          duration: _pageAnimation,
          curve: Curves.easeOutCubic,
        );
      },
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _Header(
              onSkip: isLastPage ? null : () => _goToPage(_pageCount - 1),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                onPageChanged: _goToPage,
                children: <Widget>[
                  const _IntroPage(),
                  const _FilmingPage(),
                  _UnitsPage(
                    selected: draft.weightUnit,
                    onSelected: (unit) => ref
                        .read(onboardingControllerProvider.notifier)
                        .selectUnit(unit),
                  ),
                  _ExperiencePage(
                    selected: draft.experience,
                    onSelected: (level) => ref
                        .read(onboardingControllerProvider.notifier)
                        .selectExperience(level),
                    heightCm: draft.heightCm,
                    imperial: draft.weightUnit.isImperial,
                    onHeightChanged: (centimetres) => ref
                        .read(onboardingControllerProvider.notifier)
                        .selectHeight(centimetres),
                  ),
                ],
              ),
            ),
            _Footer(
              pageIndex: draft.pageIndex,
              pageCount: _pageCount,
              isSubmitting: draft.isSubmitting,
              isLastPage: isLastPage,
              onNext: isLastPage
                  ? _finish
                  : () => _goToPage(draft.pageIndex + 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({this.onSkip});

  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        AppSpacing.md,
        AppSpacing.screenPadding,
        0,
      ),
      child: Row(
        children: <Widget>[
          Container(
            height: 34,
            width: 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: const LinearGradient(
                colors: <Color>[AppColors.lime, AppColors.teal],
              ),
            ),
            child: const Icon(
              Icons.fitness_center_rounded,
              size: 19,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text('LiftJudge', style: Theme.of(context).textTheme.titleMedium),
          const Spacer(),
          if (onSkip != null)
            TextButton(onPressed: onSkip, child: const Text('Skip')),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.pageIndex,
    required this.pageCount,
    required this.isSubmitting,
    required this.isLastPage,
    required this.onNext,
  });

  final int pageIndex;
  final int pageCount;
  final bool isSubmitting;
  final bool isLastPage;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        AppSpacing.lg,
        AppSpacing.screenPadding,
        AppSpacing.lg,
      ),
      child: Column(
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List<Widget>.generate(pageCount, (index) {
              final isActive = index == pageIndex;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                height: 6,
                width: isActive ? 26 : 8,
                decoration: BoxDecoration(
                  color: isActive ? AppColors.lime : AppColors.outline,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              );
            }),
          ),
          const SizedBox(height: AppSpacing.xl),
          AppButton(
            label: isLastPage ? 'Start training' : 'Continue',
            icon: isLastPage ? Icons.bolt_rounded : Icons.arrow_forward_rounded,
            isLoading: isSubmitting,
            onPressed: isSubmitting ? null : onNext,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'You can change all of this later in Settings.',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _IntroPage extends StatelessWidget {
  const _IntroPage();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Judge every rep,\nnot just the bar.', style: textTheme.displaySmall),
          const SizedBox(height: AppSpacing.md),
          Text(
            'LiftJudge measures velocity, range of motion and depth from your '
            'phone camera — then tells you if the rep counts.',
            style: textTheme.bodyLarge?.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xxl),
          const _FeatureRow(
            icon: Icons.speed_rounded,
            title: 'Mean & peak velocity',
            body: 'Concentric speed per rep, computed on device.',
          ),
          const _FeatureRow(
            icon: Icons.vertical_align_center_rounded,
            title: 'Depth verdicts',
            body: 'Squat below parallel, bar to chest, chin over bar.',
          ),
          const _FeatureRow(
            icon: Icons.trending_down_rounded,
            title: 'Velocity loss & RPE',
            body: 'Know when fatigue turns a power set into a grind.',
          ),
          const SizedBox(height: AppSpacing.lg),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.outlineSoft),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: AppColors.teal,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Your videos never leave this phone.',
                    style: textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            height: 40,
            width: 40,
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: AppColors.outlineSoft),
            ),
            child: Icon(icon, size: 20, color: AppColors.lime),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: textTheme.titleSmall),
                const SizedBox(height: AppSpacing.xxs),
                Text(body, style: textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Teaches the one setup rule that decides whether the measurements are usable.
///
/// Written as three instructions plus their consequences, because "film from the side"
/// alone gets nodded at and ignored. The silhouette diagram does the arguing: two phones,
/// one labelled as what the app needs and one as what breaks it.
class _FilmingPage extends StatelessWidget {
  const _FilmingPage();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Film from the side.\nEvery time.', style: textTheme.displaySmall),
          const SizedBox(height: AppSpacing.md),
          Text(
            'Velocity is vertical travel. From the front that motion points at the '
            'camera, so the app cannot see it.',
            style: textTheme.bodyLarge?.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xl),
          const _CameraDiagram(),
          const SizedBox(height: AppSpacing.xl),
          const _FeatureRow(
            icon: Icons.smartphone_rounded,
            title: 'Phone at hip or knee height',
            body: 'Low enough to see plates. High angles foreshorten the bar path.',
          ),
          const _FeatureRow(
            icon: Icons.fullscreen_rounded,
            title: 'Whole body in frame',
            body: 'Your height in the image is the metre scale. Cropped feet means '
                'guessed numbers.',
          ),
          const _FeatureRow(
            icon: Icons.wb_sunny_outlined,
            title: 'Light the lifter, not the window',
            body: 'Backlighting turns you into a silhouette and the pose model loses '
                'your joints.',
          ),
          const SizedBox(height: AppSpacing.lg),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.outlineSoft),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.tips_and_updates_outlined,
                  size: 18,
                  color: AppColors.lime,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Each lift has its own tips. You can revisit them any time from '
                    'the record screen.',
                    style: textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Side view versus front view, drawn rather than described.
class _CameraDiagram extends StatelessWidget {
  const _CameraDiagram();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _DiagramPanel(
            caption: 'Side view',
            detail: 'Measureable',
            colour: AppColors.success,
            icon: Icons.check_rounded,
            // A lifter seen from the side with the bar path drawn as a vertical arrow.
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(Icons.accessibility_new_rounded, size: 34, color: AppColors.textSecondary),
                const SizedBox(height: AppSpacing.xs),
                Icon(Icons.height_rounded, size: 22, color: AppColors.lime),
              ],
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _DiagramPanel(
            caption: 'Front view',
            detail: 'Not measurable',
            colour: AppColors.danger,
            icon: Icons.close_rounded,
            child: Center(
              child: Icon(
                Icons.smartphone_rounded,
                size: 40,
                color: AppColors.textMuted,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DiagramPanel extends StatelessWidget {
  const _DiagramPanel({
    required this.caption,
    required this.detail,
    required this.colour,
    required this.icon,
    required this.child,
  });

  final String caption;
  final String detail;
  final Color colour;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      height: 148,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: colour.withValues(alpha: 0.45)),
      ),
      child: Column(
        children: <Widget>[
          Expanded(child: child),
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 13, color: colour),
              const SizedBox(width: AppSpacing.xxs),
              Text(
                detail,
                style: textTheme.labelSmall?.copyWith(color: colour),
              ),
            ],
          ),
          Text(caption, style: textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _UnitsPage extends StatelessWidget {
  const _UnitsPage({required this.selected, required this.onSelected});

  final MeasurementUnit selected;
  final ValueChanged<MeasurementUnit> onSelected;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('How do you load?', style: textTheme.headlineMedium),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Weights are stored in kilograms internally; displays and entry '
            'fields follow your choice.',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xl),
          _SelectCard(
            icon: Icons.fitness_center_rounded,
            title: 'Kilograms',
            description: 'Standard for streetlifting and IPF powerlifting.',
            selected: selected == MeasurementUnit.kilograms,
            onTap: () => onSelected(MeasurementUnit.kilograms),
          ),
          const SizedBox(height: AppSpacing.md),
          _SelectCard(
            icon: Icons.scale_rounded,
            title: 'Pounds',
            description: 'Common in US gyms. Converted automatically.',
            selected: selected == MeasurementUnit.pounds,
            onTap: () => onSelected(MeasurementUnit.pounds),
          ),
        ],
      ),
    );
  }
}

class _ExperiencePage extends StatelessWidget {
  const _ExperiencePage({
    required this.selected,
    required this.onSelected,
    required this.heightCm,
    required this.imperial,
    required this.onHeightChanged,
  });

  final ExperienceLevel selected;
  final ValueChanged<ExperienceLevel> onSelected;
  final double? heightCm;
  final bool imperial;
  final ValueChanged<double?> onHeightChanged;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Where are you now?', style: textTheme.headlineMedium),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Used to pick sensible velocity zones and starting loads.',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xl),
          const _HeightFieldMarker(),
          _HeightField(
            heightCm: heightCm,
            imperial: imperial,
            onChanged: onHeightChanged,
          ),
          const SizedBox(height: AppSpacing.xl),
          for (final level in ExperienceLevel.values) ...<Widget>[
            _SelectCard(
              icon: switch (level) {
                ExperienceLevel.novice => Icons.egg_alt_outlined,
                ExperienceLevel.intermediate => Icons.bar_chart_rounded,
                ExperienceLevel.advanced => Icons.military_tech_outlined,
              },
              title: level.label,
              description: level.description,
              selected: selected == level,
              onTap: () => onSelected(level),
            ),
            if (level != ExperienceLevel.values.last)
              const SizedBox(height: AppSpacing.md),
          ],
        ],
      ),
    );
  }
}


/// Heading for the optional height field.
class _HeightFieldMarker extends StatelessWidget {
  const _HeightFieldMarker();

  @override
  Widget build(BuildContext context) {
    return Text('Your height', style: Theme.of(context).textTheme.titleSmall);
  }
}

/// Optional height input.
///
/// Kept on the last page rather than the first so the flow opens with what the app
/// does, not with a form. It is still offered during setup because an athlete who is
/// never asked will not go looking for it, and without it every plate-less clip has to
/// guess the metre scale.
class _HeightField extends StatelessWidget {
  const _HeightField({
    required this.heightCm,
    required this.imperial,
    required this.onChanged,
  });

  final double? heightCm;
  final bool imperial;
  final ValueChanged<double?> onChanged;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Used as the reference when no weight plate is visible in frame.',
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.sm),
        TextFormField(
          initialValue: heightCm == null
              ? ''
              : Formatters.heightValue(heightCm!, imperial: imperial),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
          ],
          decoration: InputDecoration(
            hintText: imperial ? '70' : '178',
            suffixText: Formatters.heightUnit(imperial: imperial),
            isDense: true,
          ),
          onChanged: (raw) {
            final text = raw.trim();
            if (text.isEmpty) {
              onChanged(null);
              return;
            }
            final value = double.tryParse(text.replaceAll(',', '.'));
            if (value == null) {
              return;
            }
            final centimetres = imperial ? value * 2.54 : value;
            // Out-of-range input is ignored rather than stored: a typo here would
            // scale every velocity on a plate-less clip, and setup has no room for a
            // blocking validation message.
            if (centimetres < AppConstants.minimumAthleteHeightCm ||
                centimetres > AppConstants.maximumAthleteHeightCm) {
              return;
            }
            onChanged(centimetres);
          },
        ),
      ],
    );
  }
}

/// Large, obvious choice card shared by the units and experience steps.
class _SelectCard extends StatelessWidget {
  const _SelectCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: selected ? AppColors.surfaceHighest : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: selected ? AppColors.lime : AppColors.outlineSoft,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                height: 44,
                width: 44,
                decoration: BoxDecoration(
                  color: selected
                      ? AppColors.lime.withValues(alpha: 0.16)
                      : AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  icon,
                  color: selected ? AppColors.lime : AppColors.textMuted,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(description, style: textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined,
                color: selected ? AppColors.lime : AppColors.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
