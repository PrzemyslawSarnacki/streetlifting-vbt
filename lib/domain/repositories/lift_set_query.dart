import '../entities/lift_set.dart';
import '../entities/rep.dart';

/// Depth verdict filter for log queries.
enum DepthFilter {
  /// No depth filtering.
  any,

  /// Only sets where every judged rep passed.
  passed,

  /// Only sets with at least one failed rep.
  failed;

  String get label => switch (this) {
    DepthFilter.any => 'Any depth',
    DepthFilter.passed => 'Depth passed',
    DepthFilter.failed => 'Depth failed',
  };
}

/// Time window for log queries.
enum LogDateRange {
  all,
  lastSevenDays,
  lastThirtyDays,
  lastNinetyDays;

  String get label => switch (this) {
    LogDateRange.all => 'All time',
    LogDateRange.lastSevenDays => 'Last 7 days',
    LogDateRange.lastThirtyDays => 'Last 30 days',
    LogDateRange.lastNinetyDays => 'Last 90 days',
  };

  /// Earliest timestamp included, or `null` for "all time".
  ///
  /// Relative to [now] so the range slides with the clock rather than being frozen at
  /// the moment the filter was chosen.
  DateTime? cutoff(DateTime now) => switch (this) {
    LogDateRange.all => null,
    LogDateRange.lastSevenDays => now.subtract(const Duration(days: 7)),
    LogDateRange.lastThirtyDays => now.subtract(const Duration(days: 30)),
    LogDateRange.lastNinetyDays => now.subtract(const Duration(days: 90)),
  };
}

/// A declarative description of which sets the log should show.
///
/// ## Why a query object instead of a dozen optional parameters
///
/// The filter bar has six independent controls plus a search field. Passed as loose
/// arguments that becomes a fifteen-parameter method whose call sites all differ
/// slightly, and whose `count` and page-fetch implementations drift out of sync — so the
/// header says "42 sets" while the list shows 51. As a value object the two share one
/// [LiftSetQuery.matches] definition, which is unit-tested once.
class LiftSetQuery {
  const LiftSetQuery({
    this.exerciseIds = const <String>{},
    this.searchText,
    this.dateRange = LogDateRange.all,
    this.depthFilter = DepthFilter.any,
    this.minimumWeightKg,
    this.maximumWeightKg,
    this.limit = 0,
    this.offset = 0,
    this.oldestFirst = false,
  });

  /// Empty means "every exercise".
  final Set<String> exerciseIds;

  /// Free text matched against the exercise name and the note, case-insensitively.
  final String? searchText;

  final LogDateRange dateRange;
  final DepthFilter depthFilter;

  /// Inclusive load bounds in kilograms. `null` means unbounded.
  final double? minimumWeightKg;
  final double? maximumWeightKg;

  /// Maximum rows to return. `0` means "no limit".
  final int limit;

  /// Rows to skip, for paging.
  final int offset;

  /// Chronological order instead of newest-first, for export.
  final bool oldestFirst;

  bool get hasActiveFilters =>
      exerciseIds.isNotEmpty ||
      (searchText != null && searchText!.trim().isNotEmpty) ||
      dateRange != LogDateRange.all ||
      depthFilter != DepthFilter.any ||
      minimumWeightKg != null ||
      maximumWeightKg != null;

  /// Number of filters in play, for the "Filters (3)" badge.
  int get activeFilterCount {
    var count = 0;
    if (exerciseIds.isNotEmpty) {
      count++;
    }
    if (searchText != null && searchText!.trim().isNotEmpty) {
      count++;
    }
    if (dateRange != LogDateRange.all) {
      count++;
    }
    if (depthFilter != DepthFilter.any) {
      count++;
    }
    if (minimumWeightKg != null || maximumWeightKg != null) {
      count++;
    }
    return count;
  }

