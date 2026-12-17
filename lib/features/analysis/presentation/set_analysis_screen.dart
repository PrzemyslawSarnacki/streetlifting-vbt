import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../logging/application/logged_sets_provider.dart';
import 'set_analysis_view.dart';

/// Full breakdown of one logged set, reached from the Log.
class SetAnalysisScreen extends ConsumerWidget {
  const SetAnalysisScreen({super.key, required this.setId});

  final String setId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final set = ref.watch(loggedSetProvider(setId));

    return Scaffold(
      appBar: const LiftAppBar(title: 'Set', showBackButton: true),
      body: set.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => AppErrorView(
          error: error,
          onRetry: () => ref.invalidate(loggedSetProvider(setId)),
        ),
        data: (value) {
          if (value == null) {
            // A stale link is not an error: the set may simply have been deleted on
            // another screen. Saying so is more useful than a stack trace.
            return const AppEmptyState(
              icon: Icons.search_off_rounded,
              title: 'This set is gone',
              message:
                  'It may have been deleted. Everything else in your log is still '
                  'here.',
            );
          }
          return Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: SetAnalysisView(liftSet: value),
          );
        },
      ),
    );
  }
}
