import 'package:flutter/foundation.dart';

/// Optical controls ported from dashersw/liquid-glass-js's Container shader.
///
/// Distances control exponential falloff in logical pixels. Intensities are
/// relative to each glass surface, so refraction stays consistent across screen
/// sizes and device pixel ratios. See THIRD_PARTY_NOTICES.md for the MIT notice.
@immutable
class LiquidGlassSettings {
  const LiquidGlassSettings({
    this.edgeIntensity = 0.01,
    this.rimIntensity = 0.05,
    this.baseIntensity = 0.01,
    this.cornerBoost = 0.02,
    this.edgeDistance = 0.15,
    this.rimDistance = 0.8,
    this.baseDistance = 0.1,
    this.rippleEffect = 0.1,
    this.blurSigma = 4.5,
  }) : assert(edgeIntensity >= 0 && edgeIntensity <= 0.1),
       assert(rimIntensity >= 0 && rimIntensity <= 0.2),
       assert(baseIntensity >= 0 && baseIntensity <= 0.05),
       assert(cornerBoost >= 0 && cornerBoost <= 0.1),
       assert(edgeDistance > 0),
       assert(rimDistance > 0),
       assert(baseDistance > 0),
       assert(rippleEffect >= 0 && rippleEffect <= 0.5),
       assert(blurSigma >= 0);

  final double edgeIntensity;
  final double rimIntensity;
  final double baseIntensity;
  final double cornerBoost;
  final double edgeDistance;
  final double rimDistance;
  final double baseDistance;
  final double rippleEffect;

  /// Native Gaussian frost softens the scene before the glass rim bends it.
  final double blurSigma;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LiquidGlassSettings &&
        other.edgeIntensity == edgeIntensity &&
        other.rimIntensity == rimIntensity &&
        other.baseIntensity == baseIntensity &&
        other.cornerBoost == cornerBoost &&
        other.edgeDistance == edgeDistance &&
        other.rimDistance == rimDistance &&
        other.baseDistance == baseDistance &&
        other.rippleEffect == rippleEffect &&
        other.blurSigma == blurSigma;
  }

  @override
  int get hashCode => Object.hash(
    edgeIntensity,
    rimIntensity,
    baseIntensity,
    cornerBoost,
    edgeDistance,
    rimDistance,
    baseDistance,
    rippleEffect,
    blurSigma,
  );
}