  /// Whether [set] satisfies every active criterion as of [now].
  bool matches(LiftSet set, DateTime now) {
    if (exerciseIds.isNotEmpty && !exerciseIds.contains(set.exerciseId)) {
      return false;
    }

    final cutoff = dateRange.cutoff(now);
    if (cutoff != null && set.performedAt.isBefore(cutoff)) {
      return false;
    }

    final minimum = minimumWeightKg;
    if (minimum != null && set.weightKg < minimum) {
      return false;
    }
    final maximum = maximumWeightKg;
    if (maximum != null && set.weightKg > maximum) {
      return false;
    }

    if (!_matchesDepth(set)) {
      return false;
    }

    return _matchesSearch(set);
  }

  bool _matchesDepth(LiftSet set) {
    if (depthFilter == DepthFilter.any) {
      return true;
    }
    // Unjudged reps are not evidence of failure. Treating "could not judge" as
    // "failed" would hide sets whose video was merely poorly framed.
    final judged = set.reps.where((Rep rep) => !rep.depth.isInconclusive);
    if (judged.isEmpty) {
      return false;
    }
    final allPassed = judged.every((rep) => rep.isDepthValid);
    return depthFilter == DepthFilter.passed ? allPassed : !allPassed;
  }

  bool _matchesSearch(LiftSet set) {
    final raw = searchText?.trim().toLowerCase();
    if (raw == null || raw.isEmpty) {
      return true;
    }
    if (set.exerciseName.toLowerCase().contains(raw)) {
      return true;
    }
    final note = set.note;
    return note != null && note.toLowerCase().contains(raw);
  }

  /// Applies filtering, sorting and paging to [sets].
  ///
  /// Shared by the repository and by in-memory callers so paging means the same thing
  /// everywhere.
  List<LiftSet> apply(Iterable<LiftSet> sets, DateTime now) {
    final matched = sets.where((set) => matches(set, now)).toList()
      ..sort(
        oldestFirst
            ? (a, b) => a.performedAt.compareTo(b.performedAt)
            : (a, b) => b.performedAt.compareTo(a.performedAt),
      );

    if (offset <= 0 && limit <= 0) {
      return matched;
    }
    final start = offset.clamp(0, matched.length);
    if (limit <= 0) {
      return matched.sublist(start);
    }
    final end = (start + limit).clamp(start, matched.length);
    return matched.sublist(start, end);
  }

  /// Returns a copy with selected criteria replaced.
  ///
  /// Clearing a criterion needs to be expressible, so [exerciseIds], [searchText],
  /// [minimumWeightKg] and [maximumWeightKg] use a sentinel-free approach: they take
  /// nullable "clear" flags because `null` already means "unbounded" for the weight
  /// bounds.
  LiftSetQuery copyWith({
    Set<String>? exerciseIds,
    String? searchText,
    bool clearSearch = false,
    LogDateRange? dateRange,
    DepthFilter? depthFilter,
    double? minimumWeightKg,
    bool clearMinimumWeight = false,
    double? maximumWeightKg,
    bool clearMaximumWeight = false,
    int? limit,
    int? offset,
    bool? oldestFirst,
  }) {
    return LiftSetQuery(
      exerciseIds: exerciseIds ?? this.exerciseIds,
      searchText: clearSearch ? null : (searchText ?? this.searchText),
      dateRange: dateRange ?? this.dateRange,
      depthFilter: depthFilter ?? this.depthFilter,
      minimumWeightKg: clearMinimumWeight
          ? null
          : (minimumWeightKg ?? this.minimumWeightKg),
      maximumWeightKg: clearMaximumWeight
          ? null
          : (maximumWeightKg ?? this.maximumWeightKg),
      limit: limit ?? this.limit,
      offset: offset ?? this.offset,
      oldestFirst: oldestFirst ?? this.oldestFirst,
    );
  }

  /// The same criteria with every filter cleared but paging preserved.
  LiftSetQuery cleared() => LiftSetQuery(limit: limit, oldestFirst: oldestFirst);
}
