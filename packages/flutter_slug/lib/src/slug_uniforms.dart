import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:vector_math/vector_math_64.dart' show Matrix4;

import 'deformer.dart';
import 'slug_camera.dart';
import 'tuning.dart';

/// Byte offsets of `VertUniforms` (`std140` layout = 176 bytes).
final class VertUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `VertUniforms`.
  const VertUniformOffsets({
    required this.totalSize,
    required this.planarTransform,
    required this.viewportAndFb,
    required this.deformerHeader,
    required this.deformerParams,
    required this.deformerExtra,
    required this.sheetRect,
    required this.motionHeader,
    required this.camera,
  });

  /// Canonical GLSL `std140` offsets used by WebGL2 and as reflection fallback.
  static const VertUniformOffsets std140 = VertUniformOffsets(
    totalSize: 176,
    planarTransform: 0,
    viewportAndFb: 64,
    deformerHeader: 80,
    deformerParams: 96,
    deformerExtra: 112,
    sheetRect: 128,
    motionHeader: 144,
    camera: 160,
  );

  /// Total byte size of the `VertUniforms` struct.
  final int totalSize;

  /// Byte offset of `mat4 u_planarTransform`.
  final int planarTransform;

  /// Byte offset of `vec4 u_viewportAndFb`.
  final int viewportAndFb;

  /// Byte offset of `vec4 u_deformerHeader`.
  final int deformerHeader;

  /// Byte offset of `vec4 u_deformerParams`.
  final int deformerParams;

  /// Byte offset of `vec4 u_deformerExtra`.
  final int deformerExtra;

  /// Byte offset of `vec4 u_sheetRect`.
  final int sheetRect;

  /// Byte offset of `vec4 u_motionHeader`.
  final int motionHeader;

  /// Byte offset of `vec4 u_camera`.
  final int camera;
}

/// Byte offsets of `SlugFragUniforms` (`std140` layout = 64 bytes).
final class SlugFragUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `SlugFragUniforms`.
  const SlugFragUniformOffsets({
    required this.totalSize,
    required this.renderParams,
    required this.curlGeom,
    required this.curlParams,
    required this.spreadParams,
  });

  /// Canonical GLSL `std140` offsets.
  static const SlugFragUniformOffsets std140 = SlugFragUniformOffsets(
    totalSize: 64,
    renderParams: 0,
    curlGeom: 16,
    curlParams: 32,
    spreadParams: 48,
  );

  /// Total byte size of `SlugFragUniforms`.
  final int totalSize;

  /// Byte offset of `vec4 u_renderParams`.
  final int renderParams;

  /// Byte offset of `vec4 u_curlGeom`.
  final int curlGeom;

  /// Byte offset of `vec4 u_curlParams`.
  final int curlParams;

  /// Byte offset of `vec4 u_spreadParams`.
  final int spreadParams;
}

/// Byte offsets of `SpriteFragUniforms` (`std140` layout = 64 bytes).
final class SpriteFragUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `SpriteFragUniforms`.
  const SpriteFragUniformOffsets({
    required this.totalSize,
    required this.spriteParams,
    required this.curlGeom,
    required this.curlParams,
    required this.spreadParams,
  });

  /// Canonical GLSL `std140` offsets.
  static const SpriteFragUniformOffsets std140 = SpriteFragUniformOffsets(
    totalSize: 64,
    spriteParams: 0,
    curlGeom: 16,
    curlParams: 32,
    spreadParams: 48,
  );

  /// Total byte size of `SpriteFragUniforms`.
  final int totalSize;

  /// Byte offset of `vec4 u_spriteParams`.
  final int spriteParams;

  /// Byte offset of `vec4 u_curlGeom`.
  final int curlGeom;

  /// Byte offset of `vec4 u_curlParams`.
  final int curlParams;

  /// Byte offset of `vec4 u_spreadParams`.
  final int spreadParams;
}

/// Byte offsets of `DecorFragUniforms` (`std140` layout = 64 bytes).
final class DecorFragUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `DecorFragUniforms`.
  const DecorFragUniformOffsets({
    required this.totalSize,
    required this.decorParams,
    required this.curlGeom,
    required this.curlParams,
    required this.spreadParams,
  });

  /// Canonical GLSL `std140` offsets.
  static const DecorFragUniformOffsets std140 = DecorFragUniformOffsets(
    totalSize: 64,
    decorParams: 0,
    curlGeom: 16,
    curlParams: 32,
    spreadParams: 48,
  );

  /// Total byte size of `DecorFragUniforms`.
  final int totalSize;

  /// Byte offset of `vec4 u_decorParams`.
  final int decorParams;

  /// Byte offset of `vec4 u_curlGeom`.
  final int curlGeom;

  /// Byte offset of `vec4 u_curlParams`.
  final int curlParams;

  /// Byte offset of `vec4 u_spreadParams`.
  final int spreadParams;
}

