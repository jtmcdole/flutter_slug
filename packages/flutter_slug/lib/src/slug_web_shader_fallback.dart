/// Canonical fallback copies of `packages/flutter_slug/shaders/*.glsl` used on
/// Web ONLY when `rootBundle` cannot serve package assets (specifically inside
/// `flutter test --platform chrome --wasm`, whose `FlutterWebPlatform` does not
/// mount `build/flutter_assets`).
///
/// Production Web builds (`flutter build web --wasm`) load the raw `.glsl`
/// files from Flutter's asset bundle first. A VM unit test asserts exact
/// byte-for-byte equality with `packages/flutter_slug/shaders/*.glsl` so these
/// fallbacks can never drift.
const Map<String, String> kSlugWebFallbackShaderSources = {
  'surface_math.glsl': _surfaceMathGlsl,
  'slug_text.vert': _slugTextVert,
  'slug_text.frag': _slugTextFrag,
  'emoji_sprite.vert': _emojiSpriteVert,
  'emoji_sprite.frag': _emojiSpriteFrag,
};

const String _surfaceMathGlsl = r'''
// Shared surface deformation and analytic screen-space Jacobian math for
// flutter_slug vertex shaders (slug_text.vert and emoji_sprite.vert).
//
// Deformer kind dispatch (u_vert.u_deformerHeader.x):
//   0.0 = SlugFlatDeformer        (LOD0 1x1 quad)
//   1.0 = SlugPlanar3DDeformer    (LOD0 1x1 quad, projective Matrix4 homography)
//   2.0 = SlugCylinderFoldDeformer (reserved for Step 3)
//   3.0 = SlugCurvedSurfaceDeformer (reserved for Step 3)
//   4.0 = SlugWaveRibbonDeformer   (reserved for Step 3)

const float PI = 3.14159265358979323846;

uniform VertUniforms {
  mat4 u_planarTransform; // 4x4 projective transform in logical-pixel space
  vec4 u_viewportAndFb;   // (logicalW, logicalH, physW, physH)
  vec4 u_deformerHeader;  // (kind, specularIntensity, reserved0, reserved1)
  vec4 u_deformerParams;  // Step 3 deformer parameters (radius/angle/progress/wave)
} u_vert;

struct SurfaceEval {
  vec4 clipPos;
  vec3 normal;
  vec2 dPixDx; // Physical screen-pixel derivative w.r.t. localPos.x
  vec2 dPixDy; // Physical screen-pixel derivative w.r.t. localPos.y
};

// Projects a homogeneous logical-pixel point into clip space while preserving
// perspective w for hardware perspective-correct varying interpolation.
vec4 projectHomogeneousLogical(vec4 h) {
  vec2 viewport = max(u_vert.u_viewportAndFb.xy, vec2(1.0));
  float w = max(h.w, 1e-3);
  float clipX = (2.0 * h.x / viewport.x) - w;
  float clipY = w - (2.0 * h.y / viewport.y);
  float ndcZ = clamp(0.5 + (h.z / w) * 0.0005, 0.01, 0.99);
  return vec4(clipX, clipY, ndcZ * w, w);
}

// Evaluates surface position, normal, and closed-form screen-pixel Jacobian
// for a 2D logical-pixel point localPos (origin top-left, Y-down).
SurfaceEval evalSurfaceWithJacobian(vec2 localPos) {
  vec2 viewport = max(u_vert.u_viewportAndFb.xy, vec2(1.0));
  vec2 fbSize = max(u_vert.u_viewportAndFb.zw, vec2(1.0));
  vec2 dpr = fbSize / viewport;
  float kind = u_vert.u_deformerHeader.x;

  SurfaceEval result;
  if (kind < 0.5) {
    // SlugFlatDeformer fast path: identity 2D surface.
    vec4 h = vec4(localPos.x, localPos.y, 0.0, 1.0);
    result.clipPos = projectHomogeneousLogical(h);
    result.normal = vec3(0.0, 0.0, 1.0);
    result.dPixDx = vec2(dpr.x, 0.0);
    result.dPixDy = vec2(0.0, dpr.y);
  } else if (kind < 1.5) {
    // SlugPlanar3DDeformer: exact projective homography + analytic quotient-rule
    // screen-pixel Jacobian for 0.75px outward dilation at grazing angles.
    vec4 h = u_vert.u_planarTransform * vec4(localPos.x, localPos.y, 0.0, 1.0);
    vec4 c0 = u_vert.u_planarTransform[0];
    vec4 c1 = u_vert.u_planarTransform[1];
    float w = max(h.w, 1e-3);
    float invW = 1.0 / w;
    vec3 p3 = h.xyz * invW;

    vec2 dLogDx = (c0.xy - p3.xy * c0.w) * invW;
    vec2 dLogDy = (c1.xy - p3.xy * c1.w) * invW;

    vec3 dp3Dx = (c0.xyz - p3 * c0.w) * invW;
    vec3 dp3Dy = (c1.xyz - p3 * c1.w) * invW;
    vec3 rawNormal = cross(dp3Dx, dp3Dy);
    float nLen = length(rawNormal);

    result.clipPos = projectHomogeneousLogical(h);
    result.normal = (nLen > 1e-6) ? (rawNormal / nLen) : vec3(0.0, 0.0, 1.0);
    result.dPixDx = dLogDx * dpr;
    result.dPixDy = dLogDy * dpr;
  } else {
    // Step 3 dispatch hook (cylinderFold, curvedPanel, wave).
    // References all header/param slots so reflection remains consistent across
    // Vulkan, Metal, GLES, and WebGL2 before Step 3 populates curved formulas.
    float zBias = (u_vert.u_deformerParams.x + u_vert.u_deformerParams.y +
                   u_vert.u_deformerParams.z + u_vert.u_deformerParams.w +
                   u_vert.u_deformerHeader.y + u_vert.u_deformerHeader.z +
                   u_vert.u_deformerHeader.w) * 0.0;
    vec4 h = vec4(localPos.x, localPos.y, zBias, 1.0);
    result.clipPos = projectHomogeneousLogical(h);
    result.normal = vec3(0.0, 0.0, 1.0);
    result.dPixDx = vec2(dpr.x, 0.0);
    result.dPixDy = vec2(0.0, dpr.y);
  }
  return result;
}
''';

