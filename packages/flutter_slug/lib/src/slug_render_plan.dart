/// @docImport 'slug_engine.dart';
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_layer.dart';
import 'slug_uniforms.dart';

/// A single deformed decoration rectangle (selection slice or caret bar)
/// rendered through `surface_math.glsl` right behind a layer's glyphs.
final class SlugDecorRect {
  /// Creates a deformed decoration quad descriptor.
  const SlugDecorRect({required this.rect, required this.color});

  /// Logical-space rectangle in surface coordinates (with `contentOffset`
  /// already applied).
  final ui.Rect rect;

  /// Unpremultiplied RGBA decoration color.
  final ui.Color color;
}

/// Hardware stencil behavior for a single draw within a [SlugSubPassPlan].
enum SlugStencilMode {
  /// Stencil test disabled / always pass with zero writes.
  none,

  /// Opaque sheet stamp: passes where `(stencil & readMask) == 0` and writes
  /// `writeMask` (with `ref = writeMask`).
  stampOpaqueSheet,

  /// Matches the exact stencil bit stamped by this sub-pass's sheet:
  /// `(stencil & readMask) == ref`, `writeMask = 0`.
  matchSheetBit,

  /// Rejects pixels covered by any higher opaque layer:
  /// `(stencil & readMask) == 0`, `writeMask = 0`.
  rejectHigherOpaque,
}

/// Concrete stencil state applied to a GPU draw call.
final class SlugStencilState {
  /// Creates a stencil state descriptor.
  const SlugStencilState({
    required this.mode,
    this.reference = 0,
    this.readMask = 0,
    this.writeMask = 0,
  });

  /// Disabled stencil state (`always`, no writes).
  static const SlugStencilState disabled = SlugStencilState(mode: .none);

  /// Operation mode mapped directly to `flutter_gpu` and WebGL2.
  final SlugStencilMode mode;

  /// Stencil comparison / replacement reference value (`0..255`).
  final int reference;

  /// Stencil comparison read mask (`0..255`).
  final int readMask;

  /// Stencil write mask (`0..255`).
  final int writeMask;
}

/// One ordered GPU sub-pass inside a single-pass [SlugEngine.renderLayers]
/// frame, shared identically across `flutter_gpu` (Impeller) and WebGL2.
final class SlugSubPassPlan {
  /// Creates a sub-pass plan entry.
  const SlugSubPassPlan({
    required this.deformer,
    required this.sheetRect,
    required this.cylinderFold,
    required this.curlShadow,
    required this.curlActive,
    required this.layerMode,
    required this.sheetColor,
    required this.sheetOpaque,
    required this.sheetUsesGrid,
    required this.sheetCornerRadius,
    required this.sheetBorderWidth,
    required this.sheetBorderColor,
    required this.sheetStencil,
    required this.spineX,
    required this.invSpineBand,
    required this.gutterShadowStrength,
    required this.landingBlend,
    required this.paperGrainIntensity,
    required this.decorations,
    required this.inkLayout,
    required this.inkColor,
    required this.colorPaletteIndex,
    required this.contentOffset,
    required this.mirrorAxisX,
    required this.meshCacheKey,
    required this.motion,
    required this.inkStencil,
  });

  /// Active deformer for vertex evaluation.
  final SlugDeformer deformer;

  /// Resolved sheet bounding rectangle in logical pixels.
  final ui.Rect sheetRect;

  /// Own resolved cylinder fold (when [deformer] is [SlugCylinderFoldDeformer]).
  final ResolvedCylinderFold? cylinderFold;

  /// Cylinder fold geometry driving shadow/crease shading (either own fold or
  /// an overlying curling sheet casting a drop shadow onto this layer).
  final ResolvedCylinderFold? curlShadow;

  /// `1.0` when horizon clipping is active on this sub-pass, else `0.0`.
  final double curlActive;

  /// Fragment layer mode (`0.0` flat/background, `1.0` curl front, `2.0` flap).
  final double layerMode;

