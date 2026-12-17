/// Weight unit preference, shared by settings, logging and analysis.
///
/// Storage is unit-agnostic: every weight is persisted in kilograms and only
/// the presentation/entry layer converts. That makes unit changes lossless and
/// keeps the matching PR logic simple.
enum MeasurementUnit {
  kilograms,
  pounds;

  bool get isImperial => this == MeasurementUnit.pounds;

  String get label => isImperial ? 'Pounds (lb)' : 'Kilograms (kg)';

  String get shortLabel => isImperial ? 'lb' : 'kg';
}
