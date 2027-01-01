import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'glyph_motion.dart';

/// Fixed width in texels of `u_motionTex` (`RGBA32F`), matching `idx & 1023`
/// and `idx >> 10` in `slug_text.vert` and `emoji_sprite.vert`.
const int kSlugMotionTexWidth = 1024;

/// Texels per cluster in `u_motionTex`:
/// - texel 0: `(tx, ty, scale, rotationRadians)`
/// - texel 1: `(tintR_or_neg1, tintG, tintB, effectiveAlpha)`
const int kSlugMotionTexelsPerCluster = 2;

/// Compact per-frame `RGBA32F` cluster transform table backing `u_motionTex`.
///
/// Packs all active sub-pass [SlugGlyphMotionModifier] transforms sequentially
/// before opening the GPU render pass so 60–120 FPS kinetic typography never
/// rebuilds cached `SlugBuiltMesh` vertex buffers and never reallocates textures
/// at steady state.
final class SlugMotionTable {
  /// Creates a reusable motion table with 1 initial row (`512` clusters).
  SlugMotionTable() : _texels = Float32List(kSlugMotionTexWidth * 4);

  Float32List _texels;
  int _capacityHeight = 1;
  int _totalClusters = 0;

  /// Fixed texture width (`1024`).
  int get width => kSlugMotionTexWidth;

  /// Allocated backing buffer height in rows (`>= 1`).
  int get capacityHeight => _capacityHeight;

  /// Number of active rows needed for the current frame (`>= 1`).
  int get activeHeight => math.max(
    1,
    (_totalClusters * kSlugMotionTexelsPerCluster + kSlugMotionTexWidth - 1) ~/
        kSlugMotionTexWidth,
  );

  /// Total clusters packed for the current frame (`0` when all layers are
  /// `.none()`).
  int get totalClusters => _totalClusters;

  /// Whether any sub-pass packed active per-cluster motion this frame.
  bool get isActive => _totalClusters > 0;

  /// Backing `RGBA32F` float buffer (`width * capacityHeight * 4` floats).
  Float32List get data => _texels;

  /// Resets the frame cursor to `0` without discarding the backing allocation.
  void reset() {
    _totalClusters = 0;
  }

  /// Appends [motion] transforms for a sub-pass with [layoutClusterCount]
  /// clusters and returns the `(baseCluster, clusterCount)` slice for
  /// `VertUniforms.u_motionHeader`.
  ({int baseCluster, int clusterCount}) append({
    required SlugGlyphMotionModifier motion,
    required int layoutClusterCount,
  }) {
    if (layoutClusterCount <= 0) {
      return (baseCluster: 0, clusterCount: 0);
    }

    switch (motion) {
      case SlugStaticGlyphMotion():
        return (baseCluster: 0, clusterCount: 0);

      case SlugClusterTransformMotion(:final transforms):
        final count = math.min(transforms.length, layoutClusterCount);
        if (count <= 0) {
          return (baseCluster: 0, clusterCount: 0);
        }
        final base = _totalClusters;
        _ensureClusterCapacity(base + count);
        for (var i = 0; i < count; i++) {
          final t = transforms[i];
          _writeCluster(
            base + i,
            tx: t.translation.dx,
            ty: t.translation.dy,
            scale: t.scale,
            rotationRadians: t.rotationRadians,
            opacity: t.opacity,
            tintOverride: t.tintOverride,
          );
        }
        _totalClusters = base + count;
        return (baseCluster: base, clusterCount: count);

      case final SlugCascadeGlyphMotion cascade:
        final base = _totalClusters;
        _ensureClusterCapacity(base + layoutClusterCount);
        final totalStagger = (layoutClusterCount - 1) * cascade.stagger;
        final window = math.max(1.0 - totalStagger, 0.30);
        final totalSpan = window + totalStagger;
        final cursor = cascade.progress * totalSpan;
        final entryX = cascade.entryOffset.dx;
        final entryY = cascade.entryOffset.dy;
        final startScale = cascade.startScale;

        for (var i = 0; i < layoutClusterCount; i++) {
          final rawT = ((cursor - i * cascade.stagger) / window).clamp(
            0.0,
            1.0,
          );
          final inv = 1.0 - rawT;
          final eased = 1.0 - inv * inv * inv;
          _writeCluster(
            base + i,
            tx: entryX * (1.0 - eased),
            ty: entryY * (1.0 - eased),
            scale: startScale + (1.0 - startScale) * eased,
            rotationRadians: 0.0,
            opacity: eased,
            tintOverride: null,
          );
        }
        _totalClusters = base + layoutClusterCount;
        return (baseCluster: base, clusterCount: layoutClusterCount);
    }
  }