  /// Optional sheet surface color to render before glyphs.
  final ui.Color? sheetColor;

  /// Whether [sheetColor] is fully opaque (blending disabled on sheet pass).
  final bool sheetOpaque;

  /// Whether the sheet surface requires the subdivided `64x64` grid (`true`)
  /// or the fast `1x1` quad (`false`).
  final bool sheetUsesGrid;

  /// Rounded-box corner radius in logical pixels.
  final double sheetCornerRadius;

  /// Optional border width in logical pixels.
  final double sheetBorderWidth;

  /// Optional border color override.
  final ui.Color? sheetBorderColor;

  /// Stencil configuration for the sheet surface draw.
  final SlugStencilState sheetStencil;

  /// X coordinate of the bound book spine for this page (`0.0` if unbound).
  final double spineX;

  /// Reciprocal of the gutter ambient-occlusion band width (`1 / (0.09 * W)`).
  final double invSpineBand;

  /// Gutter ambient occlusion strength in `0.0..1.0`.
  final double gutterShadowStrength;

  /// Smooth landing taper in `0.0..1.0` for `spineAnchored` overturned flaps.
  final double landingBlend;

  /// Zoom-adaptive procedural paper grain intensity in `0.0..1.0`.
  final double paperGrainIntensity;

  /// Ordered selection highlight boxes and caret bar drawn through
  /// `surface_math.glsl` right behind [inkLayout] glyphs.
  final List<SlugDecorRect> decorations;

  /// Optional laid-out paragraph to render on this sub-pass.
  final SlugParagraphLayout? inkLayout;

  /// Ink color for [inkLayout].
  final ui.Color inkColor;

  /// OpenType `CPAL` palette index for color emojis.
  final int colorPaletteIndex;

  /// Logical-pixel offset for [inkLayout].
  final ui.Offset contentOffset;

  /// When non-null, horizontal mirror axis (`left + right`) for verso text.
  final double? mirrorAxisX;

  /// Optional explicit mesh cache key.
  final Object? meshCacheKey;

  /// Per-cluster motion modifier.
  final SlugGlyphMotionModifier motion;

  /// Stencil configuration for Slug vector, decoration, and emoji sprite draws.
  final SlugStencilState inkStencil;
}

/// Ordered GPU render plan produced from a back-to-front list of [SlugLayer]s.
final class SlugRenderPlan {
  /// Creates a render plan.
  const SlugRenderPlan({required this.subPasses, required this.usesStencil});

  /// Ordered sub-passes to encode within a single GPU render pass:
  /// 1. Opaque sheet passes **front-to-back** (stamping disjoint stencil bits
  ///    so occluded lower layers skip `slug_text.frag`'s 16-band curve loops).
  /// 2. Non-opaque layers **back-to-front** (testing against higher opaque
  ///    stencil bits for exact occlusion and `srcOver` compositing).
  final List<SlugSubPassPlan> subPasses;

  /// Whether any sub-pass uses hardware stencil testing or stamping.
  final bool usesStencil;

