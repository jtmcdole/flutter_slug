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
  'sheet_surface.vert': _sheetSurfaceVert,
  'sheet_surface.frag': _sheetSurfaceFrag,
  'decor_quad.vert': _decorQuadVert,
  'decor_quad.frag': _decorQuadFrag,
};

const String _surfaceMathGlsl = r'''
// Shared surface deformation and analytic screen-space Jacobian math for
// flutter_slug vertex shaders (slug_text.vert, emoji_sprite.vert,
// sheet_surface.vert, decor_quad.vert).
//
// Deformer kind dispatch (u_vert.u_deformerHeader.x):
//   0.0 = SlugFlatDeformer          (LOD0 1x1 quad)
//   1.0 = SlugPlanar3DDeformer      (LOD0 1x1 quad, projective Matrix4 homography)
//   2.0 = SlugCylinderFoldDeformer  (LOD1 4x1 strip, cylindrical fold + flap)
//   3.0 = SlugCurvedSurfaceDeformer (LOD1 4x1 strip, concave/convex XR panel)
//   4.0 = SlugWaveRibbonDeformer    (LOD1 4x2 grid, traveling sinusoidal ribbon)

const float PI = 3.14159265358979323846;

uniform VertUniforms {
  mat4 u_planarTransform; // bytes   0..63: 4x4 projective transform (kind == 1)
  vec4 u_viewportAndFb;   // bytes  64..79: (logicalW, logicalH, physW, physH)
  vec4 u_deformerHeader;  // bytes  80..95: (kind, auxFlag, waveZMult, reserved)
  vec4 u_deformerParams;  // bytes  96..111: deformer-specific parameters
  vec4 u_deformerExtra;   // bytes 112..127: fold (originX, originY, dirX, dirY)
  vec4 u_sheetRect;       // bytes 128..143: (rectX, rectY, rectW, rectH)
  vec4 u_motionHeader;    // bytes 144..159: (baseCluster, clusterCount, 0.0, camDist)
  vec4 u_camera;          // bytes 160..175: (camCenterX, camCenterY, zoom, reserved)
} u_vert;

struct SurfaceEval {
  vec4 clipPos;
  vec3 normal;
  vec2 dPixDx; // Physical screen-pixel derivative w.r.t. localPos.x
  vec2 dPixDy; // Physical screen-pixel derivative w.r.t. localPos.y
  float curlS; // Signed distance along fold axis (0.0 for non-cylinder)
};

// Projects a homogeneous logical-pixel point into clip space while preserving
// perspective w for hardware perspective-correct varying interpolation.
vec4 projectHomogeneousLogical(vec4 h) {
  vec2 viewport = max(u_vert.u_viewportAndFb.xy, vec2(1.0));
  vec2 camCenter = u_vert.u_camera.xy;
  float zoom = max(u_vert.u_camera.z + u_vert.u_camera.w * 0.0, 1e-4);
  float w = max(h.w, 1e-3);
  vec2 rel = h.xy - camCenter * w;
  float clipX = (rel.x * zoom) / (0.5 * viewport.x);
  float clipY = -(rel.y * zoom) / (0.5 * viewport.y);
  float ndcZ = clamp(0.5 + (h.z / w) * 0.0005, 0.01, 0.99);
  return vec4(clipX, clipY, ndcZ * w, w);
}

// Projects a 3D logical-space point pos3 (origin top-left, Y-down, +Z toward
// viewer) through a centered perspective camera at distance camDist, together
// with the exact quotient-rule physical screen-pixel Jacobian.
SurfaceEval projectSurfacePos3WithJacobian(
  vec3 pos3,
  vec3 dPosX,
  vec3 dPosY,
  vec3 normal,
  float curlS,
  vec2 viewport,
  vec2 dpr,
  float camDist
) {
  vec2 camCenter = u_vert.u_camera.xy;
  float zoom = max(u_vert.u_camera.z + u_vert.u_camera.w * 0.0, 1e-4);
  vec2 relXY = pos3.xy - camCenter;
  float d = max(camDist, 200.0);
  float rawW = (d - pos3.z) / d;
  float w = max(rawW, 0.15);
  float invW = 1.0 / w;
  float zPerspFactor = (rawW > 0.15) ? (invW / d) : 0.0;

  vec2 ndcXY = vec2(
    (relXY.x * zoom) / (0.5 * viewport.x),
    -(relXY.y * zoom) / (0.5 * viewport.y)
  );
  float ndcZ = clamp(0.5 - pos3.z * 0.0004, 0.01, 0.99);

  vec2 scaleXY = (dpr * zoom) * invW;
  vec2 dPixDx = scaleXY * (dPosX.xy + relXY * (dPosX.z * zPerspFactor));
  vec2 dPixDy = scaleXY * (dPosY.xy + relXY * (dPosY.z * zPerspFactor));

  SurfaceEval outEval;
  outEval.clipPos = vec4(ndcXY, ndcZ * w, w);
  outEval.normal = normal;
  outEval.dPixDx = dPixDx;
  outEval.dPixDy = dPixDy;
  outEval.curlS = curlS;
  return outEval;
}

// Evaluates surface position, normal, and closed-form screen-pixel Jacobian
// for a 2D logical-pixel point localPos (origin top-left, Y-down).
SurfaceEval evalSurfaceWithJacobian(vec2 localPos) {
  vec2 viewport = max(u_vert.u_viewportAndFb.xy, vec2(1.0));
  vec2 fbSize = max(u_vert.u_viewportAndFb.zw, vec2(1.0));
  vec2 dpr = fbSize / viewport;
  float zoom = max(u_vert.u_camera.z + u_vert.u_camera.w * 0.0, 1e-4);
  float kind = u_vert.u_deformerHeader.x;
  float camDist = u_vert.u_motionHeader.w;

  SurfaceEval result;
  if (kind < 0.5) {
    // SlugFlatDeformer fast path: identity 2D surface.
    vec4 h = vec4(localPos.x, localPos.y, 0.0, 1.0);
    result.clipPos = projectHomogeneousLogical(h);
    result.normal = vec3(0.0, 0.0, 1.0);
    result.dPixDx = vec2(dpr.x * zoom, 0.0);
    result.dPixDy = vec2(0.0, dpr.y * zoom);
    result.curlS = 0.0;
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
    result.dPixDx = dLogDx * (dpr * zoom);
    result.dPixDy = dLogDy * (dpr * zoom);
    result.curlS = 0.0;
  } else if (kind < 2.5) {
    // SlugCylinderFoldDeformer: piecewise C1 cylindrical roll + overturned flap.
    float R = max(u_vert.u_deformerParams.x, 1.0);
    float curlActive = u_vert.u_deformerParams.y;
    vec2 foldOrigin = u_vert.u_deformerExtra.xy;
    vec2 foldDir = u_vert.u_deformerExtra.zw;
    float s = dot(localPos - foldOrigin, foldDir);
    float piR = PI * R;

    vec3 pos3;
    vec3 normal;
    vec3 dPosX;
    vec3 dPosY;
    if (curlActive < 0.5 || s <= 0.0) {
      pos3 = vec3(localPos, 0.0);
      normal = vec3(0.0, 0.0, 1.0);
      dPosX = vec3(1.0, 0.0, 0.0);
      dPosY = vec3(0.0, 1.0, 0.0);
    } else if (s < piR) {
      float theta = s / R;
      float sinT = sin(theta);
      float cosT = cos(theta);
      vec2 xy = localPos + (R * sinT - s) * foldDir;
      float z = R * (1.0 - cosT);
      pos3 = vec3(xy, z);
      normal = vec3(-sinT * foldDir, cosT);
      float cMinus1 = cosT - 1.0;
      dPosX = vec3(vec2(1.0, 0.0) + (cMinus1 * foldDir.x) * foldDir, sinT * foldDir.x);
      dPosY = vec3(vec2(0.0, 1.0) + (cMinus1 * foldDir.y) * foldDir, sinT * foldDir.y);
    } else {
      vec2 xy = localPos - (2.0 * s - piR) * foldDir;
      pos3 = vec3(xy, 2.0 * R);
      normal = vec3(0.0, 0.0, -1.0);
      dPosX = vec3(vec2(1.0, 0.0) - (2.0 * foldDir.x) * foldDir, 0.0);
      dPosY = vec3(vec2(0.0, 1.0) - (2.0 * foldDir.y) * foldDir, 0.0);
    }

    result = projectSurfacePos3WithJacobian(
      pos3,
      dPosX,
      dPosY,
      normal,
      s,
      viewport,
      dpr,
      camDist
    );
  } else if (kind < 3.5) {
    // SlugCurvedSurfaceDeformer: concave/convex cylindrical or toroidal XR panel.
    float arcX = u_vert.u_deformerParams.y;
    float vertCurv = u_vert.u_deformerParams.z;
    float depthOff = u_vert.u_deformerParams.w;
    vec2 rectSpan = max(u_vert.u_sheetRect.zw, vec2(1.0));
    vec2 rectCenter = u_vert.u_sheetRect.xy + rectSpan * 0.5;
    float u = localPos.x - rectCenter.x;
    float v = localPos.y - rectCenter.y;

    float px = localPos.x;
    float zx = 0.0;
    float cosPhi = 1.0;
    float sinPhi = 0.0;
    if (abs(arcX) > 1e-4) {
      float phi = (u / rectSpan.x) * arcX;
      sinPhi = sin(phi);
      cosPhi = cos(phi);
      float invK = rectSpan.x / arcX;
      px = rectCenter.x + invK * sinPhi;
      zx = invK * (1.0 - cosPhi);
    }

    float arcY = clamp(vertCurv * 2.5, -PI, PI);
    float py = localPos.y;
    float zy = 0.0;
    float cosPsi = 1.0;
    float sinPsi = 0.0;
    if (abs(arcY) > 1e-4) {
      float psi = (v / rectSpan.y) * arcY;
      sinPsi = sin(psi);
      cosPsi = cos(psi);
      float invKy = rectSpan.y / arcY;
      py = rectCenter.y + invKy * sinPsi;
      zy = invKy * (1.0 - cosPsi);
    }

    vec3 pos3 = vec3(px, py, depthOff + zx + zy);
    vec3 dPosX = vec3(cosPhi, 0.0, sinPhi);
    vec3 dPosY = vec3(0.0, cosPsi, sinPsi);
    vec3 rawNormal = vec3(
      -sinPhi * cosPsi,
      -cosPhi * sinPsi,
      cosPhi * cosPsi
    );
    float nLen = length(rawNormal);
    vec3 normal = (nLen > 1e-6) ? (rawNormal / nLen) : vec3(0.0, 0.0, 1.0);

    result = projectSurfacePos3WithJacobian(
      pos3,
      dPosX,
      dPosY,
      normal,
      0.0,
      viewport,
      dpr,
      camDist
    );
  } else {
    // SlugWaveRibbonDeformer: traveling sinusoidal ribbon with analytic slope
    // derivative k*A*cos(k*u + phase) and exact orthogonal surface normal.
    float amp = u_vert.u_deformerParams.x;
    float wavelength = max(u_vert.u_deformerParams.y, 1.0);
    float phase = u_vert.u_deformerParams.z;
    float angle = u_vert.u_deformerParams.w;
    float zMult = u_vert.u_deformerHeader.z;
    vec2 rectSpan = max(u_vert.u_sheetRect.zw, vec2(1.0));
    vec2 rectCenter = u_vert.u_sheetRect.xy + rectSpan * 0.5;

    vec2 wDir = vec2(cos(angle), sin(angle));
    vec2 wPerp = vec2(-wDir.y, wDir.x);
    float uCoord = dot(localPos - rectCenter, wDir);
    float k = (2.0 * PI) / wavelength;
    float eta = k * uCoord + phase;
    float sinE = sin(eta);
    float cosE = cos(eta);

    float ampZ = amp * zMult;
    vec2 xy = localPos + (amp * sinE) * wPerp;
    float z = ampZ * sinE;
    float g = k * amp * cosE;
    float gz = k * ampZ * cosE;

    vec3 dPosX = vec3(vec2(1.0, 0.0) + (g * wDir.x) * wPerp, gz * wDir.x);
    vec3 dPosY = vec3(vec2(0.0, 1.0) + (g * wDir.y) * wPerp, gz * wDir.y);
    vec3 normal = normalize(vec3(-gz * wDir, 1.0));

    result = projectSurfacePos3WithJacobian(
      vec3(xy, z),
      dPosX,
      dPosY,
      normal,
      0.0,
      viewport,
      dpr,
      camDist
    );
  }
  return result;
}
''';

