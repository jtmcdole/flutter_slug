import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:slug_font/slug_font.dart';

import 'slug_paint_table.dart';
import 'slug_sprite_atlas.dart';

/// Packed CPU vertex and index buffers for one laid-out Slug text block.
///
/// Separates pure GPU Slug vector quads (monochrome text, `COLRv0` layers,
/// `COLRv1` solid + gradient layers) from textured sprite quads (`sbix`/`CBDT`
/// PNG strikes and complex non-`srcOver` `COLRv1` composite fallbacks).
final class SlugBuiltMesh {
  /// Creates a built mesh record.
  const SlugBuiltMesh({
    required this.vectorVertices,
    required this.vectorIndices,
    required this.vectorQuadCount,
    required this.spriteVertices,
    required this.spriteIndices,
    required this.spriteQuadCount,
    required this.glyphCount,
    required this.spriteAtlasHeightSnapshot,
  });

  /// Empty mesh containing zero drawable quads.
  static final SlugBuiltMesh empty = SlugBuiltMesh(
    vectorVertices: Float32List(0),
    vectorIndices: Uint32List(0),
    vectorQuadCount: 0,
    spriteVertices: Float32List(0),
    spriteIndices: Uint32List(0),
    spriteQuadCount: 0,
    glyphCount: 0,
    spriteAtlasHeightSnapshot: 1,
  );

  /// Number of `float32` scalars per Slug vector vertex (`112` bytes).
  static const int vectorFloatsPerVertex = 28;

  /// Byte stride per Slug vector vertex (`112` bytes).
  static const int vectorBytesPerVertex = vectorFloatsPerVertex * 4;

  /// Number of `float32` scalars per sprite vertex (`32` bytes).
  static const int spriteFloatsPerVertex = 8;

  /// Byte stride per sprite vertex (`32` bytes).
  static const int spriteBytesPerVertex = spriteFloatsPerVertex * 4;

  /// Packed interleaved vertices for `slug_text.vert`.
  final Float32List vectorVertices;

  /// Packed 32-bit triangle indices for `slug_text.vert`.
  final Uint32List vectorIndices;

  /// Number of vector glyph/layer `LOD0` quads emitted.
  final int vectorQuadCount;

  /// Packed interleaved vertices for `emoji_sprite.vert`.
  final Float32List spriteVertices;

  /// Packed 32-bit triangle indices for `emoji_sprite.vert`.
  final Uint32List spriteIndices;

  /// Number of sprite `LOD0` quads emitted.
  final int spriteQuadCount;

  /// Number of visible layout glyphs represented by this mesh.
  final int glyphCount;

  /// Sprite atlas height (`pixels`) at the time sprite UVs were baked.
  ///
  /// If [SlugSpriteAtlas.height] grows later, meshes containing sprites must
  /// rebuild so their normalized `v` coordinates match the resized atlas.
  final int spriteAtlasHeightSnapshot;

  /// Total vector triangle count (`vectorIndices.length ~/ 3`).
  int get vectorTriangleCount => vectorIndices.length ~/ 3;

  /// Total sprite triangle count (`spriteIndices.length ~/ 3`).
  int get spriteTriangleCount => spriteIndices.length ~/ 3;

  /// Total GPU triangles submitted across vector and sprite passes.
  int get totalTriangleCount => vectorTriangleCount + spriteTriangleCount;

  /// Whether this mesh contains any vector quads.
  bool get hasVectorGeometry => vectorIndices.isNotEmpty;

  /// Whether this mesh contains any sprite quads.
  bool get hasSpriteGeometry => spriteIndices.isNotEmpty;
}

final class _Float32ListBuilder {
  _Float32ListBuilder([int initialCapacity = 1024])
    : _buf = Float32List(initialCapacity);

  Float32List _buf;
  int _len = 0;

  void _ensure(int extra) {
    final needed = _len + extra;
    if (needed <= _buf.length) return;
    var cap = _buf.length * 2;
    while (cap < needed) {
      cap *= 2;
    }
    final next = Float32List(cap);
    next.setRange(0, _len, _buf);
    _buf = next;
  }

