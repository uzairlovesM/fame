#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform vec3 uBase;
uniform vec3 uAccentA;
uniform vec3 uAccentB;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec2 centered = uv - vec2(0.5);
  float dist = length(centered);
  float wave = 0.5 + 0.5 * sin(uv.x * 5.0 + uTime * 1.1 + cos(uv.y * 4.0 - uTime * 0.8));
  float ring = exp(-pow(dist - (0.28 + 0.03 * sin(uTime * 1.8)), 2.0) * 32.0);
  float vignette = smoothstep(1.05, 0.15, dist);
  vec3 aura = mix(uAccentA, uAccentB, wave);
  vec3 col = mix(uBase, aura, (ring * 0.72 + wave * 0.16) * vignette);
  fragColor = vec4(col, 1.0);
}
