import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:meta/meta.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

/// Glyph quad subdivision level required by a [SlugDeformer] in vertex shaders.
enum SlugMeshLod {
  /// Planar `1x1` quad (4 vertices, 2 triangles per glyph).
  lod0Quad1x1(columns: 1, rows: 1),

  /// Single-axis bent `4x1` strip (10 vertices, 8 triangles per glyph).
  lod1Strip4x1(columns: 4, rows: 1),

  /// Dual-axis curved `4x2` grid (15 vertices, 16 triangles per glyph).
  lod1Grid4x2(columns: 4, rows: 2);

  const SlugMeshLod({required this.columns, required this.rows});

  /// Horizontal subdivision segments per glyph quad.
  final int columns;

  /// Vertical subdivision segments per glyph quad.
  final int rows;

  /// Total vertices emitted per glyph at this level of detail.
  int get vertexCount => (columns + 1) * (rows + 1);

  /// Total triangles emitted per glyph at this level of detail.
  int get triangleCount => columns * rows * 2;
}

/// Sealed family of geometric surface deformers for GPU vector typography.
///
/// Each subtype maps to a closed-form `(worldPos, normal, jacobian)` evaluation
/// in GLSL so outward pixel dilation and anisotropic anti-aliasing stay exact
/// under arbitrary 3D foreshortening.
@immutable
sealed class SlugDeformer {
  const SlugDeformer();

  /// Creates an identity planar 2D surface deformer (`LOD0`).
  const factory SlugDeformer.flat() = SlugFlatDeformer;

  /// Creates a 3D perspective-transformed planar surface deformer (`LOD0`).
  factory SlugDeformer.planar3D({
    required Matrix4 transform,
    double specularIntensity,
  }) = SlugPlanar3DDeformer;

  /// Creates a cylindrical fold surface deformer (`LOD1` `4x1` strip).
  const factory SlugDeformer.cylinderFold({
    required double progress,
    double radius,
    double angleRadians,
    Offset? foldOrigin,
    bool doubleSided,
    bool reverseDirection,
    bool spineAnchored,
  }) = SlugCylinderFoldDeformer;

  /// Convenience cylindrical fold preset tuned for book page turns.
  factory SlugDeformer.pageTurn({
    required double progress,
    double radius,
    double tiltDegrees,
    bool reverseDirection,
    bool spineAnchored,
  }) = SlugCylinderFoldDeformer.pageTurn;

  /// Convenience cylindrical fold preset tuned for diagonal sticker peels.
  factory SlugDeformer.stickerPeel({
    required double progress,
    double radius,
    double peelAngleDegrees,
  }) = SlugCylinderFoldDeformer.stickerPeel;

  /// Convenience cylindrical fold preset tuned for scroll unrolling.
  factory SlugDeformer.scrollUnroll({
    required double progress,
    double radius,
    bool vertical,
  }) = SlugCylinderFoldDeformer.scrollUnroll;

  /// Creates a curved cylindrical/spherical panel deformer (`LOD1` `4x1` strip)
  /// for XR/VR HUDs and carousels.
  const factory SlugDeformer.curvedPanel({
    required double radius,
    double arcRadians,
    double verticalCurvature,
    double depthOffset,
  }) = SlugCurvedSurfaceDeformer;

  /// Creates a traveling sinusoidal wave ribbon deformer (`LOD1` `4x2` grid).
  const factory SlugDeformer.wave({
    required double amplitude,
    required double wavelength,
    double phase,
    double angleRadians,
  }) = SlugWaveRibbonDeformer;

  /// Minimum glyph mesh subdivision level required to represent this surface.
  SlugMeshLod get meshLod;
}

/// Identity 2D planar deformer emitting minimal `1x1` glyph quads (`LOD0`).
@immutable
final class SlugFlatDeformer extends SlugDeformer {
  /// Creates a flat 2D surface deformer.
  const SlugFlatDeformer();