/// Byte offsets of `SheetFragUniforms` (`std140` layout = 112 bytes).
final class SheetFragUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `SheetFragUniforms`.
  const SheetFragUniformOffsets({
    required this.totalSize,
    required this.sheetColor,
    required this.borderColor,
    required this.sheetRect,
    required this.sheetStyle,
    required this.curlGeom,
    required this.curlParams,
    required this.spreadParams,
  });

  /// Canonical GLSL `std140` offsets.
  static const SheetFragUniformOffsets std140 = SheetFragUniformOffsets(
    totalSize: 112,
    sheetColor: 0,
    borderColor: 16,
    sheetRect: 32,
    sheetStyle: 48,
    curlGeom: 64,
    curlParams: 80,
    spreadParams: 96,
  );

  /// Total byte size of `SheetFragUniforms`.
  final int totalSize;

  /// Byte offset of `vec4 u_sheetColor`.
  final int sheetColor;

  /// Byte offset of `vec4 u_borderColor`.
  final int borderColor;

  /// Byte offset of `vec4 u_sheetRect`.
  final int sheetRect;

  /// Byte offset of `vec4 u_sheetStyle`.
  final int sheetStyle;

  /// Byte offset of `vec4 u_curlGeom`.
  final int curlGeom;

  /// Byte offset of `vec4 u_curlParams`.
  final int curlParams;

  /// Byte offset of `vec4 u_spreadParams`.
  final int spreadParams;
}

/// Resolved per-frame cylindrical fold geometry shared across IO and Web.
final class ResolvedCylinderFold {
  /// Creates a resolved cylinder fold descriptor.
  const ResolvedCylinderFold({
    required this.foldOriginX,
    required this.foldOriginY,
    required this.dirX,
    required this.dirY,
    required this.radius,
    required this.maxCurlS,
    required this.isActive,
    this.landingBlend = 0.0,
  });

  /// Inactive zero-curl fold descriptor.
  static const ResolvedCylinderFold inactive = ResolvedCylinderFold(
    foldOriginX: 0.0,
    foldOriginY: 0.0,
    dirX: 1.0,
    dirY: 0.0,
    radius: 56.0,
    maxCurlS: 0.0,
    isActive: false,
  );

  /// Fold axis origin X in logical pixels.
  final double foldOriginX;

  /// Fold axis origin Y in logical pixels.
  final double foldOriginY;

  /// Unit fold travel direction X.
  final double dirX;

  /// Unit fold travel direction Y.
  final double dirY;

  /// Effective cylinder radius in logical pixels (`>= 1.0`).
  final double radius;

  /// Maximum positive signed fold distance `s` across the sheet domain.
  final double maxCurlS;

  /// Whether cylindrical deformation and horizon splitting are active.
  final bool isActive;

  /// Smooth landing taper in `0.0..1.0` used by `spineAnchored` 2-up book
  /// spread turns to blend overturned verso color/shadow into resting flat
  /// illumination as `progress -> 1.0`.
  final double landingBlend;
}

/// Shared uniform packing and deformer geometry helpers for IO and Web.
abstract final class SlugUniformPacking {
  static final Matrix4 _identityMatrix = Matrix4.identity();

  /// Z elevation multiplier applied to `SlugWaveRibbonDeformer` amplitudes so
  /// analytic wave normals and subtle Z-foreshortening read clearly in 3D.
  static const double waveZMultiplier = 2.0;

  /// Returns the GLSL `u_deformerHeader.x` discriminator for [deformer].
  static double deformerKind(SlugDeformer deformer) => switch (deformer) {
    SlugFlatDeformer() => 0.0,
    SlugPlanar3DDeformer() => 1.0,
    SlugCylinderFoldDeformer() => 2.0,
    SlugCurvedSurfaceDeformer() => 3.0,
    SlugWaveRibbonDeformer() => 4.0,
  };

  /// Returns the specular highlight intensity (`0.0..1.0`) for [deformer].
  static double specularIntensity(SlugDeformer deformer) => switch (deformer) {
    SlugPlanar3DDeformer(:final specularIntensity) => specularIntensity,
    SlugCurvedSurfaceDeformer() => 0.22,
    SlugWaveRibbonDeformer() => 0.28,
    SlugFlatDeformer() || SlugCylinderFoldDeformer() => 0.0,
  };

