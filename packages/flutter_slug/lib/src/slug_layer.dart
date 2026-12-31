import 'dart:ui' as ui;

import 'package:meta/meta.dart';
import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'glyph_motion.dart';

/// A single surface layer composited in one GPU render pass by
/// [SlugEngine.renderLayers].
///
/// Layers are provided in natural back-to-front visual stacking order (`0` is
/// the bottom-most background layer; the last element is the topmost foreground
/// layer). Internally, `SlugEngine.renderLayers` encodes opaque sheet passes
/// **front-to-back** with hardware stencil masking so occluded background
/// pixels never execute `slug_text.frag`'s 16-band curve loops.
@immutable
final class SlugLayer {
  /// Creates a compositable GPU vector typography layer.
  const SlugLayer({
    required this.deformer,
    this.layout,
    this.inkColor = const ui.Color(0xFF1E1A16),
    this.colorPaletteIndex = 0,
    this.contentOffset = ui.Offset.zero,
    this.versoLayout,
    this.versoInkColor,
    this.sheetColor,
    this.backSheetColor,
    this.sheetRect,
    this.sheetCornerRadius = 0.0,
    this.sheetBorderWidth = 0.0,
    this.sheetBorderColor,
    this.meshCacheKey,
    this.versoMeshCacheKey,
    this.motion = const .none(),
    this.receiveDropShadow = true,
  }) : assert(
         sheetCornerRadius >= 0.0,
         'sheetCornerRadius must be non-negative.',
       ),
       assert(
         sheetBorderWidth >= 0.0,
         'sheetBorderWidth must be non-negative.',
       );

  /// Surface geometry deformer evaluated analytically in the vertex shader.
  final SlugDeformer deformer;

  /// Optional primary (front-side) laid-out paragraph.
  final SlugParagraphLayout? layout;

  /// Primary monochrome ink color for [layout].
  final ui.Color inkColor;

  /// OpenType `CPAL` palette index for color emojis in this layer.
  final int colorPaletteIndex;

  /// Logical-pixel offset applied to [layout] glyphs within the frame.
  final ui.Offset contentOffset;

  /// Optional verso (back-side) paragraph drawn on the overturned flap of a
  /// double-sided [SlugCylinderFoldDeformer].
  ///
  /// When `null` on a double-sided cylinder fold:
  /// - If the layer has an opaque sheet (`sheetColor != null`), subtle paper
  ///   bleed-through of [layout] is rendered using [versoInkColor] (or a
  ///   low-opacity tint of [inkColor]).
  /// - If the layer has no sheet (`sheetColor == null`), [layout] renders
  ///   directly on the overturned flap.
  final SlugParagraphLayout? versoLayout;

  /// Optional ink color override for the overturned verso side.
  final ui.Color? versoInkColor;

  /// Optional deformed backing sheet color drawn with hardware stencil masking
  /// before this layer's glyphs.
  ///
  /// When opaque (`alpha >= 1.0`), this sheet stamps its disjoint stencil bit
  /// so all layers behind it skip fragment shading on occluded pixels.
  final ui.Color? sheetColor;

  /// Optional color for the overturned back face (`s > pi*R/2`) of a
  /// [SlugCylinderFoldDeformer] sheet. Defaults to a subtly warmed/shaded
  /// variant of [sheetColor].
  final ui.Color? backSheetColor;

  /// Optional logical-pixel bounding rectangle of the deformed sheet surface.
  ///
  /// Defaults to `Offset.zero & logicalSize` when omitted. Also defines the
  /// fold sweep domain for [SlugCylinderFoldDeformer] (when `foldOrigin` is
  /// `null`) and the curvature frame for [SlugCurvedSurfaceDeformer] and
  /// [SlugWaveRibbonDeformer].
  final ui.Rect? sheetRect;

  /// Corner radius in logical pixels for the deformed sheet surface (`>= 0`).
  final double sheetCornerRadius;

  /// Border stroke width in logical pixels for the deformed sheet (`>= 0`).
  final double sheetBorderWidth;

  /// Optional border color when [sheetBorderWidth] > `0`.
  final ui.Color? sheetBorderColor;

  /// Optional explicit mesh cache key for [layout].
  final Object? meshCacheKey;

  /// Optional explicit mesh cache key for [versoLayout].
  final Object? versoMeshCacheKey;

  /// Orthogonal per-cluster motion modifier (wired in Step 4).
  final SlugGlyphMotionModifier motion;

  /// Whether this layer receives cast drop shadows from an overlying
  /// [SlugCylinderFoldDeformer]. Defaults to `true`.
  final bool receiveDropShadow;

  /// Whether this layer has an opaque sheet that participates in front-to-back
  /// hardware stencil occlusion.
  bool get hasOpaqueSheet =>
      (sheetColor != null && sheetColor!.a >= 0.999) ||
      (backSheetColor != null && backSheetColor!.a >= 0.999);
}
