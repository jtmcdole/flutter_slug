/// @docImport 'deformer.dart';
library;

import 'dart:ui' show Color, Offset;

import 'package:meta/meta.dart';

/// Per-cluster local transform applied before surface deformation.
@immutable
final class SlugClusterTransform {
  /// Creates a per-cluster glyph transform.
  const SlugClusterTransform({
    this.translation = Offset.zero,
    this.scale = 1.0,
    this.rotationRadians = 0.0,
    this.opacity = 1.0,
    this.tintOverride,
  }) : assert(
         scale >= 0.0 && scale != double.infinity,
         'scale must be finite and non-negative.',
       ),
       assert(
         rotationRadians == rotationRadians &&
             rotationRadians != double.infinity &&
             rotationRadians != double.negativeInfinity,
         'rotationRadians must be finite.',
       ),
       assert(
         opacity >= 0.0 && opacity <= 1.0,
         'opacity must be finite and within 0.0..1.0.',
       );

  /// Neutral identity transform that leaves a glyph cluster unchanged.
  static const SlugClusterTransform identity = SlugClusterTransform();

  /// Local XY offset in logical pixels before surface deformation.
  final Offset translation;

  /// Uniform scale around the cluster's local pivot.
  final double scale;

  /// Local rotation in radians around the cluster's pivot.
  final double rotationRadians;

  /// Opacity multiplier in `0.0..1.0`.
  final double opacity;

  /// Optional ink color override for highlighting a word or grapheme cluster.
  final Color? tintOverride;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugClusterTransform &&
            other.translation == translation &&
            other.scale == scale &&
            other.rotationRadians == rotationRadians &&
            other.opacity == opacity &&
            other.tintOverride == tintOverride);
  }

  @override
  int get hashCode =>
      Object.hash(translation, scale, rotationRadians, opacity, tintOverride);

  @override
  String toString() =>
      'SlugClusterTransform(translation: $translation, scale: $scale, '
      'rotationRadians: $rotationRadians, opacity: $opacity, '
      'tintOverride: $tintOverride)';
}

/// Orthogonal per-cluster/grapheme glyph motion modifier.
///
/// Composes cleanly on top of any [SlugDeformer] by transforming local cluster
/// coordinates prior to evaluating surface deformation in the vertex shader.
@immutable
sealed class SlugGlyphMotionModifier {
  const SlugGlyphMotionModifier();

  /// Disables per-cluster motion with zero buffer overhead.
  const factory SlugGlyphMotionModifier.none() = SlugStaticGlyphMotion;

  /// Applies an explicit per-cluster transform table (for word pops,
  /// karaoke highlights, or cursor-driven emphasis).
  factory SlugGlyphMotionModifier.clusters(
    List<SlugClusterTransform> transforms,
  ) = SlugClusterTransformMotion;

  /// Applies a deterministic staggered reveal cascade across clusters.
  const factory SlugGlyphMotionModifier.cascade({
    required double progress,
    double stagger,
    Offset entryOffset,
    double startScale,
  }) = SlugCascadeGlyphMotion;
}

/// Identity motion modifier that applies no per-cluster transform.
@immutable
final class SlugStaticGlyphMotion extends SlugGlyphMotionModifier {
  /// Creates a no-op motion modifier.
  const SlugStaticGlyphMotion();

  @override
  bool operator ==(Object other) => other is SlugStaticGlyphMotion;

  @override
  int get hashCode => (SlugStaticGlyphMotion).hashCode;

  @override
  String toString() => 'SlugStaticGlyphMotion()';
}

/// Explicit per-cluster transform buffer for arbitrary kinetic text motion.
@immutable
final class SlugClusterTransformMotion extends SlugGlyphMotionModifier {
  /// Creates a motion modifier from a defensive unmodifiable copy of
  /// [transforms].
  SlugClusterTransformMotion(List<SlugClusterTransform> transforms)
    : transforms = List<SlugClusterTransform>.unmodifiable(transforms);

  /// Ordered cluster transforms indexed by grapheme/cluster position.
  final List<SlugClusterTransform> transforms;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SlugClusterTransformMotion ||
        other.transforms.length != transforms.length) {
      return false;
    }
    for (var i = 0; i < transforms.length; i++) {
      if (other.transforms[i] != transforms[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(transforms);

  @override
  String toString() =>
      'SlugClusterTransformMotion(count: ${transforms.length})';
}

/// Staggered per-cluster reveal cascade modifier.
@immutable
final class SlugCascadeGlyphMotion extends SlugGlyphMotionModifier {
  /// Creates a cascade reveal modifier driven by [progress] in `0.0..1.0`.
  const SlugCascadeGlyphMotion({
    required this.progress,
    this.stagger = 0.06,
    this.entryOffset = const Offset(0, 12),
    this.startScale = 0.92,
  }) : assert(
         progress >= 0.0 && progress <= 1.0,
         'progress must be finite and within 0.0..1.0.',
       ),
       assert(
         stagger >= 0.0 && stagger <= 1.0,
         'stagger must be finite and within 0.0..1.0.',
       ),
       assert(
         startScale >= 0.0 && startScale != double.infinity,
         'startScale must be finite and non-negative.',
       );

  /// Normalized cascade completion in `0.0..1.0`.
  final double progress;

  /// Normalized delay between consecutive clusters in `0.0..1.0`.
  final double stagger;

  /// Initial offset in logical pixels at the start of each cluster's reveal.
  final Offset entryOffset;

  /// Initial uniform scale at the start of each cluster's reveal.
  final double startScale;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugCascadeGlyphMotion &&
            other.progress == progress &&
            other.stagger == stagger &&
            other.entryOffset == entryOffset &&
            other.startScale == startScale);
  }

  @override
  int get hashCode => Object.hash(progress, stagger, entryOffset, startScale);

  @override
  String toString() =>
      'SlugCascadeGlyphMotion(progress: $progress, stagger: $stagger, '
      'entryOffset: $entryOffset, startScale: $startScale)';
}
