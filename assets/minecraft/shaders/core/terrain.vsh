#version 330
#extension GL_ARB_separate_shader_objects : require

#include <minecraft:fog.glsl>
#include <minecraft:globals.glsl>
#include <minecraft:projection.glsl>
#include <minecraft:sample_lightmap.glsl>
#include <minecraft:terrainglobals.glsl>
#ifndef MULTIDRAW_TERRAIN
  #include <minecraft:chunksection.glsl>
#endif

#ifdef MULTIDRAW_TERRAIN
layout(location = 0) in ivec3 ChunkPosition;
layout(location = 1) in float ChunkVisibility;
layout(location = 2) in ivec2 BufferStartOffsets;
#endif

#ifndef OIT_ALPHA_ONLY
uniform sampler2D Sampler2;
#endif

uniform usamplerBuffer TerrainVertexBuffer;

layout(location = 0) out float sphericalVertexDistance;
layout(location = 1) out float cylindricalVertexDistance;
layout(location = 2) out vec4 vertexColor;
layout(location = 3) out vec2 texCoord0;
layout(location = 4) out float chunkVisibility;

// the snowy faces in block/snowstorm_*.json sit a multiple of 0.01 model units inside the block edge, and the multiple picks the mode
const float SS_INSET = 0.000625;
const int SS_SIDE_ALWAYS = 1;
const int SS_SIDE_SAND = 2;
const int SS_SIDE_GRASS = 3;
const int SS_SIDE_LEAVES = 4;
const int SS_TOP_SAND = 5;
const int SS_TOP_GRASS = 6;
const int SS_TOP_LEAVES = 7;
const int SS_MAX_SCAN = 12;
const vec3 SS_WATER = vec3(113.0, 173.0, 206.0) / 255.0;
// LightCoordsUtil packs sky light as level << 4, and smooth lighting averages four of them, so 237 is above any corner that has a dimmer block among its four
const uint SS_FULL_SKY = 237u;

vec3 unpackPosition(int packed) {
  return vec3((packed & 0xFF) - 7, ((packed >> 8) & 0xFF) - 7, ((packed >> 16) & 0xFF) - 7) / 15.0f;
}

// unpackUnorm4x8 intrinsic requires OpenGL 4.0+, this "should" be lowered down to same gpu instructions as unpackUnorm4x8
vec4 unpackUnorm(uint packed) {
  return vec4((packed & 0xFFu), ((packed >> 8u) & 0xFFu), ((packed >> 16u) & 0xFFu), ((packed >> 24u) & 0xFFu)) / 255.0f;
}

struct VertexData {
  vec3 position;
  vec4 color;
  vec2 UV0;
  vec2 UV2;
};

VertexData decodeVertex(usamplerBuffer vertexBuffer, ivec2 vertexBufferOffsets, int vertexID) {
  int faceID = vertexID >> 2; // gl_VertexIndex / 4
  int cornerID = vertexID & 3; // gl_VertexIndex % 4

  int startOffset = vertexBufferOffsets.x + faceID * PER_FACE_INCREMENT;

  uvec4 packedData1 = texelFetch(vertexBuffer, startOffset);
  uvec4 packedData2 = texelFetch(vertexBuffer, startOffset + 1);

  int posPacked = int(packedData1.x);
  uint colorPacked = packedData1.y;
  int bakedQuadIndex = int(packedData2.y);

  uint brightnessPacked = packedData1.z;
  uint brightnessShiftVal = 8u * uint(cornerID);
  uint brightnessUint = (brightnessPacked >> brightnessShiftVal) & 0xFFu;
  float brightness = brightnessUint / 255.0;

  int lightCoordIndex = startOffset + 3 + (cornerID >> 1);
  uint lightCoord01 = packedData1.w;
  uint lightCoord23 = packedData2.r;
  uint lightCoordUint = ((cornerID >> 1) == 1) ? lightCoord23 : lightCoord01;

  uint shiftVal = 16u * (uint(cornerID) & 1u);
  lightCoordUint = (lightCoordUint >> shiftVal) & 0xFFFFu;
  vec2 UV2 = unpackUnorm(lightCoordUint).xy;

  int bakedQuadBufferIndex = vertexBufferOffsets.y + (bakedQuadIndex * PER_BAKED_FACE_INCREMENT) + cornerID * PER_BAKED_FACE_VERTEX_INCREMENT;
  vec4 bakedPackedData1 = uintBitsToFloat(texelFetch(vertexBuffer, bakedQuadBufferIndex));
  float uv0V = uintBitsToFloat(texelFetch(vertexBuffer, bakedQuadBufferIndex + 1).r);

  vec3 position = unpackPosition(posPacked) + vec3(bakedPackedData1.x, bakedPackedData1.y, bakedPackedData1.z);
  vec4 color = vec4(unpackUnorm(colorPacked).yzw * brightness, 1.0f) ;
  vec2 UV0 = vec2(bakedPackedData1.w, uv0V);

  return VertexData(position, color, UV0, UV2);
}

