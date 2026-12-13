#version 330
#extension GL_ARB_separate_shader_objects : require

#include <minecraft:fog.glsl>
#include <minecraft:dynamictransforms.glsl>
#include <minecraft:oit.glsl>

uniform sampler2D Sampler0;

layout(location = 0) in float sphericalVertexDistance;
layout(location = 1) in float cylindricalVertexDistance;
layout(location = 2) in vec2 texCoord0;
layout(location = 3) in vec4 vertexColor;
layout(location = 4) in vec4 vertexLight;

#ifndef OIT_ALPHA_ONLY
layout(location = 0) out vec4 fragColor;
#endif

vec4 calculateFinalColor(vec4 color) {
  color = apply_fog(color, sphericalVertexDistance, cylindricalVertexDistance, FogEnvironmentalStart, FogEnvironmentalEnd, FogRenderDistanceStart, FogRenderDistanceEnd, FogColor);

  #ifdef OIT_ACCUMULATE
  color = sampleColorForAccumulation(color);
  #endif

  return color;
}

void main() {
  vec4 texel = texture(Sampler0, texCoord0);
  // the block/*_leaves_particle textures use alpha 254 to opt out of the block colour tint
  vec4 tint = round(texel.a * 255.0) == 254.0 ? vec4(vertexLight.rgb, vertexColor.a) : vertexColor;
  vec4 color = texel * tint * ColorModulator;
  if (color.a < 0.1) {
    discard;
  }
  #ifdef OIT_ALPHA_ONLY
  executeAlphaOnlyPhase(gl_FragCoord.z, color.a);
  #else
  fragColor = calculateFinalColor(color);
  #endif
}