  /// Builds an ordered [SlugRenderPlan] for back-to-front [layers] over
  /// [logicalSize].
  static SlugRenderPlan build({
    required List<SlugLayer> layers,
    required ui.Size logicalSize,
  }) {
    if (layers.isEmpty) {
      return const SlugRenderPlan(subPasses: [], usesStencil: false);
    }

    final fullRect = ui.Offset.zero & logicalSize;
    final rects = <ui.Rect>[
      for (final layer in layers) layer.sheetRect ?? fullRect,
    ];
    final ownFolds = <ResolvedCylinderFold?>[
      for (var i = 0; i < layers.length; i++)
        switch (layers[i].deformer) {
          final SlugCylinderFoldDeformer cyl =>
            SlugUniformPacking.resolveCylinderFold(cyl, rects[i]),
          _ => null,
        },
    ];
    final frontDecors = <List<SlugDecorRect>>[
      for (final layer in layers) _buildDecorations(layer),
    ];

    final opaquePasses = <SlugSubPassPlan>[];
    final higherOpaqueMasks = List<int>.filled(layers.length, 0);
    final castShadows = List<ResolvedCylinderFold?>.filled(layers.length, null);
    final castShadowSides = List<SlugSpreadSide>.filled(layers.length, .none);

    var occludingMask = 0;
    var nextStencilBit = 0;
    ResolvedCylinderFold? activeOverlyingFold;
    var activeOverlyingSide = SlugSpreadSide.none;

    (double spineX, double invSpineBand, double gutterStrength) resolveSpread(
      SlugLayer layer,
      ui.Rect rect,
    ) {
      if (layer.spreadSide == .none || layer.gutterShadowStrength <= 0.0) {
        return (0.0, 0.0, 0.0);
      }
      final spineX = layer.spreadSide == .left ? rect.right : rect.left;
      final invBand = 1.0 / math.max(rect.width * 0.09, 1.0);
      return (spineX, invBand, layer.gutterShadowStrength.clamp(0.0, 1.0));
    }

    // Phase 1: Walk top-to-bottom to emit opaque stenciled layers front-to-back
    // and record higher-layer occluding masks + overlying cast shadows for all
    // layers below.
    for (var i = layers.length - 1; i >= 0; i--) {
      final layer = layers[i];
      final rect = rects[i];
      final ownFold = ownFolds[i];
      higherOpaqueMasks[i] = occludingMask;
      castShadows[i] = activeOverlyingFold;
      castShadowSides[i] = activeOverlyingSide;

      if (!layer.hasOpaqueSheet) {
        continue;
      }

      final (spineX, invSpineBand, gutterStrength) = resolveSpread(layer, rect);
      final grain = layer.paperGrainIntensity.clamp(0.0, 1.0);

      if (layer.deformer case final SlugCylinderFoldDeformer cyl
          when ownFold != null && ownFold.isActive) {
        // 1a. Overturned Flap (s > 0.5 * PI * R) — topmost sub-pass.
        final rawFlapColor =
            layer.backSheetColor ??
            (layer.sheetColor != null
                ? SlugUniformPacking.defaultBackSheetColor(layer.sheetColor!)
                : null);
        final flapSheetColor =
            (rawFlapColor != null &&
                layer.sheetColor != null &&
                ownFold.landingBlend > 0.0)
            ? ui.Color.lerp(
                rawFlapColor,
                layer.sheetColor!,
                ownFold.landingBlend,
              )
            : rawFlapColor;

        if (flapSheetColor != null && flapSheetColor.a >= 0.999) {
          final (sheetSt, inkSt, newMask, newBit) = _allocateOpaqueStencil(
            occludingMask: occludingMask,
            nextBit: nextStencilBit,
          );
          occludingMask = newMask;
          nextStencilBit = newBit;

          final SlugParagraphLayout? flapLayout;
          final ui.Color flapInkColor;
          final double? flapMirrorAxis;
          final Object? flapCacheKey;

          if (!cyl.doubleSided) {
            // Single-sided peel (e.g. stickerPeel): blank backing sheet masks
            // underlying layers while culling back-facing ink completely.
            flapLayout = null;
            flapInkColor = layer.inkColor;
            flapMirrorAxis = null;
            flapCacheKey = null;
          } else if (layer.versoLayout != null) {
            flapLayout = layer.versoLayout;
            flapInkColor = layer.versoInkColor ?? layer.inkColor;
            flapMirrorAxis = rect.left + rect.right;
            flapCacheKey = layer.versoMeshCacheKey;
          } else if (layer.layout != null) {
            flapLayout = layer.layout;
            flapInkColor =
                layer.versoInkColor ??
                layer.inkColor.withValues(alpha: layer.inkColor.a * 0.16);
            flapMirrorAxis = null;
            flapCacheKey = layer.meshCacheKey;
          } else {
            flapLayout = null;
            flapInkColor = layer.inkColor;
            flapMirrorAxis = null;
            flapCacheKey = null;
          }

          opaquePasses.add(
            SlugSubPassPlan(
              deformer: cyl,
              sheetRect: rect,
              cylinderFold: ownFold,
              curlShadow: ownFold,
              curlActive: 1.0,
              layerMode: 2.0,
              sheetColor: flapSheetColor,
              sheetOpaque: true,
              sheetUsesGrid: true,
              sheetCornerRadius: layer.sheetCornerRadius,
              sheetBorderWidth: layer.sheetBorderWidth,
              sheetBorderColor: layer.sheetBorderColor,
              sheetStencil: sheetSt,
              spineX: spineX,
              invSpineBand: invSpineBand,
              gutterShadowStrength: gutterStrength,
              landingBlend: ownFold.landingBlend,
              paperGrainIntensity: grain,
              decorations: const [],
              inkLayout: flapLayout,
              inkColor: flapInkColor,
              colorPaletteIndex: layer.colorPaletteIndex,
              contentOffset: layer.contentOffset,
              mirrorAxisX: flapMirrorAxis,
              meshCacheKey: flapCacheKey,
              motion: layer.motion,
              inkStencil: inkSt,
            ),
          );
        }

        // 1b. Foreground Front Face (s <= 0.5 * PI * R) — occluded by flap.
        final frontSheetColor = layer.sheetColor;
        if (frontSheetColor != null && frontSheetColor.a >= 0.999) {
          final (sheetSt, inkSt, newMask, newBit) = _allocateOpaqueStencil(
            occludingMask: occludingMask,
            nextBit: nextStencilBit,
          );
          occludingMask = newMask;
          nextStencilBit = newBit;

          opaquePasses.add(
            SlugSubPassPlan(
              deformer: cyl,
              sheetRect: rect,
              cylinderFold: ownFold,
              curlShadow: ownFold,
              curlActive: 1.0,
              layerMode: 1.0,
              sheetColor: frontSheetColor,
              sheetOpaque: true,
              sheetUsesGrid: true,
              sheetCornerRadius: layer.sheetCornerRadius,
              sheetBorderWidth: layer.sheetBorderWidth,
              sheetBorderColor: layer.sheetBorderColor,
              sheetStencil: sheetSt,
              spineX: spineX,
              invSpineBand: invSpineBand,
              gutterShadowStrength: gutterStrength,
              landingBlend: 0.0,
              paperGrainIntensity: grain,
              decorations: frontDecors[i],
              inkLayout: layer.layout,
              inkColor: layer.inkColor,
              colorPaletteIndex: layer.colorPaletteIndex,
              contentOffset: layer.contentOffset,
              mirrorAxisX: null,
              meshCacheKey: layer.meshCacheKey,
              motion: layer.motion,
              inkStencil: inkSt,
            ),
          );
        } else if (layer.layout != null || frontDecors[i].isNotEmpty) {
          // Opaque backSheetColor only (no opaque front sheet): still draw
          // front ink occluded by the overturned flap.
          final inkSt = occludingMask == 0
              ? SlugStencilState.disabled
              : SlugStencilState(
                  mode: .rejectHigherOpaque,
                  reference: 0,
                  readMask: occludingMask,
                  writeMask: 0,
                );
          opaquePasses.add(
            SlugSubPassPlan(
              deformer: cyl,
              sheetRect: rect,
              cylinderFold: ownFold,
              curlShadow: ownFold,
              curlActive: 1.0,
              layerMode: 1.0,
              sheetColor: frontSheetColor,
              sheetOpaque: false,
              sheetUsesGrid: true,
              sheetCornerRadius: layer.sheetCornerRadius,
              sheetBorderWidth: layer.sheetBorderWidth,
              sheetBorderColor: layer.sheetBorderColor,
              sheetStencil: inkSt,
              spineX: spineX,
              invSpineBand: invSpineBand,
              gutterShadowStrength: gutterStrength,
              landingBlend: 0.0,
              paperGrainIntensity: grain,
              decorations: frontDecors[i],
              inkLayout: layer.layout,
              inkColor: layer.inkColor,
              colorPaletteIndex: layer.colorPaletteIndex,
              contentOffset: layer.contentOffset,
              mirrorAxisX: null,
              meshCacheKey: layer.meshCacheKey,
              motion: layer.motion,
              inkStencil: inkSt,
            ),
          );
        }

        activeOverlyingFold = ownFold;
        activeOverlyingSide = layer.spreadSide;
      } else {
        // Non-curling opaque sheet (flat, planar3D, curvedPanel, wave, or
        // inactive cylinderFold with progress == 0).
        final sheetColor = layer.sheetColor ?? layer.backSheetColor!;
        final (sheetSt, inkSt, newMask, newBit) = _allocateOpaqueStencil(
          occludingMask: occludingMask,
          nextBit: nextStencilBit,
        );
        occludingMask = newMask;
        nextStencilBit = newBit;

        final isOppositeSpreadHalf =
            activeOverlyingFold != null &&
            layer.receiveDropShadow &&
            activeOverlyingSide != .none &&
            layer.spreadSide != .none &&
            layer.spreadSide != activeOverlyingSide;

        opaquePasses.add(
          SlugSubPassPlan(
            deformer: layer.deformer,
            sheetRect: rect,
            cylinderFold: ownFold,
            curlShadow: layer.receiveDropShadow ? activeOverlyingFold : null,
            curlActive: 0.0,
            layerMode: isOppositeSpreadHalf ? 1.0 : 0.0,
            sheetColor: sheetColor,
            sheetOpaque: true,
            sheetUsesGrid: layer.deformer.meshLod != .lod0Quad1x1,
            sheetCornerRadius: layer.sheetCornerRadius,
            sheetBorderWidth: layer.sheetBorderWidth,
            sheetBorderColor: layer.sheetBorderColor,
            sheetStencil: sheetSt,
            spineX: spineX,
            invSpineBand: invSpineBand,
            gutterShadowStrength: gutterStrength,
            landingBlend: 0.0,
            paperGrainIntensity: grain,
            decorations: frontDecors[i],
            inkLayout: layer.layout,
            inkColor: layer.inkColor,
            colorPaletteIndex: layer.colorPaletteIndex,
            contentOffset: layer.contentOffset,
            mirrorAxisX: null,
            meshCacheKey: layer.meshCacheKey,
            motion: layer.motion,
            inkStencil: inkSt,
          ),
        );
      }
    }

    // Phase 2: Walk bottom-to-top for non-opaque layers (transparent text or
    // translucent glass sheets), testing against higherOpaqueMasks[i] so
    // overlying opaque sheets still hardware-cull them cleanly.
    final nonOpaquePasses = <SlugSubPassPlan>[];
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (layer.hasOpaqueSheet) {
        continue;
      }
      final rect = rects[i];
      final ownFold = ownFolds[i];
      final higherMask = higherOpaqueMasks[i];
      final (spineX, invSpineBand, gutterStrength) = resolveSpread(layer, rect);
      final grain = layer.paperGrainIntensity.clamp(0.0, 1.0);
      final st = higherMask == 0
          ? SlugStencilState.disabled
          : SlugStencilState(
              mode: .rejectHigherOpaque,
              reference: 0,
              readMask: higherMask,
              writeMask: 0,
            );

      if (layer.deformer case final SlugCylinderFoldDeformer cyl
          when ownFold != null && ownFold.isActive) {
        // Draw front face first, then overturned flap (if doubleSided or has
        // translucent backSheetColor) so srcOver blends flap over front.
        nonOpaquePasses.add(
          SlugSubPassPlan(
            deformer: cyl,
            sheetRect: rect,
            cylinderFold: ownFold,
            curlShadow: ownFold,
            curlActive: 1.0,
            layerMode: 1.0,
            sheetColor: layer.sheetColor,
            sheetOpaque: false,
            sheetUsesGrid: true,
            sheetCornerRadius: layer.sheetCornerRadius,
            sheetBorderWidth: layer.sheetBorderWidth,
            sheetBorderColor: layer.sheetBorderColor,
            sheetStencil: st,
            spineX: spineX,
            invSpineBand: invSpineBand,
            gutterShadowStrength: gutterStrength,
            landingBlend: 0.0,
            paperGrainIntensity: grain,
            decorations: frontDecors[i],
            inkLayout: layer.layout,
            inkColor: layer.inkColor,
            colorPaletteIndex: layer.colorPaletteIndex,
            contentOffset: layer.contentOffset,
            mirrorAxisX: null,
            meshCacheKey: layer.meshCacheKey,
            motion: layer.motion,
            inkStencil: st,
          ),
        );

        final flapSheet = layer.backSheetColor ?? layer.sheetColor;
        final hasFlapInk =
            cyl.doubleSided &&
            (layer.versoLayout != null || layer.layout != null);
        if (hasFlapInk || (flapSheet != null && flapSheet.a > 0.001)) {
          final SlugParagraphLayout? flapLayout;
          final ui.Color flapInkColor;
          final double? flapMirrorAxis;
          final Object? flapCacheKey;

          if (!cyl.doubleSided) {
            flapLayout = null;
            flapInkColor = layer.inkColor;
            flapMirrorAxis = null;
            flapCacheKey = null;
          } else if (layer.versoLayout != null) {
            flapLayout = layer.versoLayout;
            flapInkColor = layer.versoInkColor ?? layer.inkColor;
            flapMirrorAxis = rect.left + rect.right;
            flapCacheKey = layer.versoMeshCacheKey;
          } else {
            flapLayout = layer.layout;
            flapInkColor = layer.versoInkColor ?? layer.inkColor;
            flapMirrorAxis = null;
            flapCacheKey = layer.meshCacheKey;
          }

          nonOpaquePasses.add(
            SlugSubPassPlan(
              deformer: cyl,
              sheetRect: rect,
              cylinderFold: ownFold,
              curlShadow: ownFold,
              curlActive: 1.0,
              layerMode: 2.0,
              sheetColor: flapSheet,
              sheetOpaque: false,
              sheetUsesGrid: true,
              sheetCornerRadius: layer.sheetCornerRadius,
              sheetBorderWidth: layer.sheetBorderWidth,
              sheetBorderColor: layer.sheetBorderColor,
              sheetStencil: st,
              spineX: spineX,
              invSpineBand: invSpineBand,
              gutterShadowStrength: gutterStrength,
              landingBlend: ownFold.landingBlend,
              paperGrainIntensity: grain,
              decorations: const [],
              inkLayout: flapLayout,
              inkColor: flapInkColor,
              colorPaletteIndex: layer.colorPaletteIndex,
              contentOffset: layer.contentOffset,
              mirrorAxisX: flapMirrorAxis,
              meshCacheKey: flapCacheKey,
              motion: layer.motion,
              inkStencil: st,
            ),
          );
        }
      } else {
        final shadow = castShadows[i];
        final shadowSide = castShadowSides[i];
        final isOppositeSpreadHalf =
            shadow != null &&
            layer.receiveDropShadow &&
            shadowSide != .none &&
            layer.spreadSide != .none &&
            layer.spreadSide != shadowSide;

        nonOpaquePasses.add(
          SlugSubPassPlan(
            deformer: layer.deformer,
            sheetRect: rect,
            cylinderFold: ownFold,
            curlShadow: layer.receiveDropShadow ? shadow : null,
            curlActive: 0.0,
            layerMode: isOppositeSpreadHalf ? 1.0 : 0.0,
            sheetColor: layer.sheetColor,
            sheetOpaque: false,
            sheetUsesGrid: layer.deformer.meshLod != .lod0Quad1x1,
            sheetCornerRadius: layer.sheetCornerRadius,
            sheetBorderWidth: layer.sheetBorderWidth,
            sheetBorderColor: layer.sheetBorderColor,
            sheetStencil: st,
            spineX: spineX,
            invSpineBand: invSpineBand,
            gutterShadowStrength: gutterStrength,
            landingBlend: 0.0,
            paperGrainIntensity: grain,
            decorations: frontDecors[i],
            inkLayout: layer.layout,
            inkColor: layer.inkColor,
            colorPaletteIndex: layer.colorPaletteIndex,
            contentOffset: layer.contentOffset,
            mirrorAxisX: null,
            meshCacheKey: layer.meshCacheKey,
            motion: layer.motion,
            inkStencil: st,
          ),
        );
      }
    }