const String _slugTextVert = r'''
#version 460 core

#include <surface_math.glsl>

in vec2 a_localPos;      // Logical-pixel quad corner (Y-down)
in vec2 a_emCoord;       // Glyph-local em-space coordinate (Y-up)
in vec2 a_dilateDir;     // Outward dilation signs (-1/+1, -1/+1) in glyph em-space
in vec4 a_emBasis;       // (dLocalX/dEmX, dLocalY/dEmX, dLocalX/dEmY, dLocalY/dEmY)
in vec4 a_bandTransform; // (bandScaleX, bandScaleY, bandOffsetX, bandOffsetY)
in vec4 a_bandMeta;      // (bandOriginX, bandOriginY, bandCount, opticalBoostEligible)
in vec4 a_color;         // Unpremultiplied RGBA (or (1,1,1,groupOpacity) for gradients)
in vec2 a_paintCoord;    // Emoji-local em-space coordinate (Y-up) for COLRv1 gradients
in vec4 a_paintMeta;     // (paintKind, descTexelOffset, extendMode, invFontSize)

out vec2 v_emCoord;
out vec2 v_paintCoord;
out vec3 v_normal;
flat out vec4 v_bandTransform;
flat out vec4 v_bandMeta;
flat out vec4 v_color;
flat out vec4 v_paintMeta;

void main() {
  SurfaceEval baseEval = evalSurfaceWithJacobian(a_localPos);

  // Analytic screen-space pixel density along the glyph's local em axes.
  // Works identically for standard text, COLRv0, and arbitrary affine COLRv1
  // clip transforms (scale, rotation, shear, horizontal mirror) under 3D tilt.
  vec2 uLocal = a_emBasis.xy;
  vec2 vLocal = a_emBasis.zw;
  vec2 dPixEmX = baseEval.dPixDx * uLocal.x + baseEval.dPixDy * uLocal.y;
  vec2 dPixEmY = baseEval.dPixDx * vLocal.x + baseEval.dPixDy * vLocal.y;
  float pxPerEmX = max(length(dPixEmX), 0.05);
  float pxPerEmY = max(length(dPixEmY), 0.05);

  // 0.75 physical-pixel outward dilation clamped to 2.5 logical px per axis
  // so tilted 3D card glyphs never clip at grazing angles or blow up at horizon.
  float maxEmStepX = 2.5 / max(length(uLocal), 1.0);
  float maxEmStepY = 2.5 / max(length(vLocal), 1.0);
  vec2 dEm = a_dilateDir * vec2(
    clamp(0.75 / pxPerEmX, 0.0, maxEmStepX),
    clamp(0.75 / pxPerEmY, 0.0, maxEmStepY)
  );

  vec2 dLocal = uLocal * dEm.x + vLocal * dEm.y;
  vec2 dilatedLocal = a_localPos + dLocal;
  vec2 dilatedEm = a_emCoord + dEm;
  vec2 dilatedPaint = a_paintCoord + vec2(dLocal.x, -dLocal.y) * a_paintMeta.w;

  SurfaceEval finalEval = evalSurfaceWithJacobian(dilatedLocal);

  v_emCoord = dilatedEm;
  v_paintCoord = dilatedPaint;
  v_normal = finalEval.normal;
  v_bandTransform = a_bandTransform;
  v_bandMeta = a_bandMeta;
  v_color = a_color;
  v_paintMeta = a_paintMeta;

  gl_Position = finalEval.clipPos;
}
''';

