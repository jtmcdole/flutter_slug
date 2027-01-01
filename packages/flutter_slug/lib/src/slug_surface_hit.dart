import 'dart:math' as math;
import 'dart:ui' as ui;

import 'deformer.dart';
import 'slug_camera.dart';
import 'slug_uniforms.dart';

/// Analytical forward projection and inverse pointer unprojection matching
/// `shaders/surface_math.glsl` for deformer-aware hit-testing.
abstract final class SlugSurfaceHitMapper {
  /// Projects a 2D logical-space point [localPos] through [deformer] and
  /// [camera] into widget-local screen coordinates (Y-down), matching
  /// `surface_math.glsl`.
  static ui.Offset projectToWidget({
    required ui.Offset localPos,
    required ui.Size logicalSize,
    required SlugDeformer deformer,
    ui.Rect? sheetRect,
    SlugCamera camera = const .identity(),
  }) {
    final rect = sheetRect ?? (ui.Offset.zero & logicalSize);
    final eval = _evalForward(
      x: localPos.dx,
      y: localPos.dy,
      logicalSize: logicalSize,
      deformer: deformer,
      sheetRect: rect,
      camera: camera,
    );
    return ui.Offset(eval.sx, eval.sy);
  }

  /// Unprojects a local widget pointer coordinate [pointerLocal] back into
  /// paragraph layout space `(localX - contentOffset.dx, localY - contentOffset.dy)`.
  ///
  /// Uses exact O(1) identity mapping for [SlugFlatDeformer], closed-form 3x3
  /// inverse homography for [SlugPlanar3DDeformer], and damped Newton-Raphson
  /// inversion with analytical Jacobians for curved and wave deformers.
  static ui.Offset unprojectToLayout({
    required ui.Offset pointerLocal,
    required ui.Size logicalSize,
    required SlugDeformer deformer,
    ui.Offset contentOffset = ui.Offset.zero,
    ui.Rect? sheetRect,
    SlugCamera camera = const .identity(),
  }) {
    final rect = sheetRect ?? (ui.Offset.zero & logicalSize);
    final camCenter = camera.resolveCenter(logicalSize);
    final vw = math.max(logicalSize.width, 1.0);
    final vh = math.max(logicalSize.height, 1.0);
    // Map widget screen pointer into logical surface space prior to deformer
    // inversion when camera zoom/center differs from identity.
    final unzoomedPointer = ui.Offset(
      camCenter.dx + (pointerLocal.dx - vw * 0.5) / camera.zoom,
      camCenter.dy + (pointerLocal.dy - vh * 0.5) / camera.zoom,
    );
    final localSurface = switch (deformer) {
      SlugFlatDeformer() => unzoomedPointer,
      final SlugPlanar3DDeformer planar => _invertPlanar3D(
        unzoomedPointer,
        planar,
      ),
      SlugCylinderFoldDeformer() ||
      SlugCurvedSurfaceDeformer() ||
      SlugWaveRibbonDeformer() => _invertViaNewton(
        pointerLocal: pointerLocal,
        logicalSize: logicalSize,
        deformer: deformer,
        sheetRect: rect,
        camera: camera,
        initialGuess: unzoomedPointer,
      ),
    };
    return localSurface - contentOffset;
  }

  static ui.Offset _invertPlanar3D(
    ui.Offset pointerLocal,
    SlugPlanar3DDeformer deformer,
  ) {
    // Column-major Matrix4 storage: entry(row, col) = m[col * 4 + row].
    // Forward shader computes:
    //   [hx, hy, hw]^T = H * [x, y, 1]^T, screen = (hx / hw, hy / hw).
    final m = deformer.transform.storage;
    final h00 = m[0];
    final h10 = m[1];
    final h20 = m[3];
    final h01 = m[4];
    final h11 = m[5];
    final h21 = m[7];
    final h02 = m[12];
    final h12 = m[13];
    final h22 = m[15];

    final c00 = h11 * h22 - h12 * h21;
    final c01 = -(h10 * h22 - h12 * h20);
    final c02 = h10 * h21 - h11 * h20;

    final c10 = -(h01 * h22 - h02 * h21);
    final c11 = h00 * h22 - h02 * h20;
    final c12 = -(h00 * h21 - h01 * h20);

    final c20 = h01 * h12 - h02 * h11;
    final c21 = -(h00 * h12 - h02 * h10);
    final c22 = h00 * h11 - h01 * h10;

    final det = h00 * c00 + h01 * c01 + h02 * c02;
    if (det.abs() < 1e-12) {
      return pointerLocal;
    }

    final sx = pointerLocal.dx;
    final sy = pointerLocal.dy;
    // Adjugate(H) = cofactor^T.
    final u = c00 * sx + c10 * sy + c20;
    final v = c01 * sx + c11 * sy + c21;
    final q = c02 * sx + c12 * sy + c22;
    if (q.abs() < 1e-9) {
      return pointerLocal;
    }
    return ui.Offset(u / q, v / q);
  }

