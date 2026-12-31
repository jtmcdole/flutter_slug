#version 460 core

#include <surface_math.glsl>

in vec2 a_localPos;      // Logical-pixel quad vertex (Y-down)
in vec2 a_emCoord;       // Glyph-local em-space coordinate (Y-up)
in vec2 a_dilateDir;     // Outward dilation signs (-1/0/+1, -1/0/+1) in glyph em-space
in vec4 a_emBasis;       // (dLocalX/dEmX, dLocalY/dEmX, dLocalX/dEmY, dLocalY/dEmY)
in vec4 a_bandTransform; // (bandScaleX, bandScaleY, bandOffsetX, bandOffsetY)
in vec4 a_bandMeta;      // (bandOriginX, bandOriginY, bandCount, opticalBoostEligible)
in vec4 a_color;         // Unpremultiplied RGBA (or (1,1,1,groupOpacity) for gradients)
in vec2 a_paintCoord;    // Emoji-local em-space coordinate (Y-up) for COLRv1 gradients
in vec4 a_paintMeta;     // (paintKind, descTexelOffset, extendMode, signedInvFontSize)

out vec2 v_emCoord;
out vec2 v_paintCoord;
out vec2 v_localPos;
out vec3 v_normal;
out float v_curlS;
flat out vec4 v_bandTransform;
flat out vec4 v_bandMeta;
flat out vec4 v_color;
flat out vec4 v_paintMeta;

void main() {
  SurfaceEval baseEval = evalSurfaceWithJacobian(a_localPos);

  // Analytic screen-space pixel density along the glyph's local em axes.
  // Works identically for standard text, COLRv0, mirrored verso pages, and
  // arbitrary affine COLRv1 clip transforms under 3D tilt or curved folds.
  vec2 uLocal = a_emBasis.xy;
  vec2 vLocal = a_emBasis.zw;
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

  vec2 dLocal = uLocal * dEm.x + vLocal * dEm.y;
  vec2 dilatedLocal = a_localPos + dLocal;
  vec2 dilatedEm = a_emCoord + dEm;
  float invFontSize = abs(a_paintMeta.w);
  float mirrorSignX = (a_paintMeta.w < 0.0) ? -1.0 : 1.0;
  vec2 dilatedPaint = a_paintCoord + vec2(dLocal.x * mirrorSignX, -dLocal.y) * invFontSize;

  SurfaceEval finalEval = evalSurfaceWithJacobian(dilatedLocal);

  v_emCoord = dilatedEm;
  v_paintCoord = dilatedPaint;
  v_localPos = dilatedLocal;
  v_normal = finalEval.normal;
  v_curlS = finalEval.curlS;
  v_bandTransform = a_bandTransform;
  v_bandMeta = a_bandMeta;
  v_color = a_color;
  v_paintMeta = a_paintMeta;

  gl_Position = finalEval.clipPos;
}