  /// Returns the diffuse normal-shading blend factor (`0.0..1.0`) for [deformer].
  static double shadingStrength(SlugDeformer deformer) => switch (deformer) {
    SlugPlanar3DDeformer(:final specularIntensity) => specularIntensity,
    SlugCurvedSurfaceDeformer() => 0.55,
    SlugWaveRibbonDeformer() => 0.78,
    SlugFlatDeformer() || SlugCylinderFoldDeformer() => 0.0,
  };

  static double _smoothstep(double edge0, double edge1, double x) {
    final u = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return u * u * (3.0 - 2.0 * u);
  }

  /// Resolves [deformer] fold origin, unit direction, and curl extent across
  /// [domainRect].
  static ResolvedCylinderFold resolveCylinderFold(
    SlugCylinderFoldDeformer deformer,
    ui.Rect domainRect,
  ) {
    final prog = deformer.progress.clamp(0.0, 1.0);
    final bool useSpineLanding =
        deformer.spineAnchored && deformer.foldOrigin == null;

    final double landingBlend;
    final double effectiveAngle;
    final double radius;
    if (useSpineLanding) {
      // Ease tilt angle to 0 and cylinder radius down to 1px as t -> 1 so
      // 2-up overturned pages land flush on the opposite spread half with zero
      // geometry or brightness pop when advancing spreads.
      landingBlend = _smoothstep(0.74, 1.0, prog);
      final angleTaper = 1.0 - _smoothstep(0.65, 1.0, prog);
      effectiveAngle = deformer.angleRadians * angleTaper;
      final radiusTaper = 1.0 - _smoothstep(0.72, 1.0, prog);
      final rEnv = (0.45 + 0.55 * math.sin(math.pi * prog)) * radiusTaper;
      radius = math.max(1.0, deformer.radius * rEnv);
    } else {
      landingBlend = 0.0;
      effectiveAngle = deformer.angleRadians;
      radius = math.max(deformer.radius, 1.0);
    }

    final cosA = math.cos(effectiveAngle);
    final sinA = math.sin(effectiveAngle);
    final double dirX;
    final double dirY;
    if (deformer.reverseDirection) {
      if (cosA.abs() < 1e-6) {
        dirX = cosA;
        dirY = -sinA;
      } else {
        dirX = -cosA;
        dirY = sinA;
      }
    } else {
      dirX = cosA;
      dirY = sinA;
    }

    final l = domainRect.left;
    final t = domainRect.top;
    final r = domainRect.right;
    final b = domainRect.bottom;

    final p0 = l * dirX + t * dirY;
    final p1 = r * dirX + t * dirY;
    final p2 = l * dirX + b * dirY;
    final p3 = r * dirX + b * dirY;
    final projMin = math.min(math.min(p0, p1), math.min(p2, p3));
    final projMax = math.max(math.max(p0, p1), math.max(p2, p3));

    final double originX;
    final double originY;
    final double originProj;
    final bool isActive;

    if (deformer.foldOrigin case final explicit?) {
      originX = explicit.dx;
      originY = explicit.dy;
      originProj = originX * dirX + originY * dirY;
      isActive = (projMax - originProj) > 0.0005;
    } else {
      isActive = prog > 0.0005;
      final double endProj;
      if (useSpineLanding) {
        // Bound spine anchor is (left, centerY) for forward turns (right leaf)
        // and (right, centerY) for reverse turns (left leaf). Placing
        // originProj at spineProj - (pi/2)*R at t=1 aligns the flipped leaf
        // pixel-for-pixel onto the opposite spread page.
        final spineAnchorX = deformer.reverseDirection ? r : l;
        final spineAnchorY = (t + b) * 0.5;
        final spineProj = spineAnchorX * dirX + spineAnchorY * dirY;
        endProj = spineProj - 0.5 * math.pi * radius;
      } else {
        final span = projMax - projMin;
        endProj = projMin - span * 0.10;
      }
      originProj = projMax + (endProj - projMax) * prog;
      final cx = (l + r) * 0.5;
      final cy = (t + b) * 0.5;
      final midProj = cx * dirX + cy * dirY;
      final shift = originProj - midProj;
      originX = cx + shift * dirX;
      originY = cy + shift * dirY;
    }

    final maxCurlS = math.max(0.0, projMax - originProj);
    return ResolvedCylinderFold(
      foldOriginX: originX,
      foldOriginY: originY,
      dirX: dirX,
      dirY: dirY,
      radius: radius,
      maxCurlS: isActive ? maxCurlS : 0.0,
      isActive: isActive,
      landingBlend: isActive ? landingBlend : 0.0,
    );
  }