int ssFaceTexel(int face) {
  return BufferStartOffsets.x + face * PER_FACE_INCREMENT;
}

int ssFaceQuad(int face) {
  return int(texelFetch(TerrainVertexBuffer, ssFaceTexel(face) + 1).y);
}

int ssCornerTexel(int quad, int corner) {
  return BufferStartOffsets.y + quad * PER_BAKED_FACE_INCREMENT + corner * PER_BAKED_FACE_VERTEX_INCREMENT;
}

vec3 ssCorner(int quad, int corner) {
  return uintBitsToFloat(texelFetch(TerrainVertexBuffer, ssCornerTexel(quad, corner)).xyz);
}

vec2 ssCornerUV(int quad, int corner) {
  int texel = ssCornerTexel(quad, corner);
  return vec2(uintBitsToFloat(texelFetch(TerrainVertexBuffer, texel).w), uintBitsToFloat(texelFetch(TerrainVertexBuffer, texel + 1).x));
}

int ssKey(ivec3 block) {
  return block.x + block.y * 16 + block.z * 256;
}

int ssKeyAt(int face) {
  return ssKey(ivec3(round(unpackPosition(int(texelFetch(TerrainVertexBuffer, ssFaceTexel(face)).x)))));
}

int ssFlatAxis(vec3 c0, vec3 c2) {
  vec3 extent = abs(c2 - c0);
  return extent.x < 0.0001 ? 0 : extent.y < 0.0001 ? 1 : extent.z < 0.0001 ? 2 : -1;
}

int ssMode(vec3 c0, vec3 c2) {
  vec3 lo = min(c0, c2);
  vec3 hi = max(c0, c2);
  int n = ssFlatAxis(c0, c2);
  if (n < 0) {
    return 0;
  }
  int u = (n + 1) % 3;
  int v = (n + 2) % 3;
  if (abs(lo[u]) + abs(hi[u] - 1.0) + abs(lo[v]) + abs(hi[v] - 1.0) > 0.0001) {
    return 0;
  }
  float inset = min(lo[n], 1.0 - lo[n]);
  int mode = int(round(inset / SS_INSET));
  if (mode < SS_SIDE_ALWAYS || mode > SS_TOP_LEAVES || abs(inset - float(mode) * SS_INSET) > 0.00002) {
    return 0;
  }
  return (n == 1) == (mode >= SS_TOP_SAND) ? mode : 0;
}

bool ssIsTop(int quad) {
  vec3 c0 = ssCorner(quad, 0);
  vec3 c2 = ssCorner(quad, 2);
  return abs(c2.y - c0.y) < 0.0001 && c0.y > 0.99;
}

int ssTopFace(int face, int count, int key) {
  for (int k = 1; k <= SS_MAX_SCAN && face - k >= 0; k++) {
    if (ssKeyAt(face - k) != key) {
      break;
    }
    if (ssIsTop(ssFaceQuad(face - k))) {
      return face - k;
    }
  }
  for (int k = 1; k <= SS_MAX_SCAN && face + k < count; k++) {
    if (ssKeyAt(face + k) != key) {
      break;
    }
    if (ssIsTop(ssFaceQuad(face + k))) {
      return face + k;
    }
  }
  return -1;
}

bool ssOpenSky(int face) {
  int texel = ssFaceTexel(face);
  uint light01 = texelFetch(TerrainVertexBuffer, texel).w;
  uint light23 = texelFetch(TerrainVertexBuffer, texel + 1).r;
  uint sky = max(max((light01 >> 8u) & 0xFFu, (light01 >> 24u) & 0xFFu), max((light23 >> 8u) & 0xFFu, (light23 >> 24u) & 0xFFu));
  return sky >= SS_FULL_SKY;
}