const String _slugTextVert = r'''
#version 460 core

#include <surface_math.glsl>

// Per-cluster motion lookup table (RGBA32F, width 1024; 1x1 identity when inactive).
// Each cluster occupies 2 consecutive texels:
//   texel 0: (tx, ty, scale, rotationRadians)
//   texel 1: (tintR_or_neg1, tintG, tintB, effectiveAlpha)
uniform sampler2D u_motionTex;

in vec2 a_localPos;      // Logical-pixel quad vertex (Y-down)
in vec2 a_emCoord;       // Glyph-local em-space coordinate (Y-up)
in vec2 a_dilateDir;     // Outward dilation signs (-1/0/+1, -1/0/+1) in glyph em-space
in vec4 a_emBasis;       // (dLocalX/dEmX, dLocalY/dEmX, dLocalX/dEmY, dLocalY/dEmY)
in vec4 a_bandTransform; // (bandScaleX, bandScaleY, bandOffsetX, bandOffsetY)
in vec4 a_bandMeta;      // (bandOriginX, bandOriginY, bandCount, opticalBoostEligible)
in vec4 a_color;         // Unpremultiplied RGBA (or (1,1,1,groupOpacity) for gradients)
in vec2 a_paintCoord;    // Emoji-local em-space coordinate (Y-up) for COLRv1 gradients
in vec4 a_paintMeta;     // (paintKind, descTexelOffset, extendMode, signedInvFontSize)
in vec4 a_clusterMeta;   // (clusterIndex, pivotX, pivotY, reserved)
in vec4 a_gridCoord;     // (col, row, cols, rows) for wireframe cell overlay

out vec2 v_emCoord;
out vec2 v_paintCoord;
out vec2 v_localPos;
out vec3 v_normal;
out float v_curlS;
out vec4 v_grid;
flat out vec4 v_bandTransform;
flat out vec4 v_bandMeta;
flat out vec4 v_color;
flat out vec4 v_paintMeta;

vec2 rotateAndScale2D(vec2 v, float s, float cosA, float sinA) {
  return vec2(v.x * cosA - v.y * sinA, v.x * sinA + v.y * cosA) * s;
}

void main() {
  float invFontSize = abs(a_paintMeta.w);
  float mirrorSignX = (a_paintMeta.w < 0.0) ? -1.0 : 1.0;

  // Orthogonal per-cluster motion evaluated BEFORE surface deformation so
  // animations run at 60-120 FPS with zero mesh buffer rebuilds.
  vec4 m0 = vec4(0.0, 0.0, 1.0, 0.0);
  vec4 m1 = vec4(-1.0, 1.0, 1.0, 1.0);
  int motionCount = int(round(u_vert.u_motionHeader.y));
  if (motionCount > 0) {
    int cIdx = int(round(a_clusterMeta.x));
    if (cIdx >= 0 && cIdx < motionCount) {
      int baseCluster = int(round(u_vert.u_motionHeader.x));
      int texelIdx = (baseCluster + cIdx) * 2;
      m0 = texelFetch(u_motionTex, ivec2(texelIdx & 1023, texelIdx >> 10), 0);
      m1 = texelFetch(
        u_motionTex,
        ivec2((texelIdx + 1) & 1023, (texelIdx + 1) >> 10),
        0
      );
    }
  }

  vec2 pivot = a_clusterMeta.yz;
  vec2 trans = vec2(m0.x * mirrorSignX, m0.y);
  float cScale = max(m0.z, 0.0);
  float cRot = m0.w * mirrorSignX;
  float cosR = cos(cRot);
  float sinR = sin(cRot);
  float effectiveAlpha = clamp(m1.w, 0.0, 1.0);

  vec4 outColor = a_color;
  if (m1.x >= 0.0) {
    if (a_paintMeta.x < 0.5 && a_bandMeta.w > 0.5) {
      // Monochrome text: replace ink RGB with tintOverride and apply alpha.
      outColor = vec4(m1.rgb, effectiveAlpha);
    } else {
      // Color emojis (COLRv0, COLRv1 solid & gradients): tint multiplicatively.
      outColor = vec4(a_color.rgb * m1.rgb, a_color.a * effectiveAlpha);
    }
  } else {
    outColor.a = a_color.a * effectiveAlpha;
  }

  vec2 movedLocalPos = pivot + rotateAndScale2D(a_localPos - pivot, cScale, cosR, sinR) + trans;
  vec2 uLocal = rotateAndScale2D(a_emBasis.xy, cScale, cosR, sinR);
  vec2 vLocal = rotateAndScale2D(a_emBasis.zw, cScale, cosR, sinR);

  vec2 dilatedLocal = movedLocalPos;
  vec2 dilatedEm = a_emCoord;
  vec2 dilatedPaint = a_paintCoord;

  if (cScale > 1e-5 && effectiveAlpha > 1e-5) {
    SurfaceEval baseEval = evalSurfaceWithJacobian(movedLocalPos);

    // Analytic screen-space pixel density along the cluster-transformed em axes.
    vec2 dPixEmX = baseEval.dPixDx * uLocal.x + baseEval.dPixDy * uLocal.y;
    vec2 dPixEmY = baseEval.dPixDx * vLocal.x + baseEval.dPixDy * vLocal.y;
    float pxPerEmX = max(length(dPixEmX), 0.05);
    float pxPerEmY = max(length(dPixEmY), 0.05);

    // 0.75 physical-pixel outward dilation clamped to 2.5 logical px per axis
    // so grazing-angle glyphs never clip or blow up at the cylinder horizon.
    // Interior LOD1 seam vertices carry a_dilateDir == 0.0 so seams stay exact.
    float maxEmStepX = 2.5 / max(length(uLocal), 1.0);
    float maxEmStepY = 2.5 / max(length(vLocal), 1.0);
    vec2 dEm = a_dilateDir * vec2(
      clamp(0.75 / pxPerEmX, 0.0, maxEmStepX),
      clamp(0.75 / pxPerEmY, 0.0, maxEmStepY)
    );

    vec2 dLocalMoved = uLocal * dEm.x + vLocal * dEm.y;
    vec2 dLocalUnmoved = a_emBasis.xy * dEm.x + a_emBasis.zw * dEm.y;
    dilatedLocal = movedLocalPos + dLocalMoved;
    dilatedEm = a_emCoord + dEm;
    dilatedPaint = a_paintCoord + vec2(dLocalUnmoved.x * mirrorSignX, -dLocalUnmoved.y) * invFontSize;
  } else {
    // Collapse hidden/zero-scale clusters cleanly to pivot without NaNs.
    dilatedLocal = pivot + trans;
    outColor.a = 0.0;
  }

  SurfaceEval finalEval = evalSurfaceWithJacobian(dilatedLocal);

  v_emCoord = dilatedEm;
  v_paintCoord = dilatedPaint;
  v_localPos = dilatedLocal;
  v_normal = finalEval.normal;
  v_curlS = finalEval.curlS;
  v_grid = a_gridCoord;
  v_bandTransform = a_bandTransform;
  v_bandMeta = a_bandMeta;
  v_color = outColor;
  v_paintMeta = a_paintMeta;

  gl_Position = finalEval.clipPos;
}
''';