  @override
  SlugMeshLod get meshLod => .lod0Quad1x1;

  @override
  bool operator ==(Object other) => other is SlugFlatDeformer;

  @override
  int get hashCode => (SlugFlatDeformer).hashCode;

  @override
  String toString() => 'SlugFlatDeformer()';
}

/// Planar 3D surface deformer driven by a 4x4 projective transform (`LOD0`).
///
/// Suitable for 3D perspective cards, flips, and tabletop boards.
@immutable
final class SlugPlanar3DDeformer extends SlugDeformer {
  /// Creates a planar 3D deformer by defensively cloning [transform].
  ///
  /// Throws an [ArgumentError] if [specularIntensity] is outside `0.0..1.0` or
  /// if any entry of [transform] is non-finite.
  SlugPlanar3DDeformer({
    required Matrix4 transform,
    this.specularIntensity = 0.0,
  }) : _transform = Matrix4.copy(transform) {
    if (!specularIntensity.isFinite ||
        specularIntensity < 0.0 ||
        specularIntensity > 1.0) {
      throw ArgumentError.value(
        specularIntensity,
        'specularIntensity',
        'Must be finite and within 0.0..1.0.',
      );
    }
    final storage = _transform.storage;
    for (var i = 0; i < storage.length; i++) {
      if (!storage[i].isFinite) {
        throw ArgumentError.value(
          transform,
          'transform',
          'All Matrix4 entries must be finite.',
        );
      }
    }
  }

  final Matrix4 _transform;

  /// Returns a defensive copy of the 4x4 projective surface transform.
  Matrix4 get transform => Matrix4.copy(_transform);

  /// Subtle surface specular highlight intensity in `0.0..1.0`.
  final double specularIntensity;

  @override
  SlugMeshLod get meshLod => .lod0Quad1x1;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SlugPlanar3DDeformer ||
        other.specularIntensity != specularIntensity) {
      return false;
    }
    final a = _transform.storage;
    final b = other._transform.storage;
    for (var i = 0; i < 16; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(specularIntensity, Object.hashAll(_transform.storage));

  @override
  String toString() =>
      'SlugPlanar3DDeformer(specularIntensity: $specularIntensity)';
}

/// Cylindrical fold surface deformer (`LOD1` `4x1` strip).
///
/// Wraps a flat sheet smoothly around a rolling cylinder of [radius] along an
/// axis tilted by [angleRadians].
@immutable
final class SlugCylinderFoldDeformer extends SlugDeformer {
  /// Creates a general cylindrical fold deformer.
  const SlugCylinderFoldDeformer({
    required this.progress,
    this.radius = 56.0,
    this.angleRadians = 0.20943951023931953,
    this.foldOrigin,
    this.doubleSided = true,
    this.reverseDirection = false,
    this.spineAnchored = false,
  }) : assert(
         progress >= 0.0 && progress <= 1.0,
         'progress must be finite and within 0.0..1.0.',
       ),
       assert(
         radius > 0.0 && radius != double.infinity,
         'radius must be finite and positive.',
       ),
       assert(
         angleRadians == angleRadians &&
             angleRadians != double.infinity &&
             angleRadians != double.negativeInfinity,
         'angleRadians must be finite.',
       );

  /// Convenience preset tuned for book page turns.
  ///
  /// Set [spineAnchored] to `true` for 2-up open-book spreads so the fold
  /// hinges cleanly along the center spine and tapers angle, cylinder radius,
  /// and verso shading to flat rest at `progress == 1.0`.
  factory SlugCylinderFoldDeformer.pageTurn({
    required double progress,
    double radius = 56.0,
    double tiltDegrees = 12.0,
    bool reverseDirection = false,
    bool spineAnchored = false,
  }) {
    _validateFiniteRange(progress, 0.0, 1.0, 'progress');
    _validatePositive(radius, 'radius');
    _validateFinite(tiltDegrees, 'tiltDegrees');
    return SlugCylinderFoldDeformer(
      progress: progress,
      radius: radius,
      angleRadians: tiltDegrees * (math.pi / 180.0),
      doubleSided: true,
      reverseDirection: reverseDirection,
      spineAnchored: spineAnchored,
    );
  }

