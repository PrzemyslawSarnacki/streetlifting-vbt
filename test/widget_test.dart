import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/utils/formatters.dart';

/// Placeholder replacement for the `flutter create` counter template.
///
/// That template referenced a `MyApp` widget and a counter this project has never
/// had, so it could not compile — a permanent analyzer failure that masked real
/// problems. This file now holds pure formatting checks, which need no widget tree,
/// no platform bindings and no dependency injection.
void main() {
  group('Formatters.height', () {
    test('renders centimetres when metric', () {
      expect(Formatters.height(178, imperial: false), '178 cm');
    });

    test('renders feet and inches when imperial', () {
      // 178 cm is 5 ft 10.08 in.
      expect(Formatters.height(178, imperial: true), '5 ft 10 in');
    });

    test('never renders twelve inches', () {
      // 182.9 cm is 6 ft 0 in; naive rounding would produce "5 ft 12 in".
      expect(Formatters.height(182.9, imperial: true), '6 ft 0 in');
    });

    test('heightValue round-trips through the unit system', () {
      expect(Formatters.heightValue(178, imperial: false), '178');
      // 178 cm / 2.54 = 70.08 in.
      expect(Formatters.heightValue(178, imperial: true), '70.1');
    });

    test('heightUnit matches the unit system', () {
      expect(Formatters.heightUnit(imperial: false), 'cm');
      expect(Formatters.heightUnit(imperial: true), 'in');
    });
  });
}
