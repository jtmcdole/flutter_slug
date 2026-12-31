import 'package:meta/meta.dart';

/// Controls when `flutter_slug` evaluates live vector curves vs retained GPU
/// textures.
enum SlugRenderPolicy {
  /// Promotes resting flat runs to a retained GPU surface and switches back to
  /// live vector evaluation under zoom or deformation.
  autoRetained,

  /// Always evaluates Slug curves per screen pixel every frame.
  alwaysLiveVector,

  /// Favors retained GPU surfaces aggressively for dense static UI text.
  aggressiveCache,
}

/// Optional GPU diagnostic visualization mode.
enum SlugDebugOverlayMode {
  /// Normal text rendering with no overlay.
  none,

  /// Renders glyph quad/strip wireframe edges over output.
  wireframe,

  /// Color-codes pixels by Slug band curve-evaluation count.
  bandHeatmap,

  /// Highlights multi-layer overdraw and stencil mask regions.
  overdraw,

  /// Tints regions by live-vector vs retained-cache render path.
  cacheStatus,
}

/// Strongly-typed rendering, caching, and diagnostic configuration.
@immutable
final class SlugTuning {
  /// Creates a tuning configuration.
  const SlugTuning({
    this.renderPolicy = .autoRetained,
    this.bandCount = 16,
    this.colorRingSlots = 4,
    this.maxCachedMeshes = 24,
    this.opticalStemBoost = true,
    this.debugOverlay = .none,
  }) : assert(bandCount >= 1 && bandCount <= 64, 'bandCount must be in 1..64.'),
       assert(
         colorRingSlots >= 1 && colorRingSlots <= 8,
         'colorRingSlots must be in 1..8.',
       ),
       assert(maxCachedMeshes >= 1, 'maxCachedMeshes must be positive.');

  /// Balanced default that caches static flat text and switches to live vector
  /// curves under zoom or deformation.
  static const SlugTuning autoRetained = SlugTuning(
    renderPolicy: .autoRetained,
  );

  /// Always evaluates live GPU Bezier curves with zero retained rasterization.
  static const SlugTuning alwaysLiveVector = SlugTuning(
    renderPolicy: .alwaysLiveVector,
  );

  /// Aggressively retains static text surfaces to minimize fragment ALU on
  /// dense static screens.
  static const SlugTuning aggressiveCache = SlugTuning(
    renderPolicy: .aggressiveCache,
  );

  /// Live vector vs retained surface caching policy.
  final SlugRenderPolicy renderPolicy;

  /// Horizontal and vertical Slug band count per glyph (`1..64`, default `16`).
  final int bandCount;

  /// Bounded round-robin native color render-target ring size (default `4`).
  final int colorRingSlots;

  /// LRU ceiling for uploaded GPU page/block meshes (default `24`).
  final int maxCachedMeshes;

  /// Whether subtle optical stem contrast enhancement is active in the shader.
  final bool opticalStemBoost;

  /// Active GPU diagnostic overlay mode.
  final SlugDebugOverlayMode debugOverlay;

  /// Returns a copy with any provided fields replaced.
  SlugTuning copyWith({
    SlugRenderPolicy? renderPolicy,
    int? bandCount,
    int? colorRingSlots,
    int? maxCachedMeshes,
    bool? opticalStemBoost,
    SlugDebugOverlayMode? debugOverlay,
  }) {
    return SlugTuning(
      renderPolicy: renderPolicy ?? this.renderPolicy,
      bandCount: bandCount ?? this.bandCount,
      colorRingSlots: colorRingSlots ?? this.colorRingSlots,
      maxCachedMeshes: maxCachedMeshes ?? this.maxCachedMeshes,
      opticalStemBoost: opticalStemBoost ?? this.opticalStemBoost,
      debugOverlay: debugOverlay ?? this.debugOverlay,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugTuning &&
            other.renderPolicy == renderPolicy &&
            other.bandCount == bandCount &&
            other.colorRingSlots == colorRingSlots &&
            other.maxCachedMeshes == maxCachedMeshes &&
            other.opticalStemBoost == opticalStemBoost &&
            other.debugOverlay == debugOverlay);
  }

  @override
  int get hashCode => Object.hash(
    renderPolicy,
    bandCount,
    colorRingSlots,
    maxCachedMeshes,
    opticalStemBoost,
    debugOverlay,
  );

  @override
  String toString() =>
      'SlugTuning(renderPolicy: $renderPolicy, bandCount: $bandCount, '
      'colorRingSlots: $colorRingSlots, maxCachedMeshes: $maxCachedMeshes, '
      'opticalStemBoost: $opticalStemBoost, debugOverlay: $debugOverlay)';
}