    final allPasses = [...opaquePasses, ...nonOpaquePasses];
    return SlugRenderPlan(
      subPasses: allPasses,
      usesStencil: occludingMask != 0,
    );
  }

  static List<SlugDecorRect> _buildDecorations(SlugLayer layer) {
    final layout = layer.layout;
    if (layout == null) {
      return const [];
    }
    final sel = layer.selection;
    final hasSel = sel != null && sel.isValid && !sel.isCollapsed;
    final hasCaret = layer.caretOffset != null;
    if (!hasSel && !hasCaret) {
      return const [];
    }

    final dx = layer.contentOffset.dx;
    final dy = layer.contentOffset.dy;
    final out = <SlugDecorRect>[];

    if (hasSel && layer.selectionColor.a > 0.001) {
      final boxes = layout.selectionBoxesForRange(sel.start, sel.end);
      for (final box in boxes) {
        if (box.right > box.left && box.bottom > box.top) {
          out.add(
            SlugDecorRect(
              rect: ui.Rect.fromLTRB(
                dx + box.left,
                dy + box.top,
                dx + box.right,
                dy + box.bottom,
              ),
              color: layer.selectionColor,
            ),
          );
        }
      }
    }

    if (hasCaret) {
      final caret = layout.caretForOffset(
        layer.caretOffset!,
        affinity: layer.caretAffinity,
      );
      final caretCol = layer.caretColor ?? layer.inkColor;
      if (caretCol.a > 0.001 && caret.bottomY > caret.topY) {
        final halfW = layer.caretWidth * 0.5;
        out.add(
          SlugDecorRect(
            rect: ui.Rect.fromLTRB(
              dx + caret.x - halfW,
              dy + caret.topY,
              dx + caret.x + halfW,
              dy + caret.bottomY,
            ),
            color: caretCol,
          ),
        );
      }
    }

    return out;
  }

  static (
    SlugStencilState sheetStencil,
    SlugStencilState inkStencil,
    int nextOccludingMask,
    int nextBit,
  )
  _allocateOpaqueStencil({required int occludingMask, required int nextBit}) {
    if (nextBit < 8) {
      final bit = 1 << nextBit;
      final sheetStencil = SlugStencilState(
        mode: .stampOpaqueSheet,
        reference: bit,
        readMask: occludingMask,
        writeMask: bit,
      );
      final inkStencil = SlugStencilState(
        mode: .matchSheetBit,
        reference: bit,
        readMask: occludingMask | bit,
        writeMask: 0,
      );
      return (sheetStencil, inkStencil, occludingMask | bit, nextBit + 1);
    }

    // Beyond 8 opaque stencil bits: reject pixels occluded by the top 8 sheets.
    final fallback = SlugStencilState(
      mode: .rejectHigherOpaque,
      reference: 0,
      readMask: occludingMask,
      writeMask: 0,
    );
    return (fallback, fallback, occludingMask, nextBit);
  }
}
