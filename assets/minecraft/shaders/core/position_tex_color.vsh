#version 330
#extension GL_ARB_separate_shader_objects : require

#include <minecraft:dynamictransforms.glsl>
#include <minecraft:projection.glsl>

layout(location = 0) in vec3 Position;
layout(location = 1) in vec2 UV0;
layout(location = 2) in vec4 Color;

layout(location = 0) out vec2 texCoord0;
layout(location = 1) out vec4 vertexColor;

void main() {
  gl_Position = ProjMat * ModelViewMat * vec4(Position, 1.0);

  texCoord0 = UV0;
  // SkyRenderer.buildEndSky colours every end sky vertex #282828
  vertexColor = all(lessThan(abs(Color - vec4(vec3(40.0 / 255.0), 1.0)), vec4(0.001))) ? vec4(108.0, 130.0, 140.0, 255.0) / 255.0 : Color;
}
