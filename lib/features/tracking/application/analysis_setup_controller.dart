import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/tracking_constants.dart';
import '../domain/analysis/analysis_setup.dart';
import '../domain/analysis/plate_region.dart';

/// The athlete's pre-analysis scale choices.
///
/// Deliberately `autoDispose`: it describes one clip's run, and carrying a plate size from
/// a squat clip into the next dip clip would silently apply the wrong scale. It resets when
/// the analysis screen closes.
class AnalysisSetupController extends Notifier<AnalysisSetup> {
  @override
  AnalysisSetup build() => const AnalysisSetup();

  /// Chooses the plate diameter used for calibration.
  void setPlateDiameter(double meters) {
    state = state.copyWith(
      plateDiameterMeters: meters,
      usePlateReference: true,
    );
  }

  /// Turns plate-based calibration on or off.
  ///
  /// Turning it off is a real option, not a debug flag: if the detector keeps finding a
  /// saturated object that is not a plate, body-derived scale is the honest fallback and
  /// the athlete should not have to argue with the app.
  void setUsePlateReference(bool enabled) {
    state = state.copyWith(usePlateReference: enabled);
  }

  /// Chooses whether to trim the clip to the detected set after the run.
  ///
  /// `null` returns to the standing preference from the settings screen.
  void setAutoTrim(bool? enabled) {
    state = enabled == null
        ? state.copyWith(clearAutoTrim: true)
        : state.copyWith(autoTrim: enabled);
  }

  /// Locks the run to a specific detected plate.
  void selectPlateRadius(double? radiusFraction) {
    state = radiusFraction == null
        ? state.copyWith(clearPlateRadius: true)
        : state.copyWith(plateRadiusFraction: radiusFraction);
  }

  /// Records the circle the athlete drew over the plate.
  ///
  /// Marking a plate implies wanting plate-based measurements, so the plate switch is
  /// turned on here rather than left in a contradictory state ("track this plate" + "ignore
  /// plates").
  void setPlateRegion(PlateRegion region) {
    state = state.copyWith(plateRegion: region, usePlateReference: true);
  }

  /// Forgets the marked plate and returns to automatic detection.
  void clearPlateRegion() {
    state = state.copyWith(clearPlateRegion: true);
  }

  /// The plate diameters a gym actually stocks, with the competition size first.
  static List<double> get standardDiameters =>
      PlateGeometry.standardPlateDiametersMeters;
}

final analysisSetupProvider =
    NotifierProvider.autoDispose<AnalysisSetupController, AnalysisSetup>(
      AnalysisSetupController.new,
    );