  /// Derives a subtly warmed/shaded verso sheet color from [front].
  static ui.Color defaultBackSheetColor(ui.Color front) {
    return ui.Color.from(
      alpha: front.a,
      red: (front.r * 0.96).clamp(0.0, 1.0),
      green: (front.g * 0.95).clamp(0.0, 1.0),
      blue: (front.b * 0.93).clamp(0.0, 1.0),
    );
  }

  /// Derives a subtle contrasting sheet border color from [sheet].
  static ui.Color defaultBorderColor(ui.Color sheet) {
    final luma = 0.2126 * sheet.r + 0.7152 * sheet.g + 0.0722 * sheet.b;
    if (luma > 0.5) {
      return ui.Color.from(
        alpha: 0.45,
        red: (sheet.r * 0.72).clamp(0.0, 1.0),
        green: (sheet.g * 0.70).clamp(0.0, 1.0),
        blue: (sheet.b * 0.66).clamp(0.0, 1.0),
      );
    }
    return ui.Color.from(
      alpha: 0.55,
      red: (sheet.r + (1.0 - sheet.r) * 0.35).clamp(0.0, 1.0),
      green: (sheet.g + (1.0 - sheet.g) * 0.35).clamp(0.0, 1.0),
      blue: (sheet.b + (1.0 - sheet.b) * 0.40).clamp(0.0, 1.0),
    );
  }

  /// Computes perspective camera distance for [deformer] over [sheetRect].
  static double cameraDistance(SlugDeformer deformer, ui.Rect sheetRect) {
    return switch (deformer) {
      SlugFlatDeformer() || SlugPlanar3DDeformer() => 1800.0,
      SlugCylinderFoldDeformer(:final radius) => math.max(1800.0, radius * 8.0),
      SlugCurvedSurfaceDeformer(
        :final radius,
        :final arcRadians,
        :final verticalCurvature,
        :final depthOffset,
      ) =>
        _curvedPanelCamDist(
          radius: radius,
          arcRadians: arcRadians,
          verticalCurvature: verticalCurvature,
          depthOffset: depthOffset,
          sheetRect: sheetRect,
        ),
      SlugWaveRibbonDeformer(:final amplitude) => math.max(
        1400.0,
        amplitude.abs() * waveZMultiplier + 300.0,
      ),
    };
  }

  static double _curvedPanelCamDist({
    required double radius,
    required double arcRadians,
    required double verticalCurvature,
    required double depthOffset,
    required ui.Rect sheetRect,
  }) {
    final absArcX = arcRadians.abs();
    final maxZx = absArcX > 1e-4
        ? (math.max(sheetRect.width, 1.0) / absArcX) *
              (1.0 - math.cos(absArcX * 0.5))
        : 0.0;
    final arcY = (verticalCurvature * 2.5).clamp(-math.pi, math.pi);
    final absArcY = arcY.abs();
    final maxZy = absArcY > 1e-4
        ? (math.max(sheetRect.height, 1.0) / absArcY) *
              (1.0 - math.cos(absArcY * 0.5))
        : 0.0;
    final maxZ = depthOffset + maxZx + maxZy;
    return math.max(radius * 2.8, math.max(maxZ + 260.0, 500.0));
  }