  /// Convenience preset tuned for single-sided diagonal sticker peels.
  factory SlugCylinderFoldDeformer.stickerPeel({
    required double progress,
    double radius = 28.0,
    double peelAngleDegrees = 35.0,
  }) {
    _validateFiniteRange(progress, 0.0, 1.0, 'progress');
    _validatePositive(radius, 'radius');
    _validateFinite(peelAngleDegrees, 'peelAngleDegrees');
    return SlugCylinderFoldDeformer(
      progress: progress,
      radius: radius,
      angleRadians: peelAngleDegrees * (math.pi / 180.0),
      doubleSided: false,
      reverseDirection: false,
    );
  }

  /// Convenience preset tuned for axis-aligned scroll unrolling.
  factory SlugCylinderFoldDeformer.scrollUnroll({
    required double progress,
    double radius = 40.0,
    bool vertical = true,
  }) {
    _validateFiniteRange(progress, 0.0, 1.0, 'progress');
    _validatePositive(radius, 'radius');
    return SlugCylinderFoldDeformer(
      progress: progress,
      radius: radius,
      angleRadians: vertical ? math.pi / 2.0 : 0.0,
      doubleSided: true,
      reverseDirection: false,
    );
  }

  /// Normalized fold progression in `0.0..1.0`.
  final double progress;

  /// Cylinder wrap radius in logical pixels.
  final double radius;

  /// Fold-axis tilt angle in radians.
  final double angleRadians;

  /// Optional explicit fold origin in local surface coordinates.
  final Offset? foldOrigin;

  /// Whether overturned back-side geometry renders a verso pass.
  final bool doubleSided;

  /// Whether fold travel reverses direction (left-to-right instead of
  /// right-to-left).
  final bool reverseDirection;

  /// Whether the fold hinges along the bound book spine (left edge for forward
  /// turns, right edge for reverse turns) and smoothly tapers angle, cylinder
  /// radius, and verso illumination as [progress] approaches `1.0` so landed
  /// 2-up spread pages settle flush with zero visual pop.
  final bool spineAnchored;

  @override
  SlugMeshLod get meshLod => .lod1Strip4x1;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugCylinderFoldDeformer &&
            other.progress == progress &&
            other.radius == radius &&
            other.angleRadians == angleRadians &&
            other.foldOrigin == foldOrigin &&
            other.doubleSided == doubleSided &&
            other.reverseDirection == reverseDirection &&
            other.spineAnchored == spineAnchored);
  }

  @override
  int get hashCode => Object.hash(
    progress,
    radius,
    angleRadians,
    foldOrigin,
    doubleSided,
    reverseDirection,
    spineAnchored,
  );

  @override
  String toString() =>
      'SlugCylinderFoldDeformer(progress: $progress, radius: $radius, '
      'angleRadians: $angleRadians, doubleSided: $doubleSided, '
      'reverseDirection: $reverseDirection, spineAnchored: $spineAnchored)';
}

/// Curved cylindrical or gently toroidal panel deformer (`LOD1` `4x1` strip)
/// for XR/VR HUDs and curved carousels.
@immutable
final class SlugCurvedSurfaceDeformer extends SlugDeformer {
  /// Creates a curved panel deformer with positive [radius] in logical pixels.
  const SlugCurvedSurfaceDeformer({
    required this.radius,
    this.arcRadians = math.pi / 3.0,
    this.verticalCurvature = 0.0,
    this.depthOffset = 0.0,
  }) : assert(
         radius > 0.0 && radius != double.infinity,
         'radius must be finite and positive.',
       ),
       assert(
         arcRadians >= -math.pi * 2.0 && arcRadians <= math.pi * 2.0,
         'arcRadians must be finite and within -2pi..2pi.',
       ),
       assert(
         verticalCurvature == verticalCurvature &&
             verticalCurvature != double.infinity &&
             verticalCurvature != double.negativeInfinity,
         'verticalCurvature must be finite.',
       ),
       assert(
         depthOffset == depthOffset &&
             depthOffset != double.infinity &&
             depthOffset != double.negativeInfinity,
         'depthOffset must be finite.',
       );

