#version 460 core

const float PI = 3.14159265358979323846;

uniform SpriteFragUniforms {
  vec4 u_spriteParams; // (specularIntensity, shadingStrength, reserved0, reserved1)
  vec4 u_curlGeom;     // (foldOriginX, foldOriginY, dirX, dirY)
  vec4 u_curlParams;   // (radius, curlActive, layerMode, maxCurlS)
} u_spriteFrag;

uniform sampler2D u_spriteAtlas; // Premultiplied RGBA8, linear filtered

in vec2 v_uv;
in vec2 v_localPos;
in vec3 v_normal;
in float v_curlS;
flat in vec4 v_tint;

out vec4 frag_color;

float computeCurlShadow(vec2 localPos, vec4 curlGeom, vec4 curlParams) {
  float R = max(curlParams.x, 1.0);
  float curlActive = curlParams.y;
  float layerMode = curlParams.z;
  float maxCurlS = curlParams.w;
  float result = 1.0;

  if (maxCurlS > 0.5) {
    vec2 foldOrigin = curlGeom.xy;
    vec2 foldDir = curlGeom.zw;
    float s = dot(localPos - foldOrigin, foldDir);
    float liftStrength = clamp(maxCurlS / (R * 1.25), 0.0, 1.0);

    if (layerMode < 0.5) {
      float shadowSpan = R * 1.65;
      float d = max(s - R * 0.35, 0.0);
      float t = clamp(d / max(shadowSpan, 1.0), 0.0, 1.0);
      float smoothFalloff = t * t * (3.0 - 2.0 * t);
      result = mix(1.0 - 0.38 * liftStrength, 1.0, smoothFalloff);
    } else if (layerMode < 1.5) {
      float piR = PI * R;
      float flapReach = max(maxCurlS - piR, 0.0);
      float flapStrength = clamp(flapReach / (R * 0.8), 0.0, 1.0);
      float softW = max(R * 0.75, 16.0);

      float sClamped = min(s, 0.0);
      float creaseT = smoothstep(-R * 1.6, 0.0, sClamped);
      float creaseShade = 0.14 * liftStrength * creaseT;

      float flapMask = smoothstep(-flapReach - softW, -flapReach + softW * 0.4, sClamped);
      float flapShade = 0.16 * flapStrength * flapMask;
      float baseShadow = 1.0 - (creaseShade + flapShade);

      if (s > 0.0 && curlActive > 0.5) {
        float u = clamp(s / (0.5 * PI * R), 0.0, 1.0);
        result = mix(baseShadow, baseShadow * 0.68, u * u);
      } else {
        result = baseShadow;
      }
    } else {
      float piR = PI * R;
      float rollT = clamp((s - 0.5 * piR) / max(0.5 * piR, 1e-4), 0.0, 1.0);
      result = mix(0.76, 0.94, rollT * (2.0 - rollT));
    }
  }
  return result;
}

void main() {
  float R = max(u_spriteFrag.u_curlParams.x, 1.0);
  float curlActive = u_spriteFrag.u_curlParams.y;
  float layerMode = u_spriteFrag.u_curlParams.z;
  float maxCurlS = u_spriteFrag.u_curlParams.w;
  float horizonS = 0.5 * PI * R;

  if (curlActive > 0.5) {
    if (layerMode > 0.5 && layerMode < 1.5) {
      if (v_curlS > horizonS) {
        discard;
      }
    } else if (layerMode > 1.5) {
      if (v_curlS <= horizonS) {
        discard;
      }
    }
  }

  vec4 texel = texture(u_spriteAtlas, v_uv);
  vec4 premul = vec4(texel.rgb * v_tint.rgb * v_tint.a, texel.a * v_tint.a);
  float specularIntensity = clamp(u_spriteFrag.u_spriteParams.x, 0.0, 1.0);
  float shadingStrength = clamp(u_spriteFrag.u_spriteParams.y, 0.0, 1.0);
  float keepParams = (u_spriteFrag.u_spriteParams.z +
                      u_spriteFrag.u_spriteParams.w) * 0.0;

  if (premul.a <= 0.001) {
    frag_color = vec4(0.0);
  } else {
    if (maxCurlS > 0.5) {
      vec3 baseRgb = clamp(premul.rgb / premul.a, 0.0, 1.0);
      vec3 N = normalize(v_normal);
      if (layerMode > 1.5) {
        N = -N;
      }
      vec3 L = normalize(vec3(0.06, -0.14, 0.988));
      float ndotl = clamp(dot(N, L), 0.0, 1.0);
      float diffuse = 0.74 + 0.26 * ndotl;
      float shadow = computeCurlShadow(
        v_localPos,
        u_spriteFrag.u_curlGeom,
        u_spriteFrag.u_curlParams
      );
      float light = diffuse * shadow;
      vec3 litRgb = clamp(baseRgb * mix(0.62, 1.0, light) + vec3(keepParams), 0.0, 1.0);
      premul.rgb = litRgb * premul.a;
    } else if (specularIntensity > 0.001 || shadingStrength > 0.001) {
      vec3 baseRgb = clamp(premul.rgb / premul.a, 0.0, 1.0);
      vec3 N = normalize(v_normal);
      if (N.z < 0.0) {
        N = -N;
      }
      vec3 L = normalize(vec3(-0.25, -0.35, 0.90));
      vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
      float ndotl = clamp(dot(N, L), 0.0, 1.0);
      float spec = pow(max(dot(N, H), 0.0), 24.0) * specularIntensity;
      float shadeMix = max(specularIntensity, shadingStrength);
      vec3 litRgb = clamp(
        baseRgb * mix(1.0, 0.80 + 0.20 * ndotl, shadeMix) + vec3(spec * 0.40) + vec3(keepParams),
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
