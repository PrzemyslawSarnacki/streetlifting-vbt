import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../domain/export/csv_exporter.dart';
import '../../domain/export/overlay_video_exporter.dart';
import '../../application/analysis_providers.dart';

/// Opens the export sheet for [sets].
///
/// A bottom sheet rather than a menu because export has real, permanent side effects
/// (a file leaves the app) and the athlete deserves to see what they are about to
/// produce — how many sets, which format, and where it will go — before it happens.
Future<void> showExportSheet({
  required BuildContext context,
  required WidgetRef ref,
  required List<LiftSet> sets,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (_) => _ExportSheet(sets: sets),
  );
}

class _ExportSheet extends ConsumerStatefulWidget {
  const _ExportSheet({required this.sets});

  final List<LiftSet> sets;

  @override
  ConsumerState<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<_ExportSheet> {
  bool _busy = false;
  String? _message;
  bool _isError = false;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final exporter = ref.watch(overlayVideoExporterProvider);
    final hasVideo = widget.sets.any(
      (set) => set.trimmedVideoPath != null || set.videoPath != null,
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Export', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              widget.sets.length == 1
                  ? 'One set'
                  : '${widget.sets.length} sets',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),

            _ExportTile(
              icon: Icons.table_chart_outlined,
              title: 'CSV of sets',
              subtitle:
                  'One row per set with load, reps, velocity, ROM, velocity loss, '
                  'RPE and depth. Opens in any spreadsheet.',
              enabled: !_busy,
              onTap: () => _exportCsv(reps: false),
            ),
            _ExportTile(
              icon: Icons.list_alt_rounded,
              title: 'CSV of reps',
              subtitle:
                  'One row per repetition, including its depth verdict and margin.',
              enabled: !_busy,
              onTap: () => _exportCsv(reps: true),
            ),
            if (hasVideo)
              _ExportTile(
                icon: Icons.movie_filter_outlined,
                title: 'Video with bar path',
                subtitle: exporter.isAvailable
                    ? 'Burns the tracked path into a copy of the clip. The original '
                          'is never modified.'
                    : 'Not available: ${exporter.backendName.toLowerCase()}.',
                enabled: !_busy && exporter.isAvailable,
                onTap: _exportVideo,
              ),

            if (_message != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    _isError
                        ? Icons.error_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 16,
                    color: _isError ? AppColors.danger : AppColors.success,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(_message!, style: textTheme.labelSmall),
                  ),
                ],
              ),
            ],

            const SizedBox(height: AppSpacing.lg),
            AppButton(
              label: 'Close',
              tone: AppButtonTone.ghost,
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportCsv({required bool reps}) async {
    setState(() {
      _busy = true;
      _message = null;
    });

    try {
      final exporter = ref.read(csvExporterProvider);
      final csv = reps
          ? exporter.exportReps(widget.sets)
          : exporter.exportSets(widget.sets);

      final directory = await _exportDirectory();
      final file = File(p.join(directory.path, exporter.fileName(DateTime.now())));
      await file.writeAsBytes(exporter.toBytes(csv), flush: true);

      if (!mounted) {
        return;
      }
      setState(() {
        _isError = false;
        _message = 'Saved to ${file.path}';
      });
    } on CsvExportException catch (error) {
      setState(() {
        _isError = true;
        _message = error.message;
      });
    } on Object catch (error) {
      setState(() {
        _isError = true;
        _message = 'The export could not be written: $error';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _exportVideo() async {
    setState(() {
      _busy = true;
      _message = null;
    });

    try {
      final exporter = ref.read(overlayVideoExporterProvider);
      final set = widget.sets.firstWhere(
        (item) => item.trimmedVideoPath != null || item.videoPath != null,
      );
      final source = set.trimmedVideoPath ?? set.videoPath!;

      final request = OverlayExportRequest(
        sourcePath: source,
        outputPath: overlayOutputPathFor(source, DateTime.now()),
        points: _pointsOf(set),
        durationSeconds: _durationOf(set),
      );

      final result = await exporter.export(request);
      if (!mounted) {
        return;
      }
      setState(() {
        _isError = false;
        _message =
            'Saved ${p.basename(result.outputPath)} with ${result.pointsDrawn} '
            'path points.';
      });
    } on OverlayExportUnavailableException catch (error) {
      setState(() {
        _isError = true;
        _message = error.message;
      });
    } on Object catch (error) {
      setState(() {
        _isError = true;
        _message = 'The video could not be exported: $error';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  /// Flattens every rep's path into one clip-time series.
  ///
  /// Rep `startOffset` is already relative to the trimmed clip, so a single monotonic
  /// series covering the whole set falls out without any extra bookkeeping.
  static List<OverlayPoint> _pointsOf(LiftSet set) {
    final points = <OverlayPoint>[];
    for (final rep in set.reps) {
      for (final point in rep.barPath) {
        points.add(
          OverlayPoint(
            x: point.x,
            y: point.y,
            timestampSeconds: point.timestampSeconds,
          ),
        );
      }
    }
    points.sort((a, b) => a.timestampSeconds.compareTo(b.timestampSeconds));
    return points;
  }

  /// Clip length implied by the tracked offsets.
  ///
  /// Derived rather than stored because the analysed window, not the raw recording, is
  /// what the overlay is aligned to.
  static double _durationOf(LiftSet set) {
    var latest = 0.0;
    for (final rep in set.reps) {
      for (final point in rep.barPath) {
        if (point.timestampSeconds > latest) {
          latest = point.timestampSeconds;
        }
      }
      final end = rep.endOffset.inMilliseconds / 1000;
      if (end > latest) {
        latest = end;
      }
    }
    return latest;
  }

  /// Where exports are written.
  ///
  /// The app's documents directory rather than a temp directory: an export the athlete
  /// deliberately asked for should survive a reboot, and on iOS this is also the
  /// directory the Files app can reach when the app declares file sharing.
  Future<Directory> _exportDirectory() async {
    final root = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(root.path, 'exports'));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }
}

class _ExportTile extends StatelessWidget {
  const _ExportTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colour = enabled ? AppColors.textPrimary : AppColors.textMuted;

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, size: 20, color: enabled ? AppColors.accent : colour),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: textTheme.titleSmall?.copyWith(color: colour),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(subtitle, style: textTheme.labelSmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
