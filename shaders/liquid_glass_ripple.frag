#version 460 core
#include <flutter/runtime_effect.glsl>

// Cross-renderer ripple sampling for a snapshot of content behind the navbar.
// All geometry uses logical canvas pixels; the sampler handles image density.
uniform vec2 uSize;
uniform vec2 uCaptureSize;
uniform vec2 uCaptureOffset;
uniform float uIntensity;
uniform vec4 uRipple0;
uniform vec4 uRipple1;
uniform vec4 uRipple2;
uniform float uBlurSigma;
uniform sampler2D uBackdrop;
out vec4 fragColor;

float capsule(vec2 point, vec2 size) {
  float radius = min(size.x, size.y) * 0.5;
  vec2 q = abs(point - size * 0.5) - size * 0.5 + radius;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

// XY is source displacement; Z limits snapshot composition to the wave front.
vec3 waterRefraction(vec2 point, vec4 ripple) {
  float progress = clamp(ripple.z, 0.0, 1.0);
  if (ripple.w <= 0.0 || progress <= 0.0 || progress >= 1.0) {
    return vec3(0.0);
  }
  vec2 delta = point - ripple.xy;
  float distance = length(delta);
  vec2 normal = delta / max(distance, 0.001);
  vec2 farthest = max(ripple.xy, uSize - ripple.xy);
  float bandWidth = 12.0;
  float radius = progress * (length(farthest) + bandWidth * 2.0);
  float band = (distance - radius) / bandWidth;
  float wave = sin(band * 2.0) * exp(-band * band * 0.65) * 1.35;
  float decay = smoothstep(0.0, 0.06, progress)
      * pow(1.0 - progress, 0.65);
  float intensity = clamp(uIntensity / 0.1, 0.0, 2.0);
  float strength = clamp(ripple.w, 0.0, 1.0) * intensity;
  float coverage = exp(-band * band * 0.65) * decay * strength;
  return vec3(normal * wave * decay * 3.5 * strength, coverage);
}

vec4 sampleCapture(vec2 point) {
  vec2 uv = clamp(point / max(uCaptureSize, vec2(1.0)),
      vec2(0.0), vec2(1.0));
  // This is a ui.Image sampler, not an engine framebuffer: no GLES y flip.
  return texture(uBackdrop, uv);
}

vec4 frostedCapture(vec2 point) {
  float sigma = max(uBlurSigma, 0.0);
  if (sigma <= 0.0) return sampleCapture(point);
  // Compact Gaussian kernel keeps the real capture softly frosted on the GPU.
  vec2 step = vec2(sigma * 0.85);
  vec4 color = sampleCapture(point) * 0.25;
  color += (sampleCapture(point + vec2(step.x, 0.0))
      + sampleCapture(point - vec2(step.x, 0.0))
      + sampleCapture(point + vec2(0.0, step.y))
      + sampleCapture(point - vec2(0.0, step.y))) * 0.125;
  color += (sampleCapture(point + step)
      + sampleCapture(point - step)
      + sampleCapture(point + vec2(step.x, -step.y))
      + sampleCapture(point + vec2(-step.x, step.y))) * 0.0625;
  return color;
}

void main() {
  vec2 point = FlutterFragCoord().xy;
  float inGlass = 1.0 - smoothstep(-1.0, 0.0, capsule(point, uSize));
  vec3 wave0 = waterRefraction(point, uRipple0);
  vec3 wave1 = waterRefraction(point, uRipple1);
  vec3 wave2 = waterRefraction(point, uRipple2);
  vec2 displacement = wave0.xy + wave1.xy + wave2.xy;
  float coverage = clamp(max(wave0.z, max(wave1.z, wave2.z)), 0.0, 1.0)
      * inGlass;
  vec4 color = frostedCapture(point + uCaptureOffset + displacement * inGlass);
  // Lighting follows the same moving wave slope as the refraction itself.
  float glint = clamp(dot(displacement, vec2(1.0, -0.65)) * 0.012,
      -0.04, 0.04) * inGlass;
  if (glint != 0.0) {
    color.rgb = clamp(color.rgb + vec3(glint) * color.a,
        vec3(0.0), vec3(color.a));
  }
  // Keep the live glass visible everywhere except the advancing optical wave.
  // Scaling every channel preserves premultiplied capture alpha.
  fragColor = color * coverage;
}
