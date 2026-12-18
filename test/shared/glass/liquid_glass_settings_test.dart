import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_settings.dart';

void main() {
  test('LiquidGlassSettings exposes expected defaults', () {
    const settings = LiquidGlassSettings();
    expect(settings.edgeIntensity, 0.01);
    expect(settings.rimIntensity, 0.05);
    expect(settings.baseIntensity, 0.01);
    expect(settings.cornerBoost, 0.02);
    expect(settings.edgeDistance, 0.15);
    expect(settings.rimDistance, 0.8);
    expect(settings.baseDistance, 0.1);
    expect(settings.rippleEffect, 0.1);
    expect(settings.blurSigma, 4.5);
  });

  test('LiquidGlassSettings enforces optical bounds assertions', () {
    // Valid boundary extremes
    expect(
      () => const LiquidGlassSettings(
        edgeIntensity: 0,
        rimIntensity: 0,
        baseIntensity: 0,
        cornerBoost: 0,
        edgeDistance: 0.01,
        rimDistance: 0.01,
        baseDistance: 0.01,
        rippleEffect: 0,
        blurSigma: 0,
      ),
      returnsNormally,
    );
    expect(
      () => const LiquidGlassSettings(
        edgeIntensity: 0.1,
        rimIntensity: 0.2,
        baseIntensity: 0.05,
        cornerBoost: 0.1,
        edgeDistance: 10,
        rimDistance: 10,
        baseDistance: 10,
        rippleEffect: 0.5,
        blurSigma: 20,
      ),
      returnsNormally,
    );

    // Out-of-bounds values throw AssertionError
    expect(
      () => LiquidGlassSettings(edgeIntensity: -0.01),
      throwsAssertionError,
    );
    expect(
      () => LiquidGlassSettings(edgeIntensity: 0.11),
      throwsAssertionError,
    );
    expect(
      () => LiquidGlassSettings(rimIntensity: -0.01),
      throwsAssertionError,
    );
    expect(() => LiquidGlassSettings(rimIntensity: 0.21), throwsAssertionError);
    expect(
      () => LiquidGlassSettings(baseIntensity: -0.01),
      throwsAssertionError,
    );
    expect(
      () => LiquidGlassSettings(baseIntensity: 0.06),
      throwsAssertionError,
    );
    expect(() => LiquidGlassSettings(cornerBoost: -0.01), throwsAssertionError);
    expect(() => LiquidGlassSettings(cornerBoost: 0.11), throwsAssertionError);
    expect(() => LiquidGlassSettings(edgeDistance: 0), throwsAssertionError);
    expect(() => LiquidGlassSettings(edgeDistance: -1), throwsAssertionError);
    expect(() => LiquidGlassSettings(rimDistance: 0), throwsAssertionError);
    expect(() => LiquidGlassSettings(rimDistance: -1), throwsAssertionError);
    expect(() => LiquidGlassSettings(baseDistance: 0), throwsAssertionError);
    expect(() => LiquidGlassSettings(baseDistance: -1), throwsAssertionError);
    expect(
      () => LiquidGlassSettings(rippleEffect: -0.01),
      throwsAssertionError,
    );
    expect(() => LiquidGlassSettings(rippleEffect: 0.51), throwsAssertionError);
    expect(() => LiquidGlassSettings(blurSigma: -0.01), throwsAssertionError);
  });

  test('LiquidGlassSettings implements value equality and hashCode across all fields', () {
    const baseline = LiquidGlassSettings();
    final same = LiquidGlassSettings(
      edgeIntensity: double.parse('0.01'),
      rimIntensity: double.parse('0.05'),
      baseIntensity: double.parse('0.01'),
      cornerBoost: double.parse('0.02'),
      edgeDistance: double.parse('0.15'),
      rimDistance: double.parse('0.8'),
      baseDistance: double.parse('0.1'),
      rippleEffect: double.parse('0.1'),
      blurSigma: double.parse('4.5'),
    );

    expect(baseline, equals(baseline));
    expect(baseline, equals(same));
    expect(baseline.hashCode, equals(same.hashCode));
    expect(baseline == Object(), isFalse);

    final variants = [
      const LiquidGlassSettings(edgeIntensity: 0.02),
      const LiquidGlassSettings(rimIntensity: 0.06),
      const LiquidGlassSettings(baseIntensity: 0.02),
      const LiquidGlassSettings(cornerBoost: 0.03),
      const LiquidGlassSettings(edgeDistance: 0.2),
      const LiquidGlassSettings(rimDistance: 0.9),
      const LiquidGlassSettings(baseDistance: 0.2),
      const LiquidGlassSettings(rippleEffect: 0.2),
      const LiquidGlassSettings(blurSigma: 5.0),
    ];

    for (final variant in variants) {
      expect(baseline, isNot(equals(variant)));
    }
  });
}