  static ui.Offset _invertViaNewton({
    required ui.Offset pointerLocal,
    required ui.Size logicalSize,
    required SlugDeformer deformer,
    required ui.Rect sheetRect,
    required SlugCamera camera,
    required ui.Offset initialGuess,
  }) {
    var x = initialGuess.dx;
    var y = initialGuess.dy;
    for (var iter = 0; iter < 8; iter++) {
      final f = _evalForward(
        x: x,
        y: y,
        logicalSize: logicalSize,
        deformer: deformer,
        sheetRect: sheetRect,
        camera: camera,
      );
      final errX = f.sx - pointerLocal.dx;
      final errY = f.sy - pointerLocal.dy;
      if (errX * errX + errY * errY < 1e-8) {
        break;
      }
      final det = f.dsxDx * f.dsyDy - f.dsxDy * f.dsyDx;
      if (det.abs() < 1e-8) {
        break;
      }
      final invDet = 1.0 / det;
      final stepX = (f.dsyDy * errX - f.dsxDy * errY) * invDet;
      final stepY = (-f.dsyDx * errX + f.dsxDx * errY) * invDet;
      x -= stepX.clamp(-120.0, 120.0);
      y -= stepY.clamp(-120.0, 120.0);
    }
    if (!x.isFinite || !y.isFinite) {
      return initialGuess;
    }
    return ui.Offset(x, y);
  }

