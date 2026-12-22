#version 460 core
#include <flutter/runtime_effect.glsl>

// Only the pill's narrow inner edge bends its already painted backdrop.
// Content at the center and outside that inner edge remains unchanged.
uniform vec2 uTextureSize;
uniform vec4 uBounds;
uniform float uPixelRatio;
uniform float uLift;
uniform float uMotion;
uniform float uRefraction;
uniform sampler2D uBackdrop;
out vec4 fragColor;

vec4 sampleBackdrop(vec2 point) {
  vec2 uv = clamp(point / max(uTextureSize, vec2(1.0)),
      vec2(0.0), vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uBackdrop, uv);
}

float capsule(vec2 point, vec2 size) {
  float radius = min(size.x, size.y) * 0.5;
  vec2 q = abs(point - size * 0.5) - size * 0.5 + radius;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec2 capsuleNormal(vec2 point, vec2 size) {
  float radius = min(size.x, size.y) * 0.5;
  vec2 centered = point - size * 0.5;
  vec2 axis = max(size * 0.5 - radius, vec2(0.0));
  vec2 normal = centered - clamp(centered, -axis, axis);
  return normal / max(length(normal), 0.001);
}

void main() {
  vec2 point = FlutterFragCoord().xy;
  vec2 local = point - uBounds.xy;
  float activation = clamp(uRefraction, 0.0, 1.0);
  vec2 boundsSize = max(uBounds.zw, vec2(1.0));
  float pixelRatio = max(uPixelRatio, 0.001);
  float lift = clamp(uLift, 0.0, 1.0);
  float bandWidth = min((6.0 + lift * 1.2) * pixelRatio,
      min(boundsSize.x, boundsSize.y) * 0.26);
  float depth = (uBounds.z > 0.0 && uBounds.w > 0.0 && activation > 0.0
      && local.x > 0.0 && local.y > 0.0
      && local.x < boundsSize.x && local.y < boundsSize.y)
      ? -capsule(local, boundsSize)
      : 0.0;
  // Preserve the exact source throughout the body, outside the capsule, and
  // whenever dragging is inactive. Holding alone does not warp the scene.
  if (depth <= 0.0 || depth >= bandWidth) {
    fragColor = sampleBackdrop(point);
  } else {
    float depthFraction = depth / max(bandWidth, 0.001);
    float profile = smoothstep(0.0, 0.68, depthFraction)
        * (1.0 - smoothstep(0.68, 1.0, depthFraction));
    float weight = profile * activation;
    vec2 normal = capsuleNormal(local, boundsSize);
    float directional = 1.0
        + clamp(uMotion, -1.0, 1.0) * normal.x * 0.12;
    vec2 source = point + normal * weight * directional
        * bandWidth * (0.35 + lift * 0.018);
    float dispersion = weight * min(0.12 * pixelRatio, bandWidth * 0.02);
    vec4 green = sampleBackdrop(source);
    vec4 red = sampleBackdrop(source + normal * dispersion);
    vec4 blue = sampleBackdrop(source - normal * dispersion);
    fragColor = vec4(
        clamp(vec3(red.r, green.g, blue.b), vec3(0.0), vec3(green.a)),
        green.a);
  }
}
