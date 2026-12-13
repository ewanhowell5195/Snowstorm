#ifndef MINECRAFT_FOG_GLSL
#define MINECRAFT_FOG_GLSL

layout(std140) uniform Fog {
  vec4 SsFogColor;
  float FogEnvironmentalStart;
  float FogEnvironmentalEnd;
  float FogRenderDistanceStart;
  float FogRenderDistanceEnd;
  float FogSkyEnd;
  float FogCloudsEnd;
};

const vec3 SS_END_FOG = vec3(96.0, 114.0, 126.0) / 255.0;
const vec3 SS_WATER_FOG = vec3(113.0, 173.0, 206.0) / 255.0;

vec3 ss_brightest(vec3 color, float scale) {
  return color * min(scale, 1.0 / max(color.r, max(color.g, color.b)));
}

vec4 ss_fog_color() {
  vec3 color = SsFogColor.rgb;
  // the water fog start distance attribute defaults to -8 and nothing else goes below 0
  if (FogEnvironmentalStart < -1.0) {
    // ocean and river biomes have a water fog blue of 0x33, which FogRenderer scales towards full as water vision builds up
    float scale = max(color.r, max(color.g, color.b)) / (51.0 / 255.0);
    return vec4(scale < 1.0 ? SS_WATER_FOG * scale : mix(SS_WATER_FOG, ss_brightest(SS_WATER_FOG, 1e6), min((scale - 1.0) / 4.0, 1.0)), SsFogColor.a);
  }
  // the_end fog_color is #181318, which FogRenderer only scales evenly or darkens by 0.7 red and 0.6 green and blue for boss fog
  if (color.b > 0.0 && abs(color.g / color.b - 19.0 / 24.0) < 0.01) {
    float ratio = color.b / color.r;
    if (ratio > 0.85 && ratio < 1.002) {
      float darken = clamp((1.0 - ratio) / (0.4 - 0.3 * ratio), 0.0, 1.0);
      float scale = color.r / (1.0 - 0.3 * darken) / (24.0 / 255.0);
      return vec4(ss_brightest(SS_END_FOG, scale) * vec3(1.0 - 0.3 * darken, 1.0 - 0.4 * darken, 1.0 - 0.4 * darken), SsFogColor.a);
    }
  }
  return SsFogColor;
}

#define FogColor ss_fog_color()

float linear_fog_value(float vertexDistance, float fogStart, float fogEnd) {
  if (vertexDistance <= fogStart) {
    return 0.0;
  } else if (vertexDistance >= fogEnd) {
    return 1.0;
  }

  return (vertexDistance - fogStart) / (fogEnd - fogStart);
}

float total_fog_value(float sphericalVertexDistance, float cylindricalVertexDistance, float environmentalStart, float environmantalEnd, float renderDistanceStart, float renderDistanceEnd) {
  return max(linear_fog_value(sphericalVertexDistance, environmentalStart, environmantalEnd), linear_fog_value(cylindricalVertexDistance, renderDistanceStart, renderDistanceEnd));
}

vec4 apply_fog(vec4 inColor, float sphericalVertexDistance, float cylindricalVertexDistance, float environmentalStart, float environmantalEnd, float renderDistanceStart, float renderDistanceEnd, vec4 fogColor) {
  float fogValue = total_fog_value(sphericalVertexDistance, cylindricalVertexDistance, environmentalStart, environmantalEnd, renderDistanceStart, renderDistanceEnd);
  return vec4(mix(inColor.rgb, fogColor.rgb, fogValue * fogColor.a), inColor.a);
}

float fog_spherical_distance(vec3 pos) {
  return length(pos);
}

float fog_cylindrical_distance(vec3 pos) {
  float distXZ = length(pos.xz);
  float distY = abs(pos.y);
  return max(distXZ, distY);
}

#endif
