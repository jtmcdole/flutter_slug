#version 460 core

uniform SpriteFragUniforms {
  vec4 u_spriteParams; // (specularIntensity, reserved0, reserved1, reserved2)
} u_spriteFrag;

uniform sampler2D u_spriteAtlas; // Premultiplied RGBA8, linear filtered

in vec2 v_uv;
in vec3 v_normal;
flat in vec4 v_tint;

out vec4 frag_color;

void main() {
  vec4 texel = texture(u_spriteAtlas, v_uv);
  vec4 premul = vec4(texel.rgb * v_tint.rgb * v_tint.a, texel.a * v_tint.a);
  float specularIntensity = clamp(u_spriteFrag.u_spriteParams.x, 0.0, 1.0);
  float keepParams = (u_spriteFrag.u_spriteParams.y +
                      u_spriteFrag.u_spriteParams.z +
                      u_spriteFrag.u_spriteParams.w) * 0.0;

  if (premul.a <= 0.001) {
    frag_color = vec4(0.0);
  } else {
    if (specularIntensity > 0.001) {
      vec3 baseRgb = clamp(premul.rgb / premul.a, 0.0, 1.0);
      vec3 N = normalize(v_normal);
      if (N.z < 0.0) {
        N = -N;
      }
      vec3 L = normalize(vec3(-0.25, -0.35, 0.90));
      vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
      float ndotl = clamp(dot(N, L), 0.0, 1.0);
      float spec = pow(max(dot(N, H), 0.0), 24.0) * specularIntensity;
      vec3 litRgb = clamp(
        baseRgb * mix(1.0, 0.80 + 0.20 * ndotl, specularIntensity) + vec3(spec * 0.40) + vec3(keepParams),
        0.0,
        1.0
      );
      premul.rgb = litRgb * premul.a;
    } else {
      premul.rgb += vec3(keepParams);
    }
    frag_color = premul;
  }
}