  void add28(
    double v0,
    double v1,
    double v2,
    double v3,
    double v4,
    double v5,
    double v6,
    double v7,
    double v8,
    double v9,
    double v10,
    double v11,
    double v12,
    double v13,
    double v14,
    double v15,
    double v16,
    double v17,
    double v18,
    double v19,
    double v20,
    double v21,
    double v22,
    double v23,
    double v24,
    double v25,
    double v26,
    double v27,
  ) {
    _ensure(28);
    final i = _len;
    _buf[i + 0] = v0;
    _buf[i + 1] = v1;
    _buf[i + 2] = v2;
    _buf[i + 3] = v3;
    _buf[i + 4] = v4;
    _buf[i + 5] = v5;
    _buf[i + 6] = v6;
    _buf[i + 7] = v7;
    _buf[i + 8] = v8;
    _buf[i + 9] = v9;
    _buf[i + 10] = v10;
    _buf[i + 11] = v11;
    _buf[i + 12] = v12;
    _buf[i + 13] = v13;
    _buf[i + 14] = v14;
    _buf[i + 15] = v15;
    _buf[i + 16] = v16;
    _buf[i + 17] = v17;
    _buf[i + 18] = v18;
    _buf[i + 19] = v19;
    _buf[i + 20] = v20;
    _buf[i + 21] = v21;
    _buf[i + 22] = v22;
    _buf[i + 23] = v23;
    _buf[i + 24] = v24;
    _buf[i + 25] = v25;
    _buf[i + 26] = v26;
    _buf[i + 27] = v27;
    _len = i + 28;
  }

  void add8(
    double v0,
    double v1,
    double v2,
    double v3,
    double v4,
    double v5,
    double v6,
    double v7,
  ) {
    _ensure(8);
    final i = _len;
    _buf[i + 0] = v0;
    _buf[i + 1] = v1;
    _buf[i + 2] = v2;
    _buf[i + 3] = v3;
    _buf[i + 4] = v4;
    _buf[i + 5] = v5;
    _buf[i + 6] = v6;
    _buf[i + 7] = v7;
    _len = i + 8;
  }

  Float32List toFloat32List() => Float32List.sublistView(_buf, 0, _len);
}

final class _Uint32ListBuilder {
  _Uint32ListBuilder([int initialCapacity = 256])
    : _buf = Uint32List(initialCapacity);

  Uint32List _buf;
  int _len = 0;

  void addQuad(int baseVertex) {
    final needed = _len + 6;
    if (needed > _buf.length) {
      var cap = _buf.length * 2;
      while (cap < needed) {
        cap *= 2;
      }
      final next = Uint32List(cap);
      next.setRange(0, _len, _buf);
      _buf = next;
    }
    final i = _len;
    _buf[i + 0] = baseVertex;
    _buf[i + 1] = baseVertex + 2;
    _buf[i + 2] = baseVertex + 1;
    _buf[i + 3] = baseVertex + 1;
    _buf[i + 4] = baseVertex + 2;
    _buf[i + 5] = baseVertex + 3;
    _len = i + 6;
  }

  Uint32List toUint32List() => Uint32List.sublistView(_buf, 0, _len);
}

final class _FlattenedColrV1Leaf {
  const _FlattenedColrV1Leaf({
    required this.paint,
    required this.groupOpacity,
  });

  final SlugColrV1Paint paint;
  final double groupOpacity;
}