const String _slugTextFrag = r'''
#version 460 core

const float PI = 3.14159265358979323846;

uniform SlugFragUniforms {
  vec4 u_renderParams; // (opticalStemBoost, specularIntensity, debugOverlay, shadingStrength)
  vec4 u_curlGeom;     // (foldOriginX, foldOriginY, dirX, dirY)
  vec4 u_curlParams;   // (radius, curlActive, layerMode, maxCurlS)
  vec4 u_spreadParams; // (spineX, invSpineBand, gutterStrength, landingBlend)
} u_frag;

uniform sampler2D u_curveTex; // RGBA32F, width 4096
uniform sampler2D u_bandTex;  // RGBA8 UNorm, width 4096
uniform sampler2D u_paintTex; // RGBA32F, width 1024 (COLRv1 gradient table)

in vec2 v_emCoord;
in vec2 v_paintCoord;
in vec2 v_localPos;
in vec3 v_normal;
in float v_curlS;
in vec4 v_grid;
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

float computeCurlShadow(
  vec2 localPos,
  vec4 curlGeom,
  vec4 curlParams,
  float landingBlend
) {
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
      float rollShadow = mix(0.76, 0.94, rollT * (2.0 - rollT));
      result = mix(rollShadow, 1.0, landingBlend);
    }
  }
  return result;
}

// Cool-to-hot diagnostic ramp mapping actual curve loop iterations:
//   0      -> dark navy
//   1..2   -> deep blue
//   3..5   -> cyan -> emerald green
//   6..9   -> warm yellow -> orange
//   10+    -> bright crimson red
vec3 bandHeatmapColor(float evalCount) {
  vec3 cNavy = vec3(0.06, 0.10, 0.28);
  vec3 cBlue = vec3(0.11, 0.30, 0.86);
  vec3 cCyan = vec3(0.05, 0.76, 0.74);
  vec3 cGreen = vec3(0.22, 0.84, 0.34);
  vec3 cYellow = vec3(0.98, 0.86, 0.14);
  vec3 cOrange = vec3(0.99, 0.46, 0.08);
  vec3 cRed = vec3(0.96, 0.12, 0.16);

  vec3 res;
  if (evalCount <= 1.0) {
    res = mix(cNavy, cBlue, clamp(evalCount, 0.0, 1.0));
  } else if (evalCount <= 3.0) {
    res = mix(cBlue, cCyan, (evalCount - 1.0) * 0.5);
  } else if (evalCount <= 5.0) {
    res = mix(cCyan, cGreen, (evalCount - 3.0) * 0.5);
  } else if (evalCount <= 7.0) {
    res = mix(cGreen, cYellow, (evalCount - 5.0) * 0.5);
  } else if (evalCount <= 10.0) {
    res = mix(cYellow, cOrange, (evalCount - 7.0) / 3.0);
  } else {
    res = mix(cOrange, cRed, clamp((evalCount - 10.0) / 4.0, 0.0, 1.0));
  }
  return res;
}

void main() {
  // HARDWARE INVARIANT #1: Hoist fwidth(v_emCoord) to line 1 of main(), above
  // every if/branch/discard, and NEVER use early return statements in main().
  vec2 emsPerPixel = max(fwidth(v_emCoord), vec2(1e-5));
  vec2 gridFw = max(fwidth(v_grid.xy), vec2(1e-4));
  vec2 pixelsPerEm = 1.0 / emsPerPixel;

  float R = max(u_frag.u_curlParams.x, 1.0);
  float curlActive = u_frag.u_curlParams.y;
  float layerMode = u_frag.u_curlParams.z;
  float maxCurlS = u_frag.u_curlParams.w;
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

  uint curveIters = 0u;

  // 1. Horizontal (+X) raycast
  float xcov = 0.0;
  float xwgt = 0.0;

  uvec2 hBand = fetchBand(calcBandLoc(glyphLoc, uint(hBandIndex)));
  uint hCount = min(hBand.x, 256u);
  ivec2 hListLoc = calcBandLoc(glyphLoc, hBand.y);

  for (uint i = 0u; i < hCount; ++i) {
    curveIters += 1u;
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
    curveIters += 1u;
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
  int debugMode = int(round(u_frag.u_renderParams.z));
  float shadingStrength = clamp(u_frag.u_renderParams.w, 0.0, 1.0);

  float spineX = u_frag.u_spreadParams.x;
  float invSpineBand = u_frag.u_spreadParams.y;
  float gutterStrength = clamp(u_frag.u_spreadParams.z, 0.0, 1.0);
  float landingBlend = clamp(u_frag.u_spreadParams.w, 0.0, 1.0);
  float spineT = clamp(abs(v_localPos.x - spineX) * invSpineBand, 0.0, 1.0);
  float spineAO = mix(1.0 - 0.14 * gutterStrength, 1.0, spineT * spineT * (3.0 - 2.0 * spineT));

  // Use if/else rather than early return so SPIRV-Cross never wraps main()
  // in a do { ... break; } while (false) loop (preserves ANGLE/D3D11 fwidth).
  if (debugMode == 2) {
    // SlugDebugOverlayMode.bandHeatmap: visualize executed curve iterations
    // across the bounding quad with a crisp glyph ink contour highlight.
    vec3 heatRgb = bandHeatmapColor(float(curveIters));
    float contour = 4.0 * cov * (1.0 - cov);
    vec3 finalRgb = clamp(
      mix(heatRgb * 0.72, heatRgb * 1.08 + vec3(0.10), cov) + vec3(contour * 0.55),
      0.0,
      1.0
    );
    float alpha = mix(0.56, 0.96, cov);
    frag_color = vec4(finalRgb * alpha, alpha);
  } else if (debugMode == 3) {
    // SlugDebugOverlayMode.overdraw: additive fragment touch counter
    // (blend equation ONE + ONE set by engine). Single quad = cool crimson,
    // multi-layer COLRv0/COLRv1 stacks heat up through orange to gold/white.
    vec3 quantumRgb = vec3(0.18, 0.055, 0.02) + vec3(0.05, 0.03, 0.02) * cov;
    float quantumA = 0.22 + 0.06 * cov;
    frag_color = vec4(quantumRgb, quantumA);
  } else {
    vec4 inkOut = vec4(0.0);
    if (cov > 0.001) {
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
        vec4 gradPremul = evalGradientPaint(paintKind, descBase, extendMode, v_paintCoord);
        paintPremul = vec4(
          gradPremul.rgb * v_color.rgb * v_color.a,
          gradPremul.a * v_color.a
        );
      }

      if (paintPremul.a > 1e-5) {
        if (maxCurlS > 0.5 || gutterStrength > 0.001) {
          vec3 baseRgb = paintPremul.rgb / paintPremul.a;
          vec3 N = normalize(v_normal);
          if (layerMode > 1.5) {
            N = -N;
          }
          vec3 L = normalize(vec3(0.06, -0.14, 0.988));
          float ndotl = clamp(dot(N, L), 0.0, 1.0);
          float diffuse = 0.74 + 0.26 * ndotl;
          float shadow = computeCurlShadow(
            v_localPos,
            u_frag.u_curlGeom,
            u_frag.u_curlParams,
            landingBlend
          );
          float versoFactor = (layerMode > 1.5 && gutterStrength > 0.001)
            ? mix(0.94, 1.0, landingBlend)
            : 1.0;
          float light = diffuse * spineAO * versoFactor * shadow;
          vec3 litRgb = clamp(baseRgb * mix(0.62, 1.0, light), 0.0, 1.0);
          paintPremul.rgb = litRgb * paintPremul.a;
        } else if (specularIntensity > 0.001 || shadingStrength > 0.001) {
          vec3 baseRgb = paintPremul.rgb / paintPremul.a;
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
            baseRgb * mix(1.0, 0.80 + 0.20 * ndotl, shadeMix) + vec3(spec * 0.40),
            0.0,
            1.0
          );
          paintPremul.rgb = litRgb * paintPremul.a;
        }
        if (debugMode == 4) {
          // Direct engine call cacheStatus hint (liveVector = warm amber).
          vec3 baseRgb = paintPremul.rgb / paintPremul.a;
          vec3 amberRgb = mix(baseRgb, vec3(0.96, 0.62, 0.04), 0.40);
          paintPremul.rgb = amberRgb * paintPremul.a;
        }
      }

      inkOut = paintPremul * cov;
    }

    if (debugMode == 1) {
      // SlugDebugOverlayMode.wireframe: render crisp outer 0.75px dilated quad
      // bounds (cyan), interior LOD1 4x1/4x2 subdivision seams (amber), and
      // faint cell diagonals over dimmed glyph ink.
      vec2 distToOuter = min(v_grid.xy, v_grid.zw - v_grid.xy) / gridFw;
      float outerEdge = 1.0 - smoothstep(0.65, 1.45, min(distToOuter.x, distToOuter.y));

      vec2 fracG = fract(v_grid.xy);
      vec2 distToCell = min(fracG, 1.0 - fracG) / gridFw;
      float cellEdge = (1.0 - smoothstep(0.50, 1.25, min(distToCell.x, distToCell.y))) *
                       (1.0 - outerEdge);

      float diagDist = abs(fracG.x + fracG.y - 1.0) / max(gridFw.x + gridFw.y, 1e-4);
      float diagEdge = (1.0 - smoothstep(0.30, 0.95, diagDist)) *
                       (1.0 - max(outerEdge, cellEdge));

      vec4 dimmedInk = inkOut * 0.55;
      vec3 wireRgb = vec3(0.0, 0.90, 1.0) * outerEdge +
                     vec3(1.0, 0.62, 0.11) * cellEdge +
                     vec3(0.35, 0.85, 1.0) * (diagEdge * 0.28);
      float wireA = clamp(outerEdge * 0.95 + cellEdge * 0.90 + diagEdge * 0.24, 0.0, 1.0);
      vec4 wirePremul = vec4(wireRgb * wireA, wireA);
      // Composite wireframe over dimmed ink in premultiplied alpha space.
      frag_color = wirePremul + dimmedInk * (1.0 - wirePremul.a);
    } else {
      frag_color = inkOut;
    }
  }
}
''';