  /// Pure-Dart evaluation of [motion] at [clusterIndex] out of [clusterCount]
  /// clusters, matching the GPU packed texels identically.
  static SlugClusterTransform evaluateCluster({
    required SlugGlyphMotionModifier motion,
    required int clusterIndex,
    required int clusterCount,
  }) {
    if (clusterIndex < 0 || clusterIndex >= clusterCount) {
      return SlugClusterTransform.identity;
    }
    return switch (motion) {
      SlugStaticGlyphMotion() => SlugClusterTransform.identity,
      SlugClusterTransformMotion(:final transforms) =>
        clusterIndex < transforms.length
            ? transforms[clusterIndex]
            : SlugClusterTransform.identity,
      final SlugCascadeGlyphMotion cascade => _evaluateCascadeCluster(
        cascade,
        clusterIndex,
        clusterCount,
      ),
    };
  }

  static SlugClusterTransform _evaluateCascadeCluster(
    SlugCascadeGlyphMotion cascade,
    int clusterIndex,
    int clusterCount,
  ) {
    final totalStagger = (clusterCount - 1) * cascade.stagger;
    final window = math.max(1.0 - totalStagger, 0.30);
    final totalSpan = window + totalStagger;
    final cursor = cascade.progress * totalSpan;
    final rawT = ((cursor - clusterIndex * cascade.stagger) / window).clamp(
      0.0,
      1.0,
    );
    final inv = 1.0 - rawT;
    final eased = 1.0 - inv * inv * inv;
    return SlugClusterTransform(
      translation: ui.Offset(
        cascade.entryOffset.dx * (1.0 - eased),
        cascade.entryOffset.dy * (1.0 - eased),
      ),
      scale: cascade.startScale + (1.0 - cascade.startScale) * eased,
      rotationRadians: 0.0,
      opacity: eased,
    );
  }

  void _ensureClusterCapacity(int requiredClusters) {
    final neededTexels = requiredClusters * kSlugMotionTexelsPerCluster;
    final neededRows = math.max(
      1,
      (neededTexels + kSlugMotionTexWidth - 1) ~/ kSlugMotionTexWidth,
    );
    if (neededRows <= _capacityHeight) {
      return;
    }
    var nextRows = _capacityHeight;
    while (nextRows < neededRows) {
      nextRows *= 2;
    }
    final grown = Float32List(kSlugMotionTexWidth * nextRows * 4);
    grown.setRange(0, _texels.length, _texels);
    _texels = grown;
    _capacityHeight = nextRows;
  }

  void _writeCluster(
    int clusterSlot, {
    required double tx,
    required double ty,
    required double scale,
    required double rotationRadians,
    required double opacity,
    required ui.Color? tintOverride,
  }) {
    final baseFloat = clusterSlot * kSlugMotionTexelsPerCluster * 4;
    _texels[baseFloat + 0] = tx;
    _texels[baseFloat + 1] = ty;
    _texels[baseFloat + 2] = math.max(scale, 0.0);
    _texels[baseFloat + 3] = rotationRadians;

    final clampedOp = opacity.clamp(0.0, 1.0);
    if (tintOverride != null) {
      _texels[baseFloat + 4] = tintOverride.r.clamp(0.0, 1.0);
      _texels[baseFloat + 5] = tintOverride.g.clamp(0.0, 1.0);
      _texels[baseFloat + 6] = tintOverride.b.clamp(0.0, 1.0);
      _texels[baseFloat + 7] = (tintOverride.a * clampedOp).clamp(0.0, 1.0);
    } else {
      _texels[baseFloat + 4] = -1.0;
      _texels[baseFloat + 5] = 1.0;
      _texels[baseFloat + 6] = 1.0;
      _texels[baseFloat + 7] = clampedOp;
    }
  }
}