  /// Packs `VertUniforms` in little-endian float32.
  static void packVertUniforms({
    required ByteData data,
    required VertUniformOffsets offsets,
    required ui.Size logicalSize,
    required int physWidth,
    required int physHeight,
    required SlugDeformer deformer,
    ui.Rect? sheetRect,
    ResolvedCylinderFold? cylinderFold,
    int motionBaseCluster = 0,
    int motionClusterCount = 0,
    SlugCamera camera = const .identity(),
  }) {
    final rect = sheetRect ?? (ui.Offset.zero & logicalSize);
    final matrix = switch (deformer) {
      SlugPlanar3DDeformer(:final transform) => transform,
      _ => _identityMatrix,
    };
    final storage = matrix.storage;
    final matOff = offsets.planarTransform;
    for (var i = 0; i < 16; i++) {
      data.setFloat32(matOff + i * 4, storage[i], Endian.little);
    }

    _writeVec4(
      data,
      offsets.viewportAndFb,
      logicalSize.width,
      logicalSize.height,
      physWidth.toDouble(),
      physHeight.toDouble(),
    );
    _writeVec4(
      data,
      offsets.deformerHeader,
      deformerKind(deformer),
      specularIntensity(deformer),
      waveZMultiplier,
      0.0,
    );

    switch (deformer) {
      case final SlugCylinderFoldDeformer cyl:
        final fold = cylinderFold ?? resolveCylinderFold(cyl, rect);
        _writeVec4(
          data,
          offsets.deformerParams,
          fold.radius,
          fold.isActive ? 1.0 : 0.0,
          fold.maxCurlS,
          0.0,
        );
        _writeVec4(
          data,
          offsets.deformerExtra,
          fold.foldOriginX,
          fold.foldOriginY,
          fold.dirX,
          fold.dirY,
        );
      case SlugCurvedSurfaceDeformer(
        :final radius,
        :final arcRadians,
        :final verticalCurvature,
        :final depthOffset,
      ):
        _writeVec4(
          data,
          offsets.deformerParams,
          radius,
          arcRadians,
          verticalCurvature,
          depthOffset,
        );
        _writeVec4(data, offsets.deformerExtra, 0.0, 0.0, 0.0, 0.0);
      case SlugWaveRibbonDeformer(
        :final amplitude,
        :final wavelength,
        :final phase,
        :final angleRadians,
      ):
        _writeVec4(
          data,
          offsets.deformerParams,
          amplitude,
          wavelength,
          phase,
          angleRadians,
        );
        _writeVec4(data, offsets.deformerExtra, 0.0, 0.0, 0.0, 0.0);
      case SlugFlatDeformer() || SlugPlanar3DDeformer():
        _writeVec4(data, offsets.deformerParams, 0.0, 0.0, 0.0, 0.0);
        _writeVec4(data, offsets.deformerExtra, 0.0, 0.0, 0.0, 0.0);
    }

    _writeVec4(
      data,
      offsets.sheetRect,
      rect.left,
      rect.top,
      rect.width,
      rect.height,
    );
    _writeVec4(
      data,
      offsets.motionHeader,
      motionBaseCluster.toDouble(),
      motionClusterCount.toDouble(),
      0.0,
      cameraDistance(deformer, rect),
    );
    final camCenter = camera.resolveCenter(logicalSize);
    _writeVec4(
      data,
      offsets.camera,
      camCenter.dx,
      camCenter.dy,
      camera.zoom,
      0.0,
    );
  }

  /// Packs `SlugFragUniforms` in little-endian float32.
  static void packSlugFragUniforms({
    required ByteData data,
    required SlugFragUniformOffsets offsets,
    required SlugDeformer deformer,
    required SlugTuning tuning,
    ResolvedCylinderFold? curlShadow,
    double curlActive = 0.0,
    double layerMode = 0.0,
    double spineX = 0.0,
    double invSpineBand = 0.0,
    double gutterStrength = 0.0,
    double landingBlend = 0.0,
  }) {
    final shadow = curlShadow ?? ResolvedCylinderFold.inactive;
    _writeVec4(
      data,
      offsets.renderParams,
      tuning.opticalStemBoost ? 1.0 : 0.0,
      specularIntensity(deformer),
      tuning.debugOverlay.index.toDouble(),
      shadingStrength(deformer),
    );
    _writeVec4(
      data,
      offsets.curlGeom,
      shadow.foldOriginX,
      shadow.foldOriginY,
      shadow.dirX,
      shadow.dirY,
    );
    _writeVec4(
      data,
      offsets.curlParams,
      shadow.radius,
      curlActive,
      layerMode,
      shadow.maxCurlS,
    );
    _writeVec4(
      data,
      offsets.spreadParams,
      spineX,
      invSpineBand,
      gutterStrength,
      landingBlend,
    );
  }