const String _emojiSpriteVert = r'''
#version 460 core

#include <surface_math.glsl>

// Per-cluster motion lookup table (RGBA32F, width 1024; 1x1 identity when inactive).
uniform sampler2D u_motionTex;

in vec2 a_localPos;    // Logical-pixel quad vertex (Y-down)
in vec2 a_uv;          // Normalized atlas UV in [0..1]
in vec4 a_tint;        // Unpremultiplied RGBA tint/opacity
in vec4 a_clusterMeta; // (clusterIndex, pivotX, pivotY, mirrorSignX)
in vec4 a_gridCoord;   // (col, row, cols, rows) for wireframe overlay

out vec2 v_uv;
out vec2 v_localPos;
out vec3 v_normal;
out float v_curlS;
out vec4 v_grid;
flat out vec4 v_tint;

vec2 rotateAndScale2D(vec2 v, float s, float cosA, float sinA) {
  return vec2(v.x * cosA - v.y * sinA, v.x * sinA + v.y * cosA) * s;
}

void main() {
  float mirrorSignX = (a_clusterMeta.w < 0.0) ? -1.0 : 1.0;

  vec4 m0 = vec4(0.0, 0.0, 1.0, 0.0);
  vec4 m1 = vec4(-1.0, 1.0, 1.0, 1.0);
  int motionCount = int(round(u_vert.u_motionHeader.y));
  if (motionCount > 0) {
    int cIdx = int(round(a_clusterMeta.x));
    if (cIdx >= 0 && cIdx < motionCount) {
      int baseCluster = int(round(u_vert.u_motionHeader.x));
      int texelIdx = (baseCluster + cIdx) * 2;
      m0 = texelFetch(u_motionTex, ivec2(texelIdx & 1023, texelIdx >> 10), 0);
      m1 = texelFetch(
        u_motionTex,
        ivec2((texelIdx + 1) & 1023, (texelIdx + 1) >> 10),
        0
      );
    }
  }

  vec2 pivot = a_clusterMeta.yz;
  vec2 trans = vec2(m0.x * mirrorSignX, m0.y);
  float cScale = max(m0.z, 0.0);
  float cRot = m0.w * mirrorSignX;
  float cosR = cos(cRot);
  float sinR = sin(cRot);
  float effectiveAlpha = clamp(m1.w, 0.0, 1.0);

  vec4 outTint = a_tint;
  if (m1.x >= 0.0) {
    outTint = vec4(a_tint.rgb * m1.rgb, a_tint.a * effectiveAlpha);
  } else {
    outTint.a = a_tint.a * effectiveAlpha;
  }

  vec2 movedLocalPos = (cScale > 1e-5 && effectiveAlpha > 1e-5)
    ? (pivot + rotateAndScale2D(a_localPos - pivot, cScale, cosR, sinR) + trans)
    : (pivot + trans);
  if (cScale <= 1e-5 || effectiveAlpha <= 1e-5) {
    outTint.a = 0.0;
  }

  SurfaceEval eval = evalSurfaceWithJacobian(movedLocalPos);
  v_uv = a_uv;
  v_localPos = movedLocalPos;
  v_normal = eval.normal;
  v_curlS = eval.curlS;
  v_grid = a_gridCoord;
  v_tint = outTint;
  gl_Position = eval.clipPos;
}
''';