/// Builds `LOD0` (`1x1` quad) Slug vector and emoji sprite vertex/index buffers
/// directly from a [SlugParagraphLayout].
abstract final class SlugMeshBuilder {
  /// Builds packed GPU buffers for [layout] using [atlas], [paintTable], and
  /// [spriteAtlas].
  static SlugBuiltMesh buildLod0({
    required SlugParagraphLayout layout,
    required SlugAtlas atlas,
    required SlugPaintTable paintTable,
    required SlugSpriteAtlas spriteAtlas,
    required ui.Color inkColor,
    required int colorPaletteIndex,
    ui.Offset contentOffset = ui.Offset.zero,
    Map<(SlugGlyphKey, int), SlugColorGlyph?>? colorGlyphCache,
  }) {
    if (layout.glyphs.isEmpty) {
      return SlugBuiltMesh.empty;
    }

    final fontSize = layout.fontSize;
    final invFontSize = 1.0 / fontSize;
    final inkR = inkColor.r;
    final inkG = inkColor.g;
    final inkB = inkColor.b;
    final inkA = inkColor.a;

    final vecVerts = _Float32ListBuilder(layout.glyphs.length * 4 * 28);
    final vecIdx = _Uint32ListBuilder(layout.glyphs.length * 6);
    var vecQuads = 0;
    var vecBaseVert = 0;

    final pendingSprites = <({
      SlugSpriteRegion region,
      double leftX,
      double topY,
      double rightX,
      double bottomY,
    })>[];

    var visibleLayoutGlyphs = 0;

    void emitVectorQuad({
      required SlugGlyphEntry entry,
      required double originX,
      required double originY,
      required SlugAffine2D clipTransform,
      required double r,
      required double g,
      required double b,
      required double a,
      required double opticalBoostEligible,
      required double paintKind,
      required double descOffset,
      required double extendMode,
    }) {
      if (entry.isEmpty) return;

      final minX = entry.minX;
      final maxX = entry.maxX;
      final minY = entry.minY;
      final maxY = entry.maxY;

      final uLocalX = clipTransform.xx * fontSize;
      final uLocalY = -clipTransform.yx * fontSize;
      final vLocalX = clipTransform.xy * fontSize;
      final vLocalY = -clipTransform.yy * fontSize;

      final bScaleX = entry.bandScaleX;
      final bScaleY = entry.bandScaleY;
      final bOffX = entry.bandOffsetX;
      final bOffY = entry.bandOffsetY;
      final bOrigX = entry.bandOriginX.toDouble();
      final bOrigY = entry.bandOriginY.toDouble();
      final bCount = entry.bandCount.toDouble();

      void emitCorner(
        double emX,
        double emY,
        double dilateX,
        double dilateY,
      ) {
        final (emojiX, emojiY) = clipTransform.transformPoint(emX, emY);
        final localX = originX + emojiX * fontSize;
        final localY = originY - emojiY * fontSize;
        vecVerts.add28(
          localX,
          localY,
          emX,
          emY,
          dilateX,
          dilateY,
          uLocalX,
          uLocalY,
          vLocalX,
          vLocalY,
          bScaleX,
          bScaleY,
          bOffX,
          bOffY,
          bOrigX,
          bOrigY,
          bCount,
          opticalBoostEligible,
          r,
          g,
          b,
          a,
          emojiX,
          emojiY,
          paintKind,
          descOffset,
          extendMode,
          invFontSize,
        );
      }

      // Order: TL (0), TR (1), BL (2), BR (3) -> indices (0,2,1), (1,2,3).
      emitCorner(minX, maxY, -1.0, 1.0);
      emitCorner(maxX, maxY, 1.0, 1.0);
      emitCorner(minX, minY, -1.0, -1.0);
      emitCorner(maxX, minY, 1.0, -1.0);

      vecIdx.addQuad(vecBaseVert);
      vecBaseVert += 4;
      vecQuads++;
    }

    SlugColorGlyph? resolveColorGlyph(SlugPositionedGlyph placed) {
      final cacheKey = (placed.key, colorPaletteIndex);
      if (colorGlyphCache != null && colorGlyphCache.containsKey(cacheKey)) {
        return colorGlyphCache[cacheKey];
      }
      final fmt = placed.face.colorGlyphFormat(placed.glyphId);
      final extracted = fmt == .monochromeOutline
          ? null
          : placed.face.extractColorGlyph(
              placed.glyphId,
              paletteIndex: colorPaletteIndex,
            );
      if (colorGlyphCache != null) {
        colorGlyphCache[cacheKey] = extracted;
      }
      return extracted;
    }

    for (final placed in layout.glyphs) {
      final originX = contentOffset.dx + placed.x + placed.xOffset;
      final originY = contentOffset.dy + placed.baselineY - placed.yOffset;
      final colorGlyph = resolveColorGlyph(placed);

      switch (colorGlyph) {
        case null:
          final entry = atlas.glyphs[placed.key];
          if (entry == null || entry.isEmpty) continue;
          visibleLayoutGlyphs++;
          emitVectorQuad(
            entry: entry,
            originX: originX,
            originY: originY,
            clipTransform: .identity,
            r: inkR,
            g: inkG,
            b: inkB,
            a: inkA,
            opticalBoostEligible: 1.0,
            paintKind: 0.0,
            descOffset: 0.0,
            extendMode: 0.0,
          );

        case SlugColrV0Glyph(:final layers):
          var emittedAny = false;
          for (final layer in layers) {
            final entry = atlas.glyphs[layer.glyphKey];
            if (entry == null || entry.isEmpty) continue;
            emittedAny = true;
            final double r;
            final double g;
            final double b;
            final double a;
            if (layer.useForegroundColor) {
              r = inkR;
              g = inkG;
              b = inkB;
              a = inkA;
            } else {
              final c = layer.color!;
              r = c.r / 255.0;
              g = c.g / 255.0;
              b = c.b / 255.0;
              a = c.a / 255.0;
            }
            emitVectorQuad(
              entry: entry,
              originX: originX,
              originY: originY,
              clipTransform: .identity,
              r: r,
              g: g,
              b: b,
              a: a,
              opticalBoostEligible: 0.0,
              paintKind: 0.0,
              descOffset: 0.0,
              extendMode: 0.0,
            );
          }
          if (emittedAny) visibleLayoutGlyphs++;

        case SlugColrV1Glyph(:final baseKey, :final paints):
          final flatLeaves = _tryFlattenVectorColrV1(paints, atlas);
          if (flatLeaves != null) {
            var emittedAny = false;
            for (final leaf in flatLeaves) {
              final op = leaf.groupOpacity;
              switch (leaf.paint) {
                case SlugColrV1SolidPaint(
                  :final glyphKey,
                  :final color,
                  :final alpha,
                  :final useForegroundColor,
                  :final clipTransform,
                  :final isClippedToGlyph,
                ):
                  if (!isClippedToGlyph) continue;
                  final entry = atlas.glyphs[glyphKey];
                  if (entry == null || entry.isEmpty) continue;
                  emittedAny = true;
                  final double r;
                  final double g;
                  final double b;
                  final double a;
                  if (useForegroundColor) {
                    r = inkR;
                    g = inkG;
                    b = inkB;
                    a = inkA * alpha * op;
                  } else {
                    final c = color!;
                    r = c.r / 255.0;
                    g = c.g / 255.0;
                    b = c.b / 255.0;
                    a = (c.a / 255.0) * alpha * op;
                  }
                  emitVectorQuad(
                    entry: entry,
                    originX: originX,
                    originY: originY,
                    clipTransform: clipTransform,
                    r: r,
                    g: g,
                    b: b,
                    a: a,
                    opticalBoostEligible: 0.0,
                    paintKind: 0.0,
                    descOffset: 0.0,
                    extendMode: 0.0,
                  );

                case final SlugColrV1LinearGradientPaint lin:
                  if (!lin.isClippedToGlyph) continue;
                  final entry = atlas.glyphs[lin.glyphKey];
                  if (entry == null || entry.isEmpty) continue;
                  emittedAny = true;
                  final desc = paintTable.registerLinearGradient(lin);
                  emitVectorQuad(
                    entry: entry,
                    originX: originX,
                    originY: originY,
                    clipTransform: lin.clipTransform,
                    r: 1.0,
                    g: 1.0,
                    b: 1.0,
                    a: op,
                    opticalBoostEligible: 0.0,
                    paintKind: 1.0,
                    descOffset: desc.toDouble(),
                    extendMode: _extendToFloat(lin.extend),
                  );

                case final SlugColrV1RadialGradientPaint rad:
                  if (!rad.isClippedToGlyph) continue;
                  final entry = atlas.glyphs[rad.glyphKey];
                  if (entry == null || entry.isEmpty) continue;
                  emittedAny = true;
                  final desc = paintTable.registerRadialGradient(rad);
                  emitVectorQuad(
                    entry: entry,
                    originX: originX,
                    originY: originY,
                    clipTransform: rad.clipTransform,
                    r: 1.0,
                    g: 1.0,
                    b: 1.0,
                    a: op,
                    opticalBoostEligible: 0.0,
                    paintKind: 2.0,
                    descOffset: desc.toDouble(),
                    extendMode: _extendToFloat(rad.extend),
                  );

                case final SlugColrV1SweepGradientPaint swp:
                  if (!swp.isClippedToGlyph) continue;
                  final entry = atlas.glyphs[swp.glyphKey];
                  if (entry == null || entry.isEmpty) continue;
                  emittedAny = true;
                  final desc = paintTable.registerSweepGradient(swp);
                  emitVectorQuad(
                    entry: entry,
                    originX: originX,
                    originY: originY,
                    clipTransform: swp.clipTransform,
                    r: 1.0,
                    g: 1.0,
                    b: 1.0,
                    a: op,
                    opticalBoostEligible: 0.0,
                    paintKind: 3.0,
                    descOffset: desc.toDouble(),
                    extendMode: _extendToFloat(swp.extend),
                  );

                case SlugColrV1CompositePaint():
                  break;
              }
            }
            if (emittedAny) visibleLayoutGlyphs++;
          } else {
            // Complex non-srcOver composite tree: rasterize once at high DPI
            // into the dynamic sprite atlas and render as a deformed sprite quad.
            final region = spriteAtlas.registerCompositeColrV1(
              baseKey: baseKey,
              paletteIndex: colorPaletteIndex,
              paints: paints,
              atlas: atlas,
              foregroundColor: inkColor,
            );
            visibleLayoutGlyphs++;
            pendingSprites.add((
              region: region,
              leftX: originX + region.emMinX * fontSize,
              topY: originY - region.emMaxY * fontSize,
              rightX: originX + region.emMaxX * fontSize,
              bottomY: originY - region.emMinY * fontSize,
            ));
          }

        case final SlugBitmapGlyph bitmap:
          final region = spriteAtlas.registerBitmapGlyph(bitmap);
          final metrics = placed.face.metrics;
          final lineSpanEm = (metrics.ascender - metrics.descender).clamp(
            0.8,
            1.5,
          );
          final aspect = bitmap.pixelWidth / bitmap.pixelHeight;
          var emHeight = lineSpanEm;
          var emWidth = emHeight * aspect;
          final advEm = placed.xAdvance * invFontSize;
          if (advEm > 0.0 && bitmap.bearingX + emWidth > advEm * 1.08) {
            emWidth = math.max(advEm - bitmap.bearingX, advEm * 0.85);
            emHeight = emWidth / aspect;
          }
          final leftX = originX + bitmap.bearingX * fontSize;
          final topY = originY - bitmap.bearingY * fontSize;
          visibleLayoutGlyphs++;
          pendingSprites.add((
            region: region,
            leftX: leftX,
            topY: topY,
            rightX: leftX + emWidth * fontSize,
            bottomY: topY + emHeight * fontSize,
          ));
      }
    }

    // Emit sprite vertices AFTER all sprites in this layout have registered,
    // so normalized v coordinates reflect the final spriteAtlas.height!
    final spriteAtlasHeight = spriteAtlas.height;
    final invAtlasW = 1.0 / spriteAtlas.width;
    final invAtlasH = 1.0 / spriteAtlasHeight;
    final spriteVerts = _Float32ListBuilder(pendingSprites.length * 4 * 8);
    final spriteIdx = _Uint32ListBuilder(pendingSprites.length * 6);
    var spriteBaseVert = 0;

    for (final s in pendingSprites) {
      final u0 = s.region.x * invAtlasW;
      final v0 = s.region.y * invAtlasH;
      final u1 = (s.region.x + s.region.width) * invAtlasW;
      final v1 = (s.region.y + s.region.height) * invAtlasH;

      // TL (0), TR (1), BL (2), BR (3)
      spriteVerts.add8(s.leftX, s.topY, u0, v0, 1.0, 1.0, 1.0, 1.0);
      spriteVerts.add8(s.rightX, s.topY, u1, v0, 1.0, 1.0, 1.0, 1.0);
      spriteVerts.add8(s.leftX, s.bottomY, u0, v1, 1.0, 1.0, 1.0, 1.0);
      spriteVerts.add8(s.rightX, s.bottomY, u1, v1, 1.0, 1.0, 1.0, 1.0);

      spriteIdx.addQuad(spriteBaseVert);
      spriteBaseVert += 4;
    }

    return SlugBuiltMesh(
      vectorVertices: vecVerts.toFloat32List(),
      vectorIndices: vecIdx.toUint32List(),
      vectorQuadCount: vecQuads,
      spriteVertices: spriteVerts.toFloat32List(),
      spriteIndices: spriteIdx.toUint32List(),
      spriteQuadCount: pendingSprites.length,
      glyphCount: visibleLayoutGlyphs,
      spriteAtlasHeightSnapshot: spriteAtlasHeight,
    );
  }

