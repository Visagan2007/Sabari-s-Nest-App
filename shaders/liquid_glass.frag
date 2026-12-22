#version 460 core
#include <flutter/runtime_effect.glsl>

// Ported from dashersw/liquid-glass-js container.js and button.js.
// https://github.com/dashersw/liquid-glass-js
// Copyright (c) 2025 Armagan Amcalar. MIT license; see
// THIRD_PARTY_NOTICES.md for the original copyright and permission notice.
//
// Flutter supplies a live, preblurred backdrop. All geometry is in physical
// pixels; source falloff distances use logical pixels to stay stable at any DPR.
uniform vec2 uTextureSize;
uniform vec4 uBounds;
uniform float uPixelRatio;
uniform vec4 uLens;
uniform vec3 uTouch;
// edge intensity, rim intensity, center intensity, corner boost.
uniform vec4 uRefraction;
// edge distance, rim distance, center distance, ripple intensity.
uniform vec4 uFalloff;
// Drag lift is appended so the existing float uniform indices stay stable.
uniform float uDrag;
// Local origin in physical pixels, normalized age, and wave strength.
uniform vec4 uRipple0;
uniform vec4 uRipple1;
uniform vec4 uRipple2;
uniform sampler2D uBackdrop;
out vec4 fragColor;

float capsule(vec2 point, vec2 size) {
  float radius = min(size.x, size.y) * 0.5;
  vec2 q = abs(point - size * 0.5) - size * 0.5 + radius;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec2 normalAt(vec2 point, vec2 size) {
  // The source pill normal is measured from the closest point on its axis.
  float radius = min(size.x, size.y) * 0.5;
  vec2 halfAxis = max(size * 0.5 - radius, vec2(0.0));
  vec2 centered = point - size * 0.5;
  vec2 n = centered - clamp(centered, -halfAxis, halfAxis);
  // A zero normal on the axis avoids undefined normalize(0) at the center.
  return n / max(length(n), 0.001);
}

vec2 sourceRefraction(vec2 point, vec2 size) {
  vec2 safeSize = max(size, vec2(1.0));
  float pixelRatio = max(uPixelRatio, 0.001);
  float minDimension = max(min(safeSize.x, safeSize.y), 1.0);
  float logicalMinDimension = max(minDimension / pixelRatio, 0.001);
  float distanceInside = max(-capsule(point, safeSize), 0.0) / pixelRatio;
  float normalizedDistance = distanceInside / logicalMinDimension;
  vec2 normal = normalAt(point, safeSize);

  // The original shader's three independent, exponential refraction layers.
  float edge = exp(-distanceInside * uFalloff.x);
  float rim = exp(-distanceInside * uFalloff.y);
  float base = 1.0 - exp(-distanceInside * uFalloff.z);
  float intensity = edge * uRefraction.x + rim * uRefraction.y
      + base * uRefraction.z;

  vec2 uv = point / safeSize;
  vec2 cornerProximity = min(uv, vec2(1.0) - uv);
  float cornerDistance = max(cornerProximity.x, cornerProximity.y)
      * logicalMinDimension;
  float corner = exp(-max(cornerDistance, 0.0) * 0.3) * uRefraction.w;

  vec2 tangent = vec2(-normal.y, normal.x);
  float ripple = sin(normalizedDistance * 25.0) * uFalloff.w * rim;

  // Source values are UV offsets. Convert them using the navbar's smaller
  // dimension, rather than the screen texture, so rotation and DPR do not
  // change the bend. At 70 logical px high the default rim bends about 6 px.
  return (normal * (intensity + corner) + tangent * ripple)
      * minDimension * 1.5;
}

vec4 sampleBackdrop(vec2 point) {
  vec2 sampleSize = max(uTextureSize, vec2(1.0));
  vec2 uv = clamp(point / sampleSize, vec2(0.0), vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uBackdrop, uv);
}

vec2 waterRefraction(vec2 local, vec4 ripple) {
  vec2 result = vec2(0.0);
  float progress = clamp(ripple.z, 0.0, 1.0);
  if (ripple.w > 0.0 && progress > 0.0 && progress < 1.0) {
    float pixelRatio = max(uPixelRatio, 0.001);
    vec2 delta = local - ripple.xy;
    float distance = length(delta);
    vec2 boundsSize = max(uBounds.zw, vec2(1.0));
    vec2 farthest = max(ripple.xy, boundsSize - ripple.xy);
    float bandWidth = 12.0 * pixelRatio;
    float radius = progress * (length(farthest) + bandWidth * 2.0);
    float band = (distance - radius) / bandWidth;
    if (abs(band) <= 5.0) {
      vec2 normal = delta / max(distance, 0.001);
      // A signed, localized crest displaces source pixels in opposite directions
      // on either side of the advancing front. No ring or color is painted.
      float wave = sin(band * 2.0) * exp(-band * band * 0.65) * 1.35;
      float decay = smoothstep(0.0, 0.06, progress)
          * pow(1.0 - progress, 0.65);
      float intensity = clamp(uFalloff.w / 0.1, 0.0, 2.0);
      result = normal * wave * decay * 3.5 * pixelRatio
          * clamp(ripple.w, 0.0, 1.0) * intensity;
    }
  }
  return result;
}

void main() {
  vec2 point = FlutterFragCoord().xy;
  vec2 local = point - uBounds.xy;
  vec2 boundsSize = max(uBounds.zw, vec2(1.0));
  float inGlass = 0.0;
  if (uBounds.z > 0.0 && uBounds.w > 0.0
      && local.x > 0.0 && local.y > 0.0
      && local.x < boundsSize.x && local.y < boundsSize.y) {
    float pixelRatio = max(uPixelRatio, 0.001);
    float outerDistance = capsule(local, boundsSize);
    // Pass through outside the actual capsule, including the nested and touch
    // effects. Feather only inside its edge; never distort the corners outside.
    inGlass = 1.0 - smoothstep(-pixelRatio, 0.0, outerDistance);
  }
  if (inGlass <= 0.0) {
    fragColor = sampleBackdrop(point);
  } else {
    float pixelRatio = max(uPixelRatio, 0.001);
    vec2 displacement = vec2(0.0);
    if (uRefraction != vec4(0.0) || uFalloff.w != 0.0) {
      displacement = sourceRefraction(local, boundsSize);
    }

    if (uLens.z > 0.0 && uLens.w > 0.0) {
      vec2 lensSize = max(uLens.zw, vec2(1.0));
      vec2 lensPoint = local - uLens.xy;
      if (lensPoint.x > 0.0 && lensPoint.y > 0.0
          && lensPoint.x < lensSize.x && lensPoint.y < lensSize.y) {
        float lensDistance = capsule(lensPoint, lensSize);
        float inLens = 1.0 - smoothstep(-pixelRatio, 0.0, lensDistance);
        if (inLens > 0.0) {
          float drag = clamp(uDrag, 0.0, 1.0);
          // As in button.js, the selected lens adds another refraction layer to the
          // parent-displaced backdrop; only pixels inside its own capsule receive it.
          if (uRefraction != vec4(0.0) || uFalloff.w != 0.0) {
            displacement += sourceRefraction(lensPoint, lensSize) * inLens
                * (0.65 + drag * 0.45);
          }
          // Lift the dragged lens optically as well as geometrically. Sampling
          // closer to its center magnifies the backdrop, with a smooth falloff
          // before the rim so the surrounding bar retains its original optics.
          if (drag > 0.0) {
            float lensBody = smoothstep(0.0, min(lensSize.x, lensSize.y) * 0.35,
                max(-lensDistance, 0.0));
            vec2 lensCenter = lensPoint - lensSize * 0.5;
            displacement -= lensCenter * lensBody * drag * 0.14;
          }
        }
      }
    }

    if (uTouch.z != 0.0) {
      vec2 touchDelta = local - uTouch.xy;
      float touchFalloff = exp(-dot(touchDelta, touchDelta)
          / pow(65.0 * pixelRatio, 2.0));
      displacement -= touchDelta * touchFalloff * uTouch.z * 0.025;
    }

    vec2 waterDisplacement = vec2(0.0);
    if (uFalloff.w > 0.0
        && (uRipple0.w > 0.0 || uRipple1.w > 0.0 || uRipple2.w > 0.0)) {
      if (uRipple0.w > 0.0) {
        waterDisplacement += waterRefraction(local, uRipple0);
      }
      if (uRipple1.w > 0.0) {
        waterDisplacement += waterRefraction(local, uRipple1);
      }
      if (uRipple2.w > 0.0) {
        waterDisplacement += waterRefraction(local, uRipple2);
      }
      displacement += waterDisplacement;
    }

    vec2 samplePoint = point + displacement * inGlass;
    // Blur is supplied before refraction by the composed Dart image filter.
    vec4 color = sampleBackdrop(samplePoint);
    // A fixed light catches the traveling wave slope, including on flat scenes.
    // It changes no alpha and adds no drawn ring or persistent surface border.
    if (waterDisplacement != vec2(0.0)) {
      float glint = clamp(dot(waterDisplacement / pixelRatio, vec2(1.0, -0.65))
          * 0.012, -0.04, 0.04) * inGlass;
      if (glint != 0.0) {
        color.rgb = clamp(color.rgb + vec3(glint) * color.a,
            vec3(0.0), vec3(color.a));
      }
    }
    fragColor = color;
  }
}