const String _emojiSpriteFrag = r'''
#version 460 core

const float PI = 3.14159265358979323846;

uniform SpriteFragUniforms {
  vec4 u_spriteParams; // (specularIntensity, shadingStrength, debugOverlay, reserved)
  vec4 u_curlGeom;     // (foldOriginX, foldOriginY, dirX, dirY)
  vec4 u_curlParams;   // (radius, curlActive, layerMode, maxCurlS)
  vec4 u_spreadParams; // (spineX, invSpineBand, gutterStrength, landingBlend)
} u_spriteFrag;

uniform sampler2D u_spriteAtlas; // Premultiplied RGBA8, linear filtered

in vec2 v_uv;
in vec2 v_localPos;
in vec3 v_normal;
in float v_curlS;
in vec4 v_grid;
flat in vec4 v_tint;

out vec4 frag_color;

float computeCurlShadow(
  vec2 localPos,
  vec4 curlGeom,
  vec4 curlParams,
  float landingBlend
) {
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
      float rollShadow = mix(0.76, 0.94, rollT * (2.0 - rollT));
      result = mix(rollShadow, 1.0, landingBlend);
    }
  }
  return result;
}

void main() {
  // Hoist screen-space derivative above every conditional discard.
  vec2 gridFw = max(fwidth(v_grid.xy), vec2(1e-4));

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
  int debugMode = int(round(u_spriteFrag.u_spriteParams.z));
  float keepReserved = u_spriteFrag.u_spriteParams.w * 0.0;

  float spineX = u_spriteFrag.u_spreadParams.x;
  float invSpineBand = u_spriteFrag.u_spreadParams.y;
  float gutterStrength = clamp(u_spriteFrag.u_spreadParams.z, 0.0, 1.0);
  float landingBlend = clamp(u_spriteFrag.u_spreadParams.w, 0.0, 1.0);
  float spineT = clamp(abs(v_localPos.x - spineX) * invSpineBand, 0.0, 1.0);
  float spineAO = mix(1.0 - 0.14 * gutterStrength, 1.0, spineT * spineT * (3.0 - 2.0 * spineT));

  if (debugMode == 3) {
    // Additive overdraw fragment touch count for sprite quads.
    frag_color = vec4(0.18 + keepReserved, 0.055, 0.02, 0.22);
  } else {
    vec4 spriteOut = vec4(0.0);
    if (premul.a > 0.001) {
      if (maxCurlS > 0.5 || gutterStrength > 0.001) {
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
          u_spriteFrag.u_curlParams,
          landingBlend
        );
        float versoFactor = (layerMode > 1.5 && gutterStrength > 0.001)
          ? mix(0.94, 1.0, landingBlend)
          : 1.0;
        float light = diffuse * spineAO * versoFactor * shadow;
        vec3 litRgb = clamp(baseRgb * mix(0.62, 1.0, light) + vec3(keepReserved), 0.0, 1.0);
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
          baseRgb * mix(1.0, 0.80 + 0.20 * ndotl, shadeMix) + vec3(spec * 0.40) + vec3(keepReserved),
          0.0,
          1.0
        );
        premul.rgb = litRgb * premul.a;
      } else {
        premul.rgb += vec3(keepReserved);
      }
      spriteOut = premul;
    }

    if (debugMode == 1) {
      vec2 distToOuter = min(v_grid.xy, v_grid.zw - v_grid.xy) / gridFw;
      float outerEdge = 1.0 - smoothstep(0.65, 1.45, min(distToOuter.x, distToOuter.y));
      vec2 fracG = fract(v_grid.xy);
      vec2 distToCell = min(fracG, 1.0 - fracG) / gridFw;
      float cellEdge = (1.0 - smoothstep(0.50, 1.25, min(distToCell.x, distToCell.y))) *
                       (1.0 - outerEdge);

      vec4 dimmed = spriteOut * 0.60;
      vec3 wireRgb = vec3(0.0, 0.90, 1.0) * outerEdge +
                     vec3(1.0, 0.62, 0.11) * cellEdge;
      float wireA = clamp(outerEdge * 0.95 + cellEdge * 0.90, 0.0, 1.0);
      vec4 wirePremul = vec4(wireRgb * wireA, wireA);
      frag_color = wirePremul + dimmed * (1.0 - wirePremul.a);
    } else if (debugMode == 2) {
      // Sprite quads evaluate zero Bezier curves -> subtle navy/blue tint.
      vec3 heatRgb = vec3(0.08, 0.14, 0.36);
      float baseA = max(spriteOut.a, 0.42);
      vec3 mixedRgb = mix(heatRgb, spriteOut.rgb / max(spriteOut.a, 1e-4), spriteOut.a * 0.45);
      frag_color = vec4(mixedRgb * baseA, baseA);
    } else {
      frag_color = spriteOut;
    }
  }
}
''';