  static ({
    double sx,
    double sy,
    double dsxDx,
    double dsxDy,
    double dsyDx,
    double dsyDy,
  })
  _evalForward({
    required double x,
    required double y,
    required ui.Size logicalSize,
    required SlugDeformer deformer,
    required ui.Rect sheetRect,
    required SlugCamera camera,
  }) {
    final vw = math.max(logicalSize.width, 1.0);
    final vh = math.max(logicalSize.height, 1.0);
    final viewCx = vw * 0.5;
    final viewCy = vh * 0.5;
    final camCenter = camera.resolveCenter(logicalSize);
    final cx = camCenter.dx;
    final cy = camCenter.dy;
    final zoom = camera.zoom;
    final camDist = math.max(
      SlugUniformPacking.cameraDistance(deformer, sheetRect),
      200.0,
    );

    ({
      double sx,
      double sy,
      double dsxDx,
      double dsxDy,
      double dsyDx,
      double dsyDy,
    })
    projectPos3(
      double px,
      double py,
      double pz,
      double dpxDx,
      double dpyDx,
      double dpzDx,
      double dpxDy,
      double dpyDy,
      double dpzDy,
    ) {
      final relX = px - cx;
      final relY = py - cy;
      final rawW = (camDist - pz) / camDist;
      final w = math.max(rawW, 0.15);
      final invW = 1.0 / w;
      final zPersp = rawW > 0.15 ? (invW / camDist) : 0.0;
      final scale = zoom * invW;
      return (
        sx: viewCx + relX * scale,
        sy: viewCy + relY * scale,
        dsxDx: scale * (dpxDx + relX * (dpzDx * zPersp)),
        dsxDy: scale * (dpxDy + relX * (dpzDy * zPersp)),
        dsyDx: scale * (dpyDx + relY * (dpzDx * zPersp)),
        dsyDy: scale * (dpyDy + relY * (dpzDy * zPersp)),
      );
    }

    switch (deformer) {
      case SlugFlatDeformer():
        return (
          sx: viewCx + (x - cx) * zoom,
          sy: viewCy + (y - cy) * zoom,
          dsxDx: zoom,
          dsxDy: 0.0,
          dsyDx: 0.0,
          dsyDy: zoom,
        );

      case final SlugPlanar3DDeformer planar:
        final m = planar.transform.storage;
        final hx = m[0] * x + m[4] * y + m[12];
        final hy = m[1] * x + m[5] * y + m[13];
        final hw = math.max(m[3] * x + m[7] * y + m[15], 1e-3);
        final invW = 1.0 / hw;
        final lx = hx * invW;
        final ly = hy * invW;
        return (
          sx: viewCx + (lx - cx) * zoom,
          sy: viewCy + (ly - cy) * zoom,
          dsxDx: (m[0] - lx * m[3]) * invW * zoom,
          dsxDy: (m[4] - lx * m[7]) * invW * zoom,
          dsyDx: (m[1] - ly * m[3]) * invW * zoom,
          dsyDy: (m[5] - ly * m[7]) * invW * zoom,
        );

      case final SlugCylinderFoldDeformer cyl:
        final fold = SlugUniformPacking.resolveCylinderFold(cyl, sheetRect);
        final s =
            (x - fold.foldOriginX) * fold.dirX +
            (y - fold.foldOriginY) * fold.dirY;
        final r = fold.radius;
        final piR = math.pi * r;
        if (!fold.isActive || s <= 0.0) {
          return projectPos3(x, y, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0);
        }
        if (s < piR) {
          final theta = s / r;
          final sinT = math.sin(theta);
          final cosT = math.cos(theta);
          final shift = r * sinT - s;
          final px = x + shift * fold.dirX;
          final py = y + shift * fold.dirY;
          final pz = r * (1.0 - cosT);
          final cm1 = cosT - 1.0;
          return projectPos3(
            px,
            py,
            pz,
            1.0 + cm1 * fold.dirX * fold.dirX,
            cm1 * fold.dirX * fold.dirY,
            sinT * fold.dirX,
            cm1 * fold.dirY * fold.dirX,
            1.0 + cm1 * fold.dirY * fold.dirY,
            sinT * fold.dirY,
          );
        }
        final shift = -(2.0 * s - piR);
        return projectPos3(
          x + shift * fold.dirX,
          y + shift * fold.dirY,
          2.0 * r,
          1.0 - 2.0 * fold.dirX * fold.dirX,
          -2.0 * fold.dirX * fold.dirY,
          0.0,
          -2.0 * fold.dirY * fold.dirX,
          1.0 - 2.0 * fold.dirY * fold.dirY,
          0.0,
        );

      case final SlugCurvedSurfaceDeformer curved:
        final spanX = math.max(sheetRect.width, 1.0);
        final spanY = math.max(sheetRect.height, 1.0);
        final rcx = sheetRect.left + spanX * 0.5;
        final rcy = sheetRect.top + spanY * 0.5;
        final u = x - rcx;
        final v = y - rcy;

        var px = x;
        var zx = 0.0;
        var cosPhi = 1.0;
        var sinPhi = 0.0;
        if (curved.arcRadians.abs() > 1e-4) {
          final phi = (u / spanX) * curved.arcRadians;
          sinPhi = math.sin(phi);
          cosPhi = math.cos(phi);
          final invK = spanX / curved.arcRadians;
          px = rcx + invK * sinPhi;
          zx = invK * (1.0 - cosPhi);
        }

        final arcY = (curved.verticalCurvature * 2.5).clamp(-math.pi, math.pi);
        var py = y;
        var zy = 0.0;
        var cosPsi = 1.0;
        var sinPsi = 0.0;
        if (arcY.abs() > 1e-4) {
          final psi = (v / spanY) * arcY;
          sinPsi = math.sin(psi);
          cosPsi = math.cos(psi);
          final invKy = spanY / arcY;
          py = rcy + invKy * sinPsi;
          zy = invKy * (1.0 - cosPsi);
        }

        return projectPos3(
          px,
          py,
          curved.depthOffset + zx + zy,
          cosPhi,
          0.0,
          sinPhi,
          0.0,
          cosPsi,
          sinPsi,
        );

      case final SlugWaveRibbonDeformer wave:
        final spanX = math.max(sheetRect.width, 1.0);
        final spanY = math.max(sheetRect.height, 1.0);
        final rcx = sheetRect.left + spanX * 0.5;
        final rcy = sheetRect.top + spanY * 0.5;
        final wDirX = math.cos(wave.angleRadians);
        final wDirY = math.sin(wave.angleRadians);
        final wPerpX = -wDirY;
        final wPerpY = wDirX;
        final uCoord = (x - rcx) * wDirX + (y - rcy) * wDirY;
        final k = (2.0 * math.pi) / math.max(wave.wavelength, 1.0);
        final eta = k * uCoord + wave.phase;
        final sinE = math.sin(eta);
        final cosE = math.cos(eta);
        final amp = wave.amplitude;
        final ampZ = amp * SlugUniformPacking.waveZMultiplier;
        final g = k * amp * cosE;
        final gz = k * ampZ * cosE;
        return projectPos3(
          x + amp * sinE * wPerpX,
          y + amp * sinE * wPerpY,
          ampZ * sinE,
          1.0 + g * wDirX * wPerpX,
          g * wDirX * wPerpY,
          gz * wDirX,
          g * wDirY * wPerpX,
          1.0 + g * wDirY * wPerpY,
          gz * wDirY,
        );
    }
  }
}