  static double _extendToFloat(SlugGradientExtend extend) => switch (extend) {
    .pad => 0.0,
    .repeat => 1.0,
    .reflect => 2.0,
  };

  /// Attempts to flatten a `COLRv1` paint tree into pure GPU Slug vector leaves.
  ///
  /// Succeeds when every composite node is either [SlugCompositeMode.srcOver]
  /// or [SlugCompositeMode.srcIn] against an unclipped solid group-opacity
  /// backdrop whose source contours have pairwise-disjoint transformed bounds
  /// (as generated by `nanoemoji` for Noto Color Emoji such as `🎫`).
  ///
  /// Returns `null` when true offscreen compositing is required (`multiply`,
  /// `screen`, `overlay`, `srcOut`, `destOver`, or overlapping group opacity).
  static List<_FlattenedColrV1Leaf>? _tryFlattenVectorColrV1(
    List<SlugColrV1Paint> paints,
    SlugAtlas atlas,
  ) {
    final out = <_FlattenedColrV1Leaf>[];

    bool flatten(SlugColrV1Paint node, double opacity) {
      switch (node) {
        case SlugColrV1SolidPaint() ||
            SlugColrV1LinearGradientPaint() ||
            SlugColrV1RadialGradientPaint() ||
            SlugColrV1SweepGradientPaint():
          out.add(_FlattenedColrV1Leaf(paint: node, groupOpacity: opacity));
          return true;

        case SlugColrV1CompositePaint(
          :final mode,
          :final backdrop,
          :final source,
        ):
          if (mode == .srcOver) {
            return flatten(backdrop, opacity) && flatten(source, opacity);
          }
          if (mode == .srcIn &&
              backdrop is SlugColrV1SolidPaint &&
              !backdrop.isClippedToGlyph) {
            final backdropAlpha = backdrop.useForegroundColor
                ? backdrop.alpha
                : ((backdrop.color?.a ?? 255) / 255.0) * backdrop.alpha;
            final groupStart = out.length;
            if (!flatten(source, opacity * backdropAlpha)) {
              return false;
            }
            // Exact algebraic equivalence requires source leaves in the
            // opacity group not to overlap each other.
            if (!_areLeafBoundsDisjoint(out, groupStart, atlas)) {
              return false;
            }
            return true;
          }
          return false;
      }
    }

    for (final p in paints) {
      if (!flatten(p, 1.0)) {
        return null;
      }
    }
    return out;
  }

