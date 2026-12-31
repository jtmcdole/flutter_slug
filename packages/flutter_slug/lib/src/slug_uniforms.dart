import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:vector_math/vector_math_64.dart' show Matrix4;

import 'deformer.dart';
import 'tuning.dart';

/// Byte offsets of `VertUniforms` (`std140` layout = 112 bytes).
final class VertUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `VertUniforms`.
  const VertUniformOffsets({
    required this.totalSize,
    required this.planarTransform,
    required this.viewportAndFb,
    required this.deformerHeader,
    required this.deformerParams,
  });

  /// Canonical GLSL `std140` offsets used by WebGL2 and as reflection fallback.
  static const VertUniformOffsets std140 = VertUniformOffsets(
    totalSize: 112,
    planarTransform: 0,
    viewportAndFb: 64,
    deformerHeader: 80,
    deformerParams: 96,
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
}

/// Byte offsets of `SlugFragUniforms` (`std140` layout = 16 bytes).
final class SlugFragUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `SlugFragUniforms`.
  const SlugFragUniformOffsets({
    required this.totalSize,
    required this.renderParams,
  });

  /// Canonical GLSL `std140` offsets.
  static const SlugFragUniformOffsets std140 = SlugFragUniformOffsets(
    totalSize: 16,
    renderParams: 0,
  );

  /// Total byte size of `SlugFragUniforms`.
  final int totalSize;

  /// Byte offset of `vec4 u_renderParams`.
  final int renderParams;
}

/// Byte offsets of `SpriteFragUniforms` (`std140` layout = 16 bytes).
final class SpriteFragUniformOffsets {
  /// Creates reflected or `std140` byte offsets for `SpriteFragUniforms`.
  const SpriteFragUniformOffsets({
    required this.totalSize,
    required this.spriteParams,
  });

  /// Canonical GLSL `std140` offsets.
  static const SpriteFragUniformOffsets std140 = SpriteFragUniformOffsets(
    totalSize: 16,
    spriteParams: 0,
  );

  /// Total byte size of `SpriteFragUniforms`.
  final int totalSize;

  /// Byte offset of `vec4 u_spriteParams`.
  final int spriteParams;
}

/// Shared uniform packing and deformer reflection helpers for IO and Web.
abstract final class SlugUniformPacking {
  static final Matrix4 _identityMatrix = Matrix4.identity();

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
    _ => 0.0,
  };

  /// Packs `VertUniforms` in little-endian float32.
  static void packVertUniforms({
    required ByteData data,
    required VertUniformOffsets offsets,
    required ui.Size logicalSize,
    required int physWidth,
    required int physHeight,
    required SlugDeformer deformer,
  }) {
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
      0.0,
      0.0,
    );

    switch (deformer) {
      case SlugCylinderFoldDeformer(
        :final radius,
        :final angleRadians,
        :final progress,
      ):
        _writeVec4(
          data,
          offsets.deformerParams,
          radius,
          angleRadians,
          progress,
          0.0,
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
      case SlugFlatDeformer() || SlugPlanar3DDeformer():
        _writeVec4(data, offsets.deformerParams, 0.0, 0.0, 0.0, 0.0);
    }
  }

  /// Packs `SlugFragUniforms` in little-endian float32.
  static void packSlugFragUniforms({
    required ByteData data,
    required SlugFragUniformOffsets offsets,
    required SlugDeformer deformer,
    required SlugTuning tuning,
  }) {
    _writeVec4(
      data,
      offsets.renderParams,
      tuning.opticalStemBoost ? 1.0 : 0.0,
      specularIntensity(deformer),
      tuning.debugOverlay.index.toDouble(),
      0.0,
    );
  }

  /// Packs `SpriteFragUniforms` in little-endian float32.
  static void packSpriteFragUniforms({
    required ByteData data,
    required SpriteFragUniformOffsets offsets,
    required SlugDeformer deformer,
  }) {
    _writeVec4(
      data,
      offsets.spriteParams,
      specularIntensity(deformer),
      0.0,
      0.0,
      0.0,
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