const String _sheetSurfaceVert = r'''
#version 460 core

#include <surface_math.glsl>

in vec2 a_uv; // Unit sheet UV in [0..1] x [0..1]

out vec2 v_localPos;
out vec3 v_normal;
out float v_curlS;

void main() {
  vec2 localPos = u_vert.u_sheetRect.xy + a_uv * u_vert.u_sheetRect.zw;
  SurfaceEval eval = evalSurfaceWithJacobian(localPos);
  v_localPos = localPos;
  v_normal = eval.normal;
  v_curlS = eval.curlS;
  gl_Position = eval.clipPos;
}
''';

const String _sheetSurfaceFrag = r'''
#version 460 core

const float PI = 3.14159265358979323846;

uniform SheetFragUniforms {
  vec4 u_sheetColor;   // (r, g, b, a) unpremultiplied base sheet color
  vec4 u_borderColor;  // (r, g, b, a) unpremultiplied border color
  vec4 u_sheetRect;    // (rectX, rectY, rectW, rectH)
  vec4 u_sheetStyle;   // (cornerRadius, borderWidth, shadingStrength, specularIntensity)
  vec4 u_curlGeom;     // (foldOriginX, foldOriginY, dirX, dirY)
  vec4 u_curlParams;   // (radius, curlActive, layerMode, maxCurlS)
  vec4 u_spreadParams; // (spineX, gutterStrength, landingBlend, paperGrainIntensity)
} u_sheetFrag;

in vec2 v_localPos;
in vec3 v_normal;
in float v_curlS;

out vec4 frag_color;

float paperHash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float smoothPaperNoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float a = paperHash(i);
  float b = paperHash(i + vec2(1.0, 0.0));
  float c = paperHash(i + vec2(0.0, 1.0));
  float d = paperHash(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float computeCurlShadow(
  vec2 localPos,
  vec4 curlGeom,
  vec4 curlParams,
  float landingBlend
) {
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
      float rollShadow = mix(0.76, 0.94, rollT * (2.0 - rollT));
      result = mix(rollShadow, 1.0, landingBlend);
    }
  }
  return result;
}

void main() {
  // Hoist screen-space derivatives to top of main() before any conditional discard.
  vec2 localFw = fwidth(v_localPos);
  float pxPerPage = 1.0 / max(max(localFw.x, localFw.y), 1e-4);

  vec2 halfSize = max(u_sheetFrag.u_sheetRect.zw * 0.5, vec2(0.5));
  vec2 center = u_sheetFrag.u_sheetRect.xy + halfSize;
  float maxCorner = min(halfSize.x, halfSize.y);
  float cornerR = clamp(u_sheetFrag.u_sheetStyle.x, 0.0, maxCorner);
  vec2 q = abs(v_localPos - center) - (halfSize - vec2(cornerR));
  float sdf = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - cornerR;

  float R = max(u_sheetFrag.u_curlParams.x, 1.0);
  float curlActive = u_sheetFrag.u_curlParams.y;
  float layerMode = u_sheetFrag.u_curlParams.z;
  float maxCurlS = u_sheetFrag.u_curlParams.w;
  float horizonS = 0.5 * PI * R;

  if (sdf > 0.0) {
    discard;
  }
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

  vec3 baseRgb = u_sheetFrag.u_sheetColor.rgb;
  float baseAlpha = u_sheetFrag.u_sheetColor.a;
  float borderW = max(u_sheetFrag.u_sheetStyle.y, 0.0);
  float shadingStrength = clamp(u_sheetFrag.u_sheetStyle.z, 0.0, 1.0);
  float specularIntensity = clamp(u_sheetFrag.u_sheetStyle.w, 0.0, 1.0);

  float spineX = u_sheetFrag.u_spreadParams.x;
  float gutterStrength = clamp(u_sheetFrag.u_spreadParams.y, 0.0, 1.0);
  float landingBlend = clamp(u_sheetFrag.u_spreadParams.z, 0.0, 1.0);
  float paperGrainIntensity = clamp(u_sheetFrag.u_spreadParams.w, 0.0, 1.0);

  if (paperGrainIntensity > 0.001) {
    // Smooth Hermite bilinear 2-octave paper fiber grain anchored to sheet
    // coordinates: coarse weave stays block-free at 1x..6x; fine paper tooth
    // fades in only when zoomed so 1x curls remain shimmer-free.
    vec2 sheetPos = v_localPos - u_sheetFrag.u_sheetRect.xy;
    float coarseGrain = smoothPaperNoise(sheetPos * 0.45);
    float fineWeight = smoothstep(1.2, 4.0, pxPerPage);
    float fineGrain = (fineWeight > 0.001)
      ? smoothPaperNoise(sheetPos * 2.2)
      : 0.5;
    float grain = mix(coarseGrain, fineGrain, 0.45 * fineWeight);
    baseRgb *= mix(1.0, 0.992 + 0.016 * grain, paperGrainIntensity);
  }

  if (borderW > 0.001 && u_sheetFrag.u_borderColor.a > 0.001) {
    float edgePx = max(max(localFw.x, localFw.y), 0.5);
    float borderMask = smoothstep(-borderW - edgePx, -borderW + edgePx * 0.25, sdf);
    baseRgb = mix(
      baseRgb,
      u_sheetFrag.u_borderColor.rgb,
      borderMask * u_sheetFrag.u_borderColor.a
    );
  }

  float sheetW = max(u_sheetFrag.u_sheetRect.z, 1.0);
  float spineT = clamp(abs(v_localPos.x - spineX) / (sheetW * 0.09), 0.0, 1.0);
  float spineAO = mix(1.0 - 0.14 * gutterStrength, 1.0, spineT * spineT * (3.0 - 2.0 * spineT));

  vec3 litRgb = baseRgb;
  if (maxCurlS > 0.5 || gutterStrength > 0.001) {
    vec3 N = normalize(v_normal);
    if (layerMode > 1.5) {
      N = -N;
    }
    vec3 L = normalize(vec3(0.06, -0.14, 0.988));
    float ndotl = clamp(dot(N, L), 0.0, 1.0);
    float diffuse = 0.74 + 0.26 * ndotl;
    float shadow = computeCurlShadow(
      v_localPos,
      u_sheetFrag.u_curlGeom,
      u_sheetFrag.u_curlParams,
      landingBlend
    );
    float versoFactor = (layerMode > 1.5 && gutterStrength > 0.001)
      ? mix(0.94, 1.0, landingBlend)
      : 1.0;

    float ridgeSheen = 0.0;
    if (curlActive > 0.5 && layerMode > 1.5 && v_curlS < PI * R) {
      float theta = clamp(v_curlS / R, 0.5 * PI, PI);
      float crest = sin((theta - 0.5 * PI) * 2.0);
      ridgeSheen = max(crest, 0.0) * 0.038 * (1.0 - landingBlend);
    }

    float edgeShade = (borderW <= 0.001)
      ? mix(0.93, 1.0, smoothstep(0.0, 2.5, -sdf))
      : 1.0;

    litRgb = clamp(
      baseRgb * (diffuse * spineAO * versoFactor * shadow + ridgeSheen) * edgeShade,
      0.0,
      1.0
    );
  } else if (shadingStrength > 0.001 || specularIntensity > 0.001) {
    vec3 N = normalize(v_normal);
    if (N.z < 0.0) {
      N = -N;
    }
    vec3 L = normalize(vec3(-0.28, -0.35, 0.89));
    vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
    float ndotl = clamp(dot(N, L), 0.0, 1.0);
    float spec = pow(max(dot(N, H), 0.0), 24.0) * specularIntensity;
    litRgb = clamp(
      baseRgb * mix(1.0, 0.72 + 0.34 * ndotl, shadingStrength) + vec3(spec * 0.26),
      0.0,
      1.0
    );
  }

  frag_color = vec4(litRgb * baseAlpha, baseAlpha);
}
''';