  /// Horizontal curvature radius in logical pixels.
  final double radius;

  /// Total horizontal angular span across the panel in radians.
  ///
  /// Positive bends concave toward the viewer; negative bends convex away.
  final double arcRadians;

  /// Optional secondary vertical curvature factor (`0.0` is purely cylindrical).
  final double verticalCurvature;

  /// Z-depth offset applied to the surface center in logical pixels.
  final double depthOffset;

  @override
  SlugMeshLod get meshLod => .lod1Strip4x1;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugCurvedSurfaceDeformer &&
            other.radius == radius &&
            other.arcRadians == arcRadians &&
            other.verticalCurvature == verticalCurvature &&
            other.depthOffset == depthOffset);
  }

  @override
  int get hashCode =>
      Object.hash(radius, arcRadians, verticalCurvature, depthOffset);

  @override
  String toString() =>
      'SlugCurvedSurfaceDeformer(radius: $radius, arcRadians: $arcRadians, '
      'verticalCurvature: $verticalCurvature, depthOffset: $depthOffset)';
}

/// Traveling sinusoidal wave ribbon deformer (`LOD1` `4x2` grid).
@immutable
final class SlugWaveRibbonDeformer extends SlugDeformer {
  /// Creates a sinusoidal wave ribbon deformer.
  const SlugWaveRibbonDeformer({
    required this.amplitude,
    required this.wavelength,
    this.phase = 0.0,
    this.angleRadians = 0.0,
  }) : assert(
         amplitude == amplitude &&
             amplitude != double.infinity &&
             amplitude != double.negativeInfinity,
         'amplitude must be finite.',
       ),
       assert(
         wavelength > 0.0 && wavelength != double.infinity,
         'wavelength must be finite and positive.',
       ),
       assert(
         phase == phase &&
             phase != double.infinity &&
             phase != double.negativeInfinity,
         'phase must be finite.',
       ),
       assert(
         angleRadians == angleRadians &&
             angleRadians != double.infinity &&
             angleRadians != double.negativeInfinity,
         'angleRadians must be finite.',
       );

  /// Peak wave displacement amplitude in logical pixels.
  final double amplitude;

  /// Spatial wavelength in logical pixels.
  final double wavelength;

  /// Wave phase offset in radians.
  final double phase;

  /// Wave propagation direction angle in radians.
  final double angleRadians;

  @override
  SlugMeshLod get meshLod => .lod1Grid4x2;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugWaveRibbonDeformer &&
            other.amplitude == amplitude &&
            other.wavelength == wavelength &&
            other.phase == phase &&
            other.angleRadians == angleRadians);
  }

  @override
  int get hashCode => Object.hash(amplitude, wavelength, phase, angleRadians);

  @override
  String toString() =>
      'SlugWaveRibbonDeformer(amplitude: $amplitude, wavelength: $wavelength, '
      'phase: $phase, angleRadians: $angleRadians)';
}

void _validateFinite(double value, String name) {
  if (!value.isFinite) {
    throw ArgumentError.value(value, name, 'Must be finite.');
  }
}

void _validatePositive(double value, String name) {
  if (!value.isFinite || value <= 0.0) {
    throw ArgumentError.value(value, name, 'Must be finite and positive.');
  }
}

void _validateFiniteRange(double value, double min, double max, String name) {
  if (!value.isFinite || value < min || value > max) {
    throw ArgumentError.value(
      value,
      name,
      'Must be finite and within $min..$max.',
    );
  }
}
