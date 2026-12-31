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