  static bool _areLeafBoundsDisjoint(
    List<_FlattenedColrV1Leaf> leaves,
    int startIndex,
    SlugAtlas atlas,
  ) {
    final boxes = <({double minX, double minY, double maxX, double maxY})>[];
    for (var i = startIndex; i < leaves.length; i++) {
      final p = leaves[i].paint;
      final SlugGlyphKey key;
      final SlugAffine2D t;
      final bool clipped;
      switch (p) {
        case SlugColrV1SolidPaint():
          key = p.glyphKey;
          t = p.clipTransform;
          clipped = p.isClippedToGlyph;
        case SlugColrV1LinearGradientPaint():
          key = p.glyphKey;
          t = p.clipTransform;
          clipped = p.isClippedToGlyph;
        case SlugColrV1RadialGradientPaint():
          key = p.glyphKey;
          t = p.clipTransform;
          clipped = p.isClippedToGlyph;
        case SlugColrV1SweepGradientPaint():
          key = p.glyphKey;
          t = p.clipTransform;
          clipped = p.isClippedToGlyph;
        case SlugColrV1CompositePaint():
          return false;
      }
      if (!clipped) return false;
      final entry = atlas.glyphs[key];
      if (entry == null || entry.isEmpty) continue;
      final c0 = t.transformPoint(entry.minX, entry.minY);
      final c1 = t.transformPoint(entry.maxX, entry.minY);
      final c2 = t.transformPoint(entry.minX, entry.maxY);
      final c3 = t.transformPoint(entry.maxX, entry.maxY);
      final bMinX = math.min(math.min(c0.$1, c1.$1), math.min(c2.$1, c3.$1));
      final bMaxX = math.max(math.max(c0.$1, c1.$1), math.max(c2.$1, c3.$1));
      final bMinY = math.min(math.min(c0.$2, c1.$2), math.min(c2.$2, c3.$2));
      final bMaxY = math.max(math.max(c0.$2, c1.$2), math.max(c2.$2, c3.$2));

      for (final prev in boxes) {
        final overlapsX = bMinX < prev.maxX - 1e-4 && bMaxX > prev.minX + 1e-4;
        final overlapsY = bMinY < prev.maxY - 1e-4 && bMaxY > prev.minY + 1e-4;
        if (overlapsX && overlapsY) {
          return false;
        }
      }
      boxes.add((minX: bMinX, minY: bMinY, maxX: bMaxX, maxY: bMaxY));
    }
    return true;
  }
}
