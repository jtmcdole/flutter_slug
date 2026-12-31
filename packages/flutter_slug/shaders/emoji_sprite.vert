#version 460 core

#include <surface_math.glsl>

in vec2 a_localPos; // Logical-pixel quad vertex (Y-down)
in vec2 a_uv;       // Normalized atlas UV in [0..1]
in vec4 a_tint;     // Unpremultiplied RGBA tint/opacity

out vec2 v_uv;
out vec2 v_localPos;
out vec3 v_normal;
out float v_curlS;
flat out vec4 v_tint;

void main() {
  SurfaceEval eval = evalSurfaceWithJacobian(a_localPos);
  v_uv = a_uv;
  v_localPos = a_localPos;
  v_normal = eval.normal;
  v_curlS = eval.curlS;
  v_tint = a_tint;
  gl_Position = eval.clipPos;
}