const String _decorQuadVert = r'''
#version 460 core

#include <surface_math.glsl>

in vec2 a_localPos; // Logical-pixel vertex on the surface (Y-down)
in vec4 a_color;    // Unpremultiplied RGBA decoration color

out vec2 v_localPos;
out vec3 v_normal;
out float v_curlS;
flat out vec4 v_color;

void main() {
  SurfaceEval eval = evalSurfaceWithJacobian(a_localPos);
  v_localPos = a_localPos;
  v_normal = eval.normal;
  v_curlS = eval.curlS;
  v_color = a_color;
  gl_Position = eval.clipPos;
}
''';

const String _decorQuadFrag = r'''
#version 460 core

const float PI = 3.14159265358979323846;

uniform DecorFragUniforms {
  vec4 u_decorParams;  // (specularIntensity, shadingStrength, debugOverlay, reserved)
  vec4 u_curlGeom;     // (foldOriginX, foldOriginY, dirX, dirY)
  vec4 u_curlParams;   // (radius, curlActive, layerMode, maxCurlS)
  vec4 u_spreadParams; // (spineX, invSpineBand, gutterStrength, landingBlend)
} u_decorFrag;

in vec2 v_localPos;
in vec3 v_normal;
in float v_curlS;
flat in vec4 v_color;

out vec4 frag_color;

float computeCurlShadow(
  vec2 localPos,
  vec4 curlGeom,
  vec4 curlParams,
  float landingBlend
) {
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
      float rollShadow = mix(0.76, 0.94, rollT * (2.0 - rollT));
      result = mix(rollShadow, 1.0, landingBlend);
    }
  }
  return result;
}

void main() {
  float R = max(u_decorFrag.u_curlParams.x, 1.0);
  float curlActive = u_decorFrag.u_curlParams.y;
  float layerMode = u_decorFrag.u_curlParams.z;
  float maxCurlS = u_decorFrag.u_curlParams.w;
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

  float specularIntensity = clamp(u_decorFrag.u_decorParams.x, 0.0, 1.0);
  float shadingStrength = clamp(u_decorFrag.u_decorParams.y, 0.0, 1.0);
  int debugMode = int(round(u_decorFrag.u_decorParams.z));
  float keepReserved = u_decorFrag.u_decorParams.w * 0.0;

  float spineX = u_decorFrag.u_spreadParams.x;
  float invSpineBand = u_decorFrag.u_spreadParams.y;
  float gutterStrength = clamp(u_decorFrag.u_spreadParams.z, 0.0, 1.0);
  float landingBlend = clamp(u_decorFrag.u_spreadParams.w, 0.0, 1.0);
  float spineT = clamp(abs(v_localPos.x - spineX) * invSpineBand, 0.0, 1.0);
  float spineAO = mix(1.0 - 0.14 * gutterStrength, 1.0, spineT * spineT * (3.0 - 2.0 * spineT));

  if (debugMode == 3) {
    frag_color = vec4(0.14 + keepReserved, 0.05, 0.02, 0.18);
  } else {
    vec3 baseRgb = v_color.rgb;
    float baseAlpha = v_color.a;
    vec3 litRgb = baseRgb;

    if (maxCurlS > 0.5 || gutterStrength > 0.001) {
      vec3 N = normalize(v_normal);
      if (layerMode > 1.5) {
        N = -N;
      }
      vec3 L = normalize(vec3(0.06, -0.14, 0.988));
      float ndotl = clamp(dot(N, L), 0.0, 1.0);
      float diffuse = 0.74 + 0.26 * ndotl;
      float shadow = computeCurlShadow(
        v_localPos,
        u_decorFrag.u_curlGeom,
        u_decorFrag.u_curlParams,
        landingBlend
      );
      float versoFactor = (layerMode > 1.5 && gutterStrength > 0.001)
        ? mix(0.94, 1.0, landingBlend)
        : 1.0;
      litRgb = clamp(
        baseRgb * mix(0.66, 1.0, diffuse * spineAO * versoFactor * shadow) + vec3(keepReserved),
        0.0,
        1.0
      );
    } else if (specularIntensity > 0.001 || shadingStrength > 0.001) {
      vec3 N = normalize(v_normal);
      if (N.z < 0.0) {
        N = -N;
      }
      vec3 L = normalize(vec3(-0.25, -0.35, 0.90));
      vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
      float ndotl = clamp(dot(N, L), 0.0, 1.0);
      float spec = pow(max(dot(N, H), 0.0), 24.0) * specularIntensity;
      float shadeMix = max(specularIntensity, shadingStrength);
      litRgb = clamp(
        baseRgb * mix(1.0, 0.78 + 0.22 * ndotl, shadeMix) + vec3(spec * 0.28) + vec3(keepReserved),
        0.0,
        1.0
      );
    } else {
      litRgb = clamp(baseRgb + vec3(keepReserved), 0.0, 1.0);
    }

    frag_color = vec4(litRgb * baseAlpha, baseAlpha);
  }
}
''';