  /// Packs `SpriteFragUniforms` in little-endian float32.
  static void packSpriteFragUniforms({
    required ByteData data,
    required SpriteFragUniformOffsets offsets,
    required SlugDeformer deformer,
    required SlugTuning tuning,
    ResolvedCylinderFold? curlShadow,
    double curlActive = 0.0,
    double layerMode = 0.0,
    double spineX = 0.0,
    double invSpineBand = 0.0,
    double gutterStrength = 0.0,
    double landingBlend = 0.0,
  }) {
    final shadow = curlShadow ?? ResolvedCylinderFold.inactive;
    _writeVec4(
      data,
      offsets.spriteParams,
      specularIntensity(deformer),
      shadingStrength(deformer),
      tuning.debugOverlay.index.toDouble(),
      0.0,
    );
    _writeVec4(
      data,
      offsets.curlGeom,
      shadow.foldOriginX,
      shadow.foldOriginY,
      shadow.dirX,
      shadow.dirY,
    );
    _writeVec4(
      data,
      offsets.curlParams,
      shadow.radius,
      curlActive,
      layerMode,
      shadow.maxCurlS,
    );
    _writeVec4(
      data,
      offsets.spreadParams,
      spineX,
      invSpineBand,
      gutterStrength,
      landingBlend,
    );
  }

  /// Packs `DecorFragUniforms` in little-endian float32.
  static void packDecorFragUniforms({
    required ByteData data,
    required DecorFragUniformOffsets offsets,
    required SlugDeformer deformer,
    required SlugTuning tuning,
    ResolvedCylinderFold? curlShadow,
    double curlActive = 0.0,
    double layerMode = 0.0,
    double spineX = 0.0,
    double invSpineBand = 0.0,
    double gutterStrength = 0.0,
    double landingBlend = 0.0,
  }) {
    final shadow = curlShadow ?? ResolvedCylinderFold.inactive;
    _writeVec4(
      data,
      offsets.decorParams,
      specularIntensity(deformer),
      shadingStrength(deformer),
      tuning.debugOverlay.index.toDouble(),
      0.0,
    );
    _writeVec4(
      data,
      offsets.curlGeom,
      shadow.foldOriginX,
      shadow.foldOriginY,
      shadow.dirX,
      shadow.dirY,
    );
    _writeVec4(
      data,
      offsets.curlParams,
      shadow.radius,
      curlActive,
      layerMode,
      shadow.maxCurlS,
    );
    _writeVec4(
      data,
      offsets.spreadParams,
      spineX,
      invSpineBand,
      gutterStrength,
      landingBlend,
    );
  }

  /// Packs `SheetFragUniforms` in little-endian float32.
  static void packSheetFragUniforms({
    required ByteData data,
    required SheetFragUniformOffsets offsets,
    required SlugDeformer deformer,
    required ui.Color sheetColor,
    required ui.Rect sheetRect,
    required double cornerRadius,
    required double borderWidth,
    ui.Color? borderColor,
    ResolvedCylinderFold? curlShadow,
    double curlActive = 0.0,
    double layerMode = 0.0,
    double spineX = 0.0,
    double gutterStrength = 0.0,
    double landingBlend = 0.0,
    double paperGrainIntensity = 0.0,
  }) {
    final shadow = curlShadow ?? ResolvedCylinderFold.inactive;
    final resolvedBorder = borderWidth > 0.0
        ? (borderColor ?? defaultBorderColor(sheetColor))
        : const ui.Color(0x00000000);

    _writeVec4(
      data,
      offsets.sheetColor,
      sheetColor.r,
      sheetColor.g,
      sheetColor.b,
      sheetColor.a,
    );
    _writeVec4(
      data,
      offsets.borderColor,
      resolvedBorder.r,
      resolvedBorder.g,
      resolvedBorder.b,
      resolvedBorder.a,
    );
    _writeVec4(
      data,
      offsets.sheetRect,
      sheetRect.left,
      sheetRect.top,
      sheetRect.width,
      sheetRect.height,
    );
    _writeVec4(
      data,
      offsets.sheetStyle,
      cornerRadius,
      borderWidth,
      shadingStrength(deformer),
      specularIntensity(deformer),
    );
    _writeVec4(
      data,
      offsets.curlGeom,
      shadow.foldOriginX,
      shadow.foldOriginY,
      shadow.dirX,
      shadow.dirY,
    );
    _writeVec4(
      data,
      offsets.curlParams,
      shadow.radius,
      curlActive,
      layerMode,
      shadow.maxCurlS,
    );
    _writeVec4(
      data,
      offsets.spreadParams,
      spineX,
      gutterStrength,
      landingBlend,
      paperGrainIntensity,
    );
  }

  static void _writeVec4(
    ByteData data,
    int offset,
    double x,
    double y,
    double z,
    double w,
  ) {
    data.setFloat32(offset + 0, x, Endian.little);
    data.setFloat32(offset + 4, y, Endian.little);
    data.setFloat32(offset + 8, z, Endian.little);
    data.setFloat32(offset + 12, w, Endian.little);
  }
}