int ssLowerBound(int count, int key) {
  int lo = 0;
  int hi = count;
  for (int i = 0; i < 20 && lo < hi; i++) {
    int mid = (lo + hi) >> 1;
    if (ssKeyAt(mid) < key) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

vec4 ssQuadUV(int quad) {
  vec2 a = ssCornerUV(quad, 0);
  vec2 b = ssCornerUV(quad, 1);
  vec2 c = ssCornerUV(quad, 2);
  vec2 d = ssCornerUV(quad, 3);
  return vec4(min(min(a, b), min(c, d)), max(max(a, b), max(c, d)));
}

bool ssSameAbove(int count, ivec3 block, vec4 uv) {
  ivec3 above = block + ivec3(0, 1, 0);
  if (above.y > 15) {
    return false;
  }
  int key = ssKey(above);
  int first = ssLowerBound(count, key);
  vec4 tolerance = vec4(0.5) / vec4(TextureSize.xyxy);
  for (int k = 0; k < SS_MAX_SCAN && first + k < count; k++) {
    if (ssKeyAt(first + k) != key) {
      return false;
    }
    if (all(lessThan(abs(ssQuadUV(ssFaceQuad(first + k)) - uv), tolerance))) {
      return true;
    }
  }
  return false;
}

bool ssAnyAbove(int count, ivec3 block) {
  ivec3 above = block + ivec3(0, 1, 0);
  if (above.y > 15) {
    return false;
  }
  int key = ssKey(above);
  int first = ssLowerBound(count, key);
  return first < count && ssKeyAt(first) == key;
}

int ssSlot(int face, int mode, vec4 uv) {
  if (mode == SS_TOP_SAND || mode == SS_TOP_GRASS) {
    return ssOpenSky(face) ? 0 : 1;
  }
  ivec3 block = ivec3(round(unpackPosition(int(texelFetch(TerrainVertexBuffer, ssFaceTexel(face)).x))));
  int count = (BufferStartOffsets.y - BufferStartOffsets.x) / PER_FACE_INCREMENT;
  if (mode == SS_TOP_LEAVES) {
    return ssAnyAbove(count, block) ? 2 : ssOpenSky(face) ? 0 : 1;
  }
  if (mode == SS_SIDE_LEAVES && ssSameAbove(count, block, uv)) {
    return 2;
  }
  int top = ssTopFace(face, count, ssKey(block));
  if (mode == SS_SIDE_ALWAYS) {
    return top < 0 ? 1 : 0;
  }
  if (mode == SS_SIDE_SAND) {
    return top < 0 || !ssOpenSky(top) ? 1 : 0;
  }
  return top < 0 ? 2 : ssOpenSky(top) ? 0 : 1;
}

int ssSlots(int mode) {
  return mode == SS_SIDE_GRASS || mode == SS_SIDE_LEAVES || mode == SS_TOP_LEAVES ? 3 : 2;
}

// snowy faces map their whole sprite of stacked slots, so the game picks the render layer from every slot rather than only the first
vec2 ssTexCoord(int face, int quad, int mode, vec2 texCoord) {
  vec4 uv = ssQuadUV(quad);
  float slots = float(ssSlots(mode));
  float slot = (uv.w - uv.y) / slots;
  texCoord.y = uv.y + (texCoord.y - uv.y) / slots;
  return texCoord + vec2(0.0, slot * float(ssSlot(face, mode, uv)));
}

const float SV_PULL = 5e-6;
const float SV_LIFT = 0.003;
const int SV_MAX_SCAN = 8;
// matches the cover elements in block/snowverlay/snow_block.json, half a step between the SS_INSET multiples
const float SV_COVER_INSET = 0.0009375;

uint svBlock(int face) {
  return texelFetch(TerrainVertexBuffer, ssFaceTexel(face)).x;
}

// matches the probe elements in block/snowverlay/*.json
bool svIsProbe(int quad) {
  vec3 c0 = ssCorner(quad, 0);
  vec3 c2 = ssCorner(quad, 2);
  return all(lessThan(abs(c2 - c0), vec3(0.001))) && max(c0.y, c2.y) < 0.0001;
}

bool svIsOverlay(vec3 c0, vec3 c2) {
  return (abs(c2.x - c0.x) < 0.0001 || abs(c2.z - c0.z) < 0.0001) && max(c0.y, c2.y) < 0.0001 && min(c0.y, c2.y) > -0.5;
}

bool svInset(float a, float b) {
  return abs(b - a) < 0.0001 && abs(min(a, 1.0 - a) - SV_COVER_INSET) < 0.00002;
}

bool svIsCover(vec3 c0, vec3 c2) {
  return abs(c2.y - c0.y) > 0.999 && (svInset(c0.x, c2.x) || svInset(c0.z, c2.z));
}

// each full collision block darkens a corner's AO by 0.2, and shade_direction_override north scales it by 0.8
int svDeficit(int face) {
  uint shade = texelFetch(TerrainVertexBuffer, ssFaceTexel(face)).z;
  float brightness = float((shade & 0xFFu) + ((shade >> 8u) & 0xFFu) + ((shade >> 16u) & 0xFFu) + (shade >> 24u)) / 1020.0;
  return int(round((1.0 - brightness / 0.8) * 5.0));
}

void svProbe(int face, inout int probes, inout int deficit) {
  if (svIsProbe(ssFaceQuad(face))) {
    probes++;
    deficit = min(deficit, svDeficit(face));
  }
}

bool svBelowSolid(int face, int count) {
  uint block = svBlock(face);
  int probes = 0;
  int deficit = 4;
  for (int k = 1; k <= SV_MAX_SCAN && face - k >= 0 && svBlock(face - k) == block; k++) {
    svProbe(face - k, probes, deficit);
  }
  for (int k = 1; k <= SV_MAX_SCAN && face + k < count && svBlock(face + k) == block; k++) {
    svProbe(face + k, probes, deficit);
  }
  return probes == 0 || (probes == 4 && deficit >= 1);
}

void svTopLight(int face, int quad, int corner, inout VertexData vertexData) {
  vec3 here = ssCorner(quad, corner);
  int top = corner;
  for (int i = 0; i < 4; i++) {
    vec3 c = ssCorner(quad, i);
    if (abs(c.y) < 0.0001 && abs(c.x - here.x) + abs(c.z - here.z) < 0.0001) {
      top = i;
    }
  }
  uvec4 data1 = texelFetch(TerrainVertexBuffer, ssFaceTexel(face));
  uvec4 data2 = texelFetch(TerrainVertexBuffer, ssFaceTexel(face) + 1);
  uint shade = (data1.z >> (8u * uint(top))) & 0xFFu;
  uint light = ((top >> 1) == 1 ? data2.x : data1.w) >> (16u * (uint(top) & 1u));
  vertexData.color = vec4(unpackUnorm(data1.y).yzw * float(shade) / 255.0, 1.0);
  vertexData.UV2 = unpackUnorm(light & 0xFFFFu).xy;
}

void main() {
  VertexData vertexData = decodeVertex(TerrainVertexBuffer, BufferStartOffsets, gl_VertexIndex);

  int face = gl_VertexIndex >> 2;
  int quad = ssFaceQuad(face);
  vec3 c0 = ssCorner(quad, 0);
  vec3 c2 = ssCorner(quad, 2);
  int mode = ssMode(c0, c2);
  bool hidden = false;
  float pull = 0.0;
  int axis = abs(c2.x - c0.x) < 0.0001 ? 0 : 2;
  // the translucent pipelines are the only ones with an ALPHA_CUTOUT below 0.5, and water is the only block tinted in them
  #ifdef ALPHA_CUTOUT
  if (ALPHA_CUTOUT < 0.3) {
    vec3 tint = unpackUnorm(texelFetch(TerrainVertexBuffer, ssFaceTexel(face)).y).yzw;
    if (max(tint.r, max(tint.g, tint.b)) - min(tint.r, min(tint.g, tint.b)) > 0.01) {
      vertexData.color.rgb = SS_WATER * dot(vertexData.color.rgb, tint) / dot(tint, tint);
    }
  } else if (ALPHA_CUTOUT > 0.3 && mode == 0) {
    if (svIsProbe(quad)) {
      hidden = true;
    } else if (svIsOverlay(c0, c2)) {
      hidden = !svBelowSolid(face, (BufferStartOffsets.y - BufferStartOffsets.x) / PER_FACE_INCREMENT);
      if (!hidden) {
        svTopLight(face, quad, gl_VertexIndex & 3, vertexData);
        pull = 1.0;
      }
    } else if (svIsCover(c0, c2)) {
      pull = 2.0;
    }
  }
  #endif
  if (mode != 0) {
    int n = ssFlatAxis(c0, c2);
    vec3 block = round(unpackPosition(int(texelFetch(TerrainVertexBuffer, ssFaceTexel(face)).x)));
    vertexData.position[n] = block[n] + (c0[n] > 0.5 ? 1.0 : 0.0);
    vertexData.UV0 = ssTexCoord(face, quad, mode, vertexData.UV0);
    // block/snowstorm_grass.json keeps the tinted grass top in the same plane, and the snow has to win
    if (mode == SS_TOP_GRASS) {
      pull = 1.0;
      axis = 1;
    }
  }

  vec3 pos = vertexData.position + (ChunkPosition - CameraBlockPos) + CameraOffset;
  if (pull > 0.0) {
    float dist = max(length(pos), 0.001);
    float facing = max(abs(pos[axis]) / dist, 0.05);
    pos *= 1.0 - pull * (SV_LIFT / facing + SV_PULL * dist * dist) / dist;
  }
  gl_Position = hidden ? vec4(2.0, 2.0, 2.0, 1.0) : ProjMat * ModelViewMat * vec4(pos, 1.0);

  sphericalVertexDistance = fog_spherical_distance(pos);
  cylindricalVertexDistance = fog_cylindrical_distance(pos);
  #ifndef OIT_ALPHA_ONLY
  vertexColor = vertexData.color * sample_lightmap(Sampler2, vertexData.UV2);
  #else
  vertexColor = vertexData.color;
  #endif
  texCoord0 = vertexData.UV0;

  const float chunkFullyVisibleRange = 16.0;
  float dist = length(pos);
  chunkVisibility = mix(1.0, ChunkVisibility, clamp((dist - chunkFullyVisibleRange) / chunkFullyVisibleRange, 0.0, 1.0));
}