const String _slugTextFrag = r'''
#version 460 core

const float PI = 3.14159265358979323846;

uniform SlugFragUniforms {
  vec4 u_renderParams; // (opticalStemBoost, specularIntensity, debugOverlay, extra)
} u_frag;

uniform sampler2D u_curveTex; // RGBA32F, width 4096
uniform sampler2D u_bandTex;  // RGBA8 UNorm, width 4096
uniform sampler2D u_paintTex; // RGBA32F, width 1024 (COLRv1 gradient table)

in vec2 v_emCoord;
in vec2 v_paintCoord;
in vec3 v_normal;
flat in vec4 v_bandTransform;
flat in vec4 v_bandMeta;
flat in vec4 v_color;
flat in vec4 v_paintMeta;

out vec4 frag_color;

ivec2 calcBandLoc(ivec2 origin, uint offset) {
  ivec2 loc = ivec2(origin.x + int(offset), origin.y);
  loc.y += loc.x >> 12;
  loc.x &= 4095;
  return loc;
}

uvec2 fetchBand(ivec2 loc) {
  uvec4 raw = uvec4(round(texelFetch(u_bandTex, loc, 0) * 255.0));
  return uvec2(raw.r | (raw.g << 8u), raw.b | (raw.a << 8u));
}

vec4 fetchPaint(int idx) {
  return texelFetch(u_paintTex, ivec2(idx & 1023, idx >> 10), 0);
}

// Lengyel's 0x2E74 root eligibility lookup table.
// Bit 0 => root 1 ((b - sqrt(d)) / a) eligible.
// Bit 1 => root 2 ((b + sqrt(d)) / a) eligible.
uint calcRootCode(float y1, float y2, float y3) {
  uint shift = (y1 > 0.0 ? 2u : 0u) |
               (y2 > 0.0 ? 4u : 0u) |
               (y3 > 0.0 ? 8u : 0u);
  return (0x2E74u >> shift) & 3u;
}

vec2 solveHorizPoly(vec4 p12, vec2 p3) {
  vec2 a = p12.xy - p12.zw * 2.0 + p3;
  vec2 b = p12.xy - p12.zw;

  float t1;
  float t2;
  if (abs(a.y) < 1.0 / 65536.0) {
    float t = (abs(b.y) > 1e-12) ? (p12.y / (2.0 * b.y)) : 0.0;
    t1 = t;
    t2 = t;
  } else {
    float d = sqrt(max(b.y * b.y - a.y * p12.y, 0.0));
    float ra = 1.0 / a.y;
    t1 = (b.y - d) * ra;
    t2 = (b.y + d) * ra;
  }

  return vec2(
    (a.x * t1 - 2.0 * b.x) * t1 + p12.x,
    (a.x * t2 - 2.0 * b.x) * t2 + p12.x
  );
}

vec2 solveVertPoly(vec4 p12, vec2 p3) {
  vec2 a = p12.xy - p12.zw * 2.0 + p3;
  vec2 b = p12.xy - p12.zw;

  float t1;
  float t2;
  if (abs(a.x) < 1.0 / 65536.0) {
    float t = (abs(b.x) > 1e-12) ? (p12.x / (2.0 * b.x)) : 0.0;
    t1 = t;
    t2 = t;
  } else {
    float d = sqrt(max(b.x * b.x - a.x * p12.x, 0.0));
    float ra = 1.0 / a.x;
    t1 = (b.x - d) * ra;
    t2 = (b.x + d) * ra;
  }

  return vec2(
    (a.y * t1 - 2.0 * b.y) * t1 + p12.y,
    (a.y * t2 - 2.0 * b.y) * t2 + p12.y
  );
}

float calcCoverage(float xcov, float ycov, float xwgt, float ywgt) {
  float weighted = abs(xcov * xwgt + ycov * ywgt) / max(xwgt + ywgt, 1.0 / 65536.0);
  float interior = min(abs(xcov), abs(ycov));
  return clamp(max(weighted, interior), 0.0, 1.0);
}

float applyExtend(float t, int extendMode) {
  float res;
  if (extendMode == 1) {
    res = fract(t);
  } else if (extendMode == 2) {
    res = 1.0 - abs(mod(abs(t), 2.0) - 1.0);
  } else {
    res = clamp(t, 0.0, 1.0);
  }
  return res;
}

vec4 sampleColorLine(int stopsBase, int stopCount, float t) {
  vec4 prevCol = fetchPaint(stopsBase);
  float prevOff = fetchPaint(stopsBase + 1).x;
  vec4 result = prevCol;
  bool found = (t <= prevOff || stopCount <= 1);

  for (int i = 1; i < 64; ++i) {
    if (i >= stopCount) {
      break;
    }
    vec4 curCol = fetchPaint(stopsBase + i * 2);
    float curOff = fetchPaint(stopsBase + i * 2 + 1).x;
    if (!found && t <= curOff) {
      float span = curOff - prevOff;
      float f = (span > 1e-6) ? clamp((t - prevOff) / span, 0.0, 1.0) : 1.0;
      result = mix(prevCol, curCol, f);
      found = true;
    }
    prevCol = curCol;
    prevOff = curOff;
  }

  if (!found) {
    result = prevCol;
  }
  return result;
}

vec4 evalGradientPaint(int paintKind, int descBase, int extendMode, vec2 emojiCoord) {
  vec4 t0 = fetchPaint(descBase);
  vec4 t1 = fetchPaint(descBase + 1);
  vec4 t2 = fetchPaint(descBase + 2);
  vec4 t3 = fetchPaint(descBase + 3);

  int stopCount = clamp(int(round(t0.w)), 1, 64);
  vec2 p = vec2(
    t0.x * emojiCoord.x + t0.y * emojiCoord.y + t0.z,
    t1.x * emojiCoord.x + t1.y * emojiCoord.y + t1.z
  );

  float t = 0.0;
  bool valid = true;

  if (paintKind == 1) {
    // OpenType COLRv1 linear gradient (p0, p1, p2).
    vec2 p0 = t2.xy;
    vec2 p1 = t2.zw;
    vec2 p2 = t3.xy;
    vec2 v1 = p1 - p0;
    vec2 v2 = p2 - p0;
    vec2 n = (dot(v2, v2) > 1e-10) ? vec2(-v2.y, v2.x) : v1;
    float denom = dot(v1, n);
    t = (abs(denom) > 1e-10) ? (dot(p - p0, n) / denom) : 0.0;
    t = applyExtend(t, extendMode);
  } else if (paintKind == 2) {
    // OpenType COLRv1 two-point conical/radial gradient (c0, r0, c1, r1).
    vec2 c0 = t2.xy;
    float r0 = t2.z;
    float r1 = t2.w;
    vec2 c1 = t3.xy;
    vec2 cd = c1 - c0;
    float rd = r1 - r0;
    vec2 dp = p - c0;

    if (dot(cd, cd) < 1e-10) {
      if (abs(rd) > 1e-7) {
        t = (length(dp) - r0) / rd;
        if (extendMode == 0 && r0 + clamp(t, 0.0, 1.0) * rd < 0.0) {
          valid = false;
        }
      } else {
        t = 0.0;
      }
    } else {
      float A = dot(cd, cd) - rd * rd;
      float B = dot(dp, cd) + r0 * rd;
      float C = dot(dp, dp) - r0 * r0;
      if (abs(A) < 1e-7) {
        if (abs(B) > 1e-9) {
          t = C / (2.0 * B);
          if (r0 + t * rd < 0.0) {
            valid = false;
          }
        } else {
          valid = false;
        }
      } else {
        float disc = B * B - A * C;
        if (disc < 0.0) {
          valid = false;
        } else {
          float sq = sqrt(disc);
          float s = (A >= 0.0) ? sq : -sq;
          float tHi = (B + s) / A;
          float tLo = (B - s) / A;
          if (r0 + tHi * rd >= 0.0) {
            t = tHi;
          } else if (r0 + tLo * rd >= 0.0) {
            t = tLo;
          } else {
            valid = false;
          }
        }
      }
    }
    if (valid) {
      t = applyExtend(t, extendMode);
    }
  } else {
    // OpenType COLRv1 sweep (conic) gradient.
    vec2 center = t2.xy;
    float startA = t2.z;
    float endA = t2.w;
    float span = endA - startA;
    float angle = atan(p.y - center.y, p.x - center.x);
    if (angle < 0.0) {
      angle += 2.0 * PI;
    }
    if (abs(span) < 1e-6) {
      t = 0.0;
    } else {
      float twoPi = 2.0 * PI;
      float diff = angle - startA;
      diff = diff - twoPi * floor(diff / twoPi);
      if (span < 0.0) {
        diff = twoPi - diff;
        span = -span;
      }
      if (extendMode == 0) {
        if (diff <= span) {
          t = diff / span;
        } else {
          float gapMid = span + 0.5 * (twoPi - span);
          t = (diff < gapMid) ? 1.0 : 0.0;
        }
      } else {
        t = applyExtend(diff / span, extendMode);
      }
    }
  }

  vec4 gradColor = vec4(0.0);
  if (valid) {
    gradColor = sampleColorLine(descBase + 4, stopCount, t);
  }
  return gradColor;
}

void main() {
  // HARDWARE INVARIANT #1: Hoist fwidth(v_emCoord) to line 1 of main(), above
  // every if/branch/discard, and NEVER use early return statements in main().
  vec2 emsPerPixel = max(fwidth(v_emCoord), vec2(1e-5));
  vec2 pixelsPerEm = 1.0 / emsPerPixel;

  int bandCount = max(int(round(v_bandMeta.z)), 1);
  ivec2 glyphLoc = ivec2(int(round(v_bandMeta.x)), int(round(v_bandMeta.y)));

  int hBandIndex = clamp(
    int(floor(v_emCoord.y * v_bandTransform.y + v_bandTransform.w)),
    0,
    bandCount - 1
  );
  int vBandIndex = clamp(
    int(floor(v_emCoord.x * v_bandTransform.x + v_bandTransform.z)),
    0,
    bandCount - 1
  );

  // 1. Horizontal (+X) raycast
  float xcov = 0.0;
  float xwgt = 0.0;

  uvec2 hBand = fetchBand(calcBandLoc(glyphLoc, uint(hBandIndex)));
  uint hCount = min(hBand.x, 256u);
  ivec2 hListLoc = calcBandLoc(glyphLoc, hBand.y);

  for (uint i = 0u; i < hCount; ++i) {
    uvec2 curveLoc = fetchBand(calcBandLoc(hListLoc, i));
    ivec2 cLoc = ivec2(int(curveLoc.x), int(curveLoc.y));
    vec4 p12 = texelFetch(u_curveTex, cLoc, 0) - vec4(v_emCoord, v_emCoord);
    vec2 p3 = texelFetch(u_curveTex, ivec2(cLoc.x + 1, cLoc.y), 0).xy - v_emCoord;

    if (max(max(p12.x, p12.z), p3.x) * pixelsPerEm.x < -0.5) {
      break;
    }

    uint code = calcRootCode(p12.y, p12.w, p3.y);
    if (code != 0u) {
      vec2 r = solveHorizPoly(p12, p3);
      if ((code & 1u) != 0u) {
        float sx = r.x * pixelsPerEm.x;
        xcov += clamp(sx + 0.5, 0.0, 1.0);
        xwgt = max(xwgt, clamp(1.0 - abs(sx) * 2.0, 0.0, 1.0));
      }
      if ((code & 2u) != 0u) {
        float sx = r.y * pixelsPerEm.x;
        xcov -= clamp(sx + 0.5, 0.0, 1.0);
        xwgt = max(xwgt, clamp(1.0 - abs(sx) * 2.0, 0.0, 1.0));
      }
    }
  }

  // 2. Vertical (+Y) raycast
  float ycov = 0.0;
  float ywgt = 0.0;

  uvec2 vBand = fetchBand(calcBandLoc(glyphLoc, uint(bandCount + vBandIndex)));
  uint vCount = min(vBand.x, 256u);
  ivec2 vListLoc = calcBandLoc(glyphLoc, vBand.y);

  for (uint i = 0u; i < vCount; ++i) {
    uvec2 curveLoc = fetchBand(calcBandLoc(vListLoc, i));
    ivec2 cLoc = ivec2(int(curveLoc.x), int(curveLoc.y));
    vec4 p12 = texelFetch(u_curveTex, cLoc, 0) - vec4(v_emCoord, v_emCoord);
    vec2 p3 = texelFetch(u_curveTex, ivec2(cLoc.x + 1, cLoc.y), 0).xy - v_emCoord;

    if (max(max(p12.y, p12.w), p3.y) * pixelsPerEm.y < -0.5) {
      break;
    }

    uint code = calcRootCode(p12.x, p12.z, p3.x);
    if (code != 0u) {
      vec2 r = solveVertPoly(p12, p3);
      if ((code & 1u) != 0u) {
        float sy = r.x * pixelsPerEm.y;
        ycov -= clamp(sy + 0.5, 0.0, 1.0);
        ywgt = max(ywgt, clamp(1.0 - abs(sy) * 2.0, 0.0, 1.0));
      }
      if ((code & 2u) != 0u) {
        float sy = r.y * pixelsPerEm.y;
        ycov += clamp(sy + 0.5, 0.0, 1.0);
        ywgt = max(ywgt, clamp(1.0 - abs(sy) * 2.0, 0.0, 1.0));
      }
    }
  }

  float cov = calcCoverage(xcov, ycov, xwgt, ywgt);
  int paintKind = int(round(v_paintMeta.x));
  float opticalBoostFlag = u_frag.u_renderParams.x;
  float specularIntensity = clamp(u_frag.u_renderParams.y, 0.0, 1.0);
  float debugMode = u_frag.u_renderParams.z;
  float reservedParam = u_frag.u_renderParams.w;

  // Use if/else rather than early return so SPIRV-Cross never wraps main()
  // in a do { ... break; } while (false) loop (preserves ANGLE/D3D11 fwidth).
  if (cov <= 0.001) {
    frag_color = vec4(0.0);
  } else {
    // Optical stem contrast boost applies only to monochrome text glyphs,
    // never to layered COLRv0/COLRv1 color emojis.
    if (opticalBoostFlag > 0.5 && v_bandMeta.w > 0.5) {
      cov = mix(cov, sqrt(cov), 0.22);
    }

    vec4 paintPremul;
    if (paintKind == 0) {
      paintPremul = vec4(v_color.rgb * v_color.a, v_color.a);
    } else {
      int descBase = int(round(v_paintMeta.y));
      int extendMode = int(round(v_paintMeta.z));
      paintPremul = evalGradientPaint(paintKind, descBase, extendMode, v_paintCoord) * v_color.a;
    }

    if (specularIntensity > 0.001 && paintPremul.a > 1e-5) {
      vec3 baseRgb = paintPremul.rgb / paintPremul.a;
      vec3 N = normalize(v_normal);
      if (N.z < 0.0) {
        N = -N;
      }
      vec3 L = normalize(vec3(-0.25, -0.35, 0.90));
      vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
      float ndotl = clamp(dot(N, L), 0.0, 1.0);
      float spec = pow(max(dot(N, H), 0.0), 24.0) * specularIntensity;
      vec3 litRgb = clamp(
        baseRgb * mix(1.0, 0.80 + 0.20 * ndotl, specularIntensity) + vec3(spec * 0.40),
        0.0,
        1.0
      );
      paintPremul.rgb = litRgb * paintPremul.a;
    }

    // Step 4 debug overlay hook (keeps debugMode/reservedParam statically live).
    if (debugMode > 0.5 && reservedParam < -1000.0) {
      paintPremul = vec4(1.0, 0.0, 1.0, 1.0);
    }

    // Premultiplied alpha output for Flutter ui.Image compositing.
    frag_color = paintPremul * cov;
  }
}
''';

const String _emojiSpriteVert = r'''
#version 460 core

#include <surface_math.glsl>

in vec2 a_localPos; // Logical-pixel quad corner (Y-down)
in vec2 a_uv;       // Normalized atlas UV in [0..1]
in vec4 a_tint;     // Unpremultiplied RGBA tint/opacity

out vec2 v_uv;
out vec3 v_normal;
flat out vec4 v_tint;

void main() {
  SurfaceEval eval = evalSurfaceWithJacobian(a_localPos);
  v_uv = a_uv;
  v_normal = eval.normal;
  v_tint = a_tint;
  gl_Position = eval.clipPos;
}
''';

const String _emojiSpriteFrag = r'''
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
''';
