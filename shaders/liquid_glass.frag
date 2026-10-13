#version 460 core
#include <flutter/runtime_effect.glsl>

// The engine supplies the full live backdrop texture and its dimensions.
uniform vec2 uTextureSize;
uniform vec4 uBounds;
uniform float uPixelRatio;
uniform vec4 uLens;
uniform vec3 uTouch;
uniform sampler2D uBackdrop;
out vec4 fragColor;

float capsule(vec2 point, vec2 size) {
  float radius = min(size.x, size.y) * 0.5;
  vec2 q = abs(point - size * 0.5) - size * 0.5 + radius;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec2 normalAt(vec2 point, vec2 size) {
  float e = max(uPixelRatio * 0.5, 0.5);
  vec2 n = vec2(
    capsule(point + vec2(e, 0.0), size) - capsule(point - vec2(e, 0.0), size),
    capsule(point + vec2(0.0, e), size) - capsule(point - vec2(0.0, e), size)
  );
  return n / max(length(n), 0.001);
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
  float distanceToEdge = capsule(local, uBounds.zw);
  float bevel = 1.0 - smoothstep(0.0, 13.0 * uPixelRatio, -distanceToEdge);
  // Curved edges bend the live background inward, like a convex glass lens.
  vec2 displacement = -normalAt(local, uBounds.zw) * bevel * bevel * 5.5 * uPixelRatio;
  displacement -= (local - uBounds.zw * 0.5) * 0.008;

  vec2 lensPoint = local - uLens.xy;
  float lensDistance = capsule(lensPoint, uLens.zw);
  float inLens = 1.0 - smoothstep(-uPixelRatio, uPixelRatio, lensDistance);
  float lensBevel = 1.0 - smoothstep(0.0, 10.0 * uPixelRatio, -lensDistance);
  displacement -= normalAt(lensPoint, uLens.zw) * lensBevel * inLens * 2.0 * uPixelRatio;
  displacement -= (lensPoint - uLens.zw * 0.5) * inLens * 0.018;

  vec2 touchDelta = local - uTouch.xy;
  float touchFalloff = exp(-dot(touchDelta, touchDelta) / pow(65.0 * uPixelRatio, 2.0));
  displacement -= touchDelta * touchFalloff * uTouch.z * 0.025;

  vec2 samplePoint = point + displacement;
  // The same filter layer applies a Gaussian frost after this refraction pass.
  fragColor = sampleBackdrop(samplePoint);
}
