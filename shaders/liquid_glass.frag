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
  float pixelRatio = max(uPixelRatio, 0.001);
  float minDimension = max(min(size.x, size.y), 1.0);
  float logicalMinDimension = minDimension / pixelRatio;
  float distanceInside = max(-capsule(point, size), 0.0) / pixelRatio;
  float normalizedDistance = distanceInside / logicalMinDimension;
  vec2 normal = normalAt(point, size);

  // The original shader's three independent, exponential refraction layers.
  float edge = exp(-distanceInside * uFalloff.x);
  float rim = exp(-distanceInside * uFalloff.y);
  float base = 1.0 - exp(-distanceInside * uFalloff.z);
  float intensity = edge * uRefraction.x + rim * uRefraction.y
      + base * uRefraction.z;

  vec2 uv = point / size;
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
  vec2 uv = clamp(point / uTextureSize, vec2(0.0), vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uBackdrop, uv);
}

void main() {
  vec2 point = FlutterFragCoord().xy;
  vec2 local = point - uBounds.xy;
  float pixelRatio = max(uPixelRatio, 0.001);
  float outerDistance = capsule(local, uBounds.zw);
  // Pass through outside the actual capsule, including the nested and touch
  // effects. Feather only inside its edge; never distort the corners outside.
  float inGlass = 1.0 - smoothstep(-pixelRatio, 0.0, outerDistance);
  if (inGlass <= 0.0) {
    fragColor = sampleBackdrop(point);
    return;
  }

  vec2 displacement = sourceRefraction(local, uBounds.zw);

  if (uLens.z > 0.0 && uLens.w > 0.0) {
    vec2 lensPoint = local - uLens.xy;
    float lensDistance = capsule(lensPoint, uLens.zw);
    float inLens = 1.0 - smoothstep(-pixelRatio, 0.0, lensDistance);
    // As in button.js, the selected lens adds another refraction layer to the
    // parent-displaced backdrop; only pixels inside its own capsule receive it.
    displacement += sourceRefraction(lensPoint, uLens.zw) * inLens * 0.65;
  }

  vec2 touchDelta = local - uTouch.xy;
  float touchFalloff = exp(-dot(touchDelta, touchDelta)
      / pow(65.0 * pixelRatio, 2.0));
  displacement -= touchDelta * touchFalloff * uTouch.z * 0.025;

  vec2 samplePoint = point + displacement * inGlass;
  // Blur is supplied before refraction by the composed Dart image filter.
  // Texture sampling preserves premultiplied alpha; tint and light are Dart
  // overlays, so transparent backdrop pixels remain correctly premultiplied.
  fragColor = sampleBackdrop(samplePoint);
}
