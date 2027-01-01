import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'slug_paint_table.dart';
import 'slug_render_plan.dart';
import 'slug_sprite_atlas.dart';

/// Packed CPU vertex and index buffers for one laid-out Slug text block.
///
/// Separates pure GPU Slug vector quads (monochrome text, `COLRv0` layers,
/// `COLRv1` solid + gradient layers) from textured sprite quads (`sbix`/`CBDT`
/// PNG strikes and complex non-`srcOver` `COLRv1` composite fallbacks).
final class SlugBuiltMesh {
  /// Creates a built mesh record.
  const SlugBuiltMesh({
    required this.lod,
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
    lod: .lod0Quad1x1,
    vectorVertices: Float32List(0),
    vectorIndices: Uint32List(0),
    vectorQuadCount: 0,
    spriteVertices: Float32List(0),
    spriteIndices: Uint32List(0),
    spriteQuadCount: 0,
    glyphCount: 0,
    spriteAtlasHeightSnapshot: 1,
  );

  /// Number of `float32` scalars per Slug vector vertex (`144` bytes).
  static const int vectorFloatsPerVertex = 36;

  /// Byte stride per Slug vector vertex (`144` bytes).
  static const int vectorBytesPerVertex = vectorFloatsPerVertex * 4;

  /// Number of `float32` scalars per sprite vertex (`64` bytes).
  static const int spriteFloatsPerVertex = 16;

  /// Byte stride per sprite vertex (`64` bytes).
  static const int spriteBytesPerVertex = spriteFloatsPerVertex * 4;

  /// Number of `float32` scalars per decoration quad vertex (`24` bytes).
  static const int decorFloatsPerVertex = 6;

  /// Byte stride per decoration quad vertex (`24` bytes).
  static const int decorBytesPerVertex = decorFloatsPerVertex * 4;

  /// Subdivision level of detail used to construct this mesh.
  final SlugMeshLod lod;

  /// Packed interleaved vertices for `slug_text.vert`.
  final Float32List vectorVertices;

  /// Packed 32-bit triangle indices for `slug_text.vert`.
  final Uint32List vectorIndices;

  /// Number of vector glyph/layer quads emitted.
  final int vectorQuadCount;

  /// Packed interleaved vertices for `emoji_sprite.vert`.
  final Float32List spriteVertices;

  /// Packed 32-bit triangle indices for `emoji_sprite.vert`.
  final Uint32List spriteIndices;

  /// Number of sprite quads emitted.
  final int spriteQuadCount;

  /// Number of visible layout glyphs represented by this mesh.
  final int glyphCount;

  /// Sprite atlas height (`pixels`) at the time sprite UVs were baked.
  ///
  /// If [SlugSpriteAtlas.height] grows later, meshes containing sprites must
  /// rebuild so their normalized `v` coordinates match the resized atlas.
  final int spriteAtlasHeightSnapshot;

  /// Total vector vertex count.
  int get vectorVertexCount => vectorVertices.length ~/ vectorFloatsPerVertex;

  /// Total sprite vertex count.
  int get spriteVertexCount => spriteVertices.length ~/ spriteFloatsPerVertex;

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
    : _buf = Float32List(initialCapacity < 64 ? 64 : initialCapacity);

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

  void add36(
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
    double v28,
    double v29,
    double v30,
    double v31,
    double v32,
    double v33,
    double v34,
    double v35,
  ) {
    _ensure(36);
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
    _buf[i + 28] = v28;
    _buf[i + 29] = v29;
    _buf[i + 30] = v30;
    _buf[i + 31] = v31;
    _buf[i + 32] = v32;
    _buf[i + 33] = v33;
    _buf[i + 34] = v34;
    _buf[i + 35] = v35;
    _len = i + 36;
  }

  void add16(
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
  ) {
    _ensure(16);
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
    _len = i + 16;
  }

  void add6(double v0, double v1, double v2, double v3, double v4, double v5) {
    _ensure(6);
    final i = _len;
    _buf[i + 0] = v0;
    _buf[i + 1] = v1;
    _buf[i + 2] = v2;
    _buf[i + 3] = v3;
    _buf[i + 4] = v4;
    _buf[i + 5] = v5;
    _len = i + 6;
  }

  Float32List toFloat32List() => Float32List.sublistView(_buf, 0, _len);
}

final class _Uint32ListBuilder {
  _Uint32ListBuilder([int initialCapacity = 256])
    : _buf = Uint32List(initialCapacity < 64 ? 64 : initialCapacity);

  Uint32List _buf;
  int _len = 0;

  void addGrid(int baseVertex, int cols, int rows) {
    final needed = _len + cols * rows * 6;
    if (needed > _buf.length) {
      var cap = _buf.length * 2;
      while (cap < needed) {
        cap *= 2;
      }
      final next = Uint32List(cap);
      next.setRange(0, _len, _buf);
      _buf = next;
    }
    var i = _len;
    final stride = cols + 1;
    for (var r = 0; r < rows; r++) {
      final rowStart = baseVertex + r * stride;
      final nextRowStart = rowStart + stride;
      for (var c = 0; c < cols; c++) {
        final tl = rowStart + c;
        final tr = tl + 1;
        final bl = nextRowStart + c;
        final br = bl + 1;
        _buf[i++] = tl;
        _buf[i++] = bl;
        _buf[i++] = tr;
        _buf[i++] = tr;
        _buf[i++] = bl;
        _buf[i++] = br;
      }
    }
    _len = i;
  }

  Uint32List toUint32List() => Uint32List.sublistView(_buf, 0, _len);
}

final class _FlattenedColrV1Leaf {
  const _FlattenedColrV1Leaf({required this.paint, required this.groupOpacity});

  final SlugColrV1Paint paint;
  final double groupOpacity;
}

/// Builds `LOD0` (`1x1`), `LOD1` (`4x1` strip), and `LOD1` (`4x2` grid) Slug
/// vector and emoji sprite vertex/index buffers directly from a
/// [SlugParagraphLayout], as well as subdivided unit-UV backing sheet grids.
abstract final class SlugMeshBuilder {
  /// Builds a subdivided unit-UV sheet mesh (`[0..1] x [0..1]`) for
  /// `sheet_surface.vert`.
  static (Float32List vertices, Uint16List indices) buildSheetGrid(
    int cols,
    int rows,
  ) {
    assert(cols >= 1 && rows >= 1, 'Sheet grid dimensions must be >= 1.');
    final vertCount = (cols + 1) * (rows + 1);
    final vertices = Float32List(vertCount * 2);
    var v = 0;
    for (var r = 0; r <= rows; r++) {
      final tv = r / rows;
      for (var c = 0; c <= cols; c++) {
        final tu = c / cols;
        vertices[v++] = tu;
        vertices[v++] = tv;
      }
    }

    final indices = Uint16List(cols * rows * 6);
    var i = 0;
    final stride = cols + 1;
    for (var r = 0; r < rows; r++) {
      final rowStart = r * stride;
      final nextRowStart = rowStart + stride;
      for (var c = 0; c < cols; c++) {
        final tl = rowStart + c;
        final tr = tl + 1;
        final bl = nextRowStart + c;
        final br = bl + 1;
        indices[i++] = tl;
        indices[i++] = bl;
        indices[i++] = tr;
        indices[i++] = tr;
        indices[i++] = bl;
        indices[i++] = br;
      }
    }
    return (vertices, indices);
  }

  /// Builds a batched, surface-deformable mesh for selection highlight slices
  /// and caret bars (`decor_quad.vert`), dynamically subdividing rectangles on
  /// curved/wave/cylinder deformers so highlights follow surface curvature.
  static ({Float32List vertices, Uint32List indices, int triangleCount})
  buildDecorationMesh({
    required List<SlugDecorRect> decorations,
    required SlugMeshLod lod,
    double? mirrorAxisX,
  }) {
    if (decorations.isEmpty) {
      return (
        vertices: Float32List(0),
        indices: Uint32List(0),
        triangleCount: 0,
      );
    }

    final verts = _Float32ListBuilder(decorations.length * 6 * 16);
    final idx = _Uint32ListBuilder(decorations.length * 32);
    final subdivide = lod != .lod0Quad1x1;
    final mirrored = mirrorAxisX != null;
    var baseVert = 0;

    for (final decor in decorations) {
      final r = decor.rect;
      if (r.width <= 0.0 || r.height <= 0.0) continue;
      final cols = subdivide ? (r.width / 10.0).ceil().clamp(2, 48) : 1;
      final rows = subdivide ? (r.height / 10.0).ceil().clamp(2, 16) : 1;
      final invCols = 1.0 / cols;
      final invRows = 1.0 / rows;
      final colR = decor.color.r;
      final colG = decor.color.g;
      final colB = decor.color.b;
      final colA = decor.color.a;

      for (var row = 0; row <= rows; row++) {
        final y = r.top + r.height * (row * invRows);
        for (var col = 0; col <= cols; col++) {
          final rawX = r.left + r.width * (col * invCols);
          final x = mirrored ? (mirrorAxisX - rawX) : rawX;
          verts.add6(x, y, colR, colG, colB, colA);
        }
      }
      idx.addGrid(baseVert, cols, rows);
      baseVert += (cols + 1) * (rows + 1);
    }

    final indices = idx.toUint32List();
    return (
      vertices: verts.toFloat32List(),
      indices: indices,
      triangleCount: indices.length ~/ 3,
    );
  }

  /// Convenience entrypoint building `LOD0` (`1x1` quad) GPU buffers.
  static SlugBuiltMesh buildLod0({
    required SlugParagraphLayout layout,
    required SlugAtlas atlas,
    required SlugPaintTable paintTable,
    required SlugSpriteAtlas spriteAtlas,
    required ui.Color inkColor,
    required int colorPaletteIndex,
    ui.Offset contentOffset = ui.Offset.zero,
    Map<(SlugGlyphKey, int), SlugColorGlyph?>? colorGlyphCache,
  }) => build(
    lod: .lod0Quad1x1,
    layout: layout,
    atlas: atlas,
    paintTable: paintTable,
    spriteAtlas: spriteAtlas,
    inkColor: inkColor,
    colorPaletteIndex: colorPaletteIndex,
    contentOffset: contentOffset,
    colorGlyphCache: colorGlyphCache,
  );

  /// Builds packed GPU buffers at subdivision [lod] for [layout] using
  /// [atlas], [paintTable], and [spriteAtlas].
  ///
  /// Interior subdivision seam vertices always carry `0.0` dilation along the
  /// interior axis (`a_dilateDir.x == 0.0` on `1..columns-1`, and
  /// `a_dilateDir.y == 0.0` on `1..rows-1`) so adjacent sub-quads stay
  /// seam-continuous without distorting `v_emCoord` interpolation.
  ///
  /// When [mirrorAxisX] is non-null, local X coordinates mirror around
  /// `mirrorAxisX * 0.5` (`x' = mirrorAxisX - x`) and `a_emBasis` /
  /// `a_paintMeta.w` adjust signs so verso text on overturned cylinder folds
  /// reads left-to-right naturally.
  static SlugBuiltMesh build({
    required SlugMeshLod lod,
    required SlugParagraphLayout layout,
    required SlugAtlas atlas,
    required SlugPaintTable paintTable,
    required SlugSpriteAtlas spriteAtlas,
    required ui.Color inkColor,
    required int colorPaletteIndex,
    ui.Offset contentOffset = ui.Offset.zero,
    double? mirrorAxisX,
    Map<(SlugGlyphKey, int), SlugColorGlyph?>? colorGlyphCache,
  }) {
    if (layout.glyphs.isEmpty) {
      return SlugBuiltMesh(
        lod: lod,
        vectorVertices: Float32List(0),
        vectorIndices: Uint32List(0),
        vectorQuadCount: 0,
        spriteVertices: Float32List(0),
        spriteIndices: Uint32List(0),
        spriteQuadCount: 0,
        glyphCount: 0,
        spriteAtlasHeightSnapshot: spriteAtlas.height,
      );
    }

    final cols = lod.columns;
    final rows = lod.rows;
    final vertsPerQuad = lod.vertexCount;
    final indicesPerQuad = lod.triangleCount * 3;
    final invCols = 1.0 / cols;
    final invRows = 1.0 / rows;
    final mirrored = mirrorAxisX != null;
    final mirrorSignX = mirrored ? -1.0 : 1.0;

    final defaultFontSize = layout.fontSize;
    final inkR = inkColor.r;
    final inkG = inkColor.g;
    final inkB = inkColor.b;
    final inkA = inkColor.a;

    final vecVerts = _Float32ListBuilder(
      layout.glyphs.length * vertsPerQuad * SlugBuiltMesh.vectorFloatsPerVertex,
    );
    final vecIdx = _Uint32ListBuilder(layout.glyphs.length * indicesPerQuad);
    var vecQuads = 0;
    var vecBaseVert = 0;

    final pendingSprites =
        <
          ({
            SlugSpriteRegion region,
            double leftX,
            double topY,
            double rightX,
            double bottomY,
            double clusterIndex,
            double pivotX,
            double pivotY,
          })
        >[];

    var visibleLayoutGlyphs = 0;

    void emitVectorQuad({
      required SlugGlyphEntry entry,
      required double glyphFontSize,
      required double signedInvFontSize,
      required double originX,
      required double originY,
      required double clusterIndex,
      required double pivotX,
      required double pivotY,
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
      final spanX = maxX - minX;
      final spanY = minY - maxY;

      final uLocalX = mirrorSignX * clipTransform.xx * glyphFontSize;
      final uLocalY = -clipTransform.yx * glyphFontSize;
      final vLocalX = mirrorSignX * clipTransform.xy * glyphFontSize;
      final vLocalY = -clipTransform.yy * glyphFontSize;

      final bScaleX = entry.bandScaleX;
      final bScaleY = entry.bandScaleY;
      final bOffX = entry.bandOffsetX;
      final bOffY = entry.bandOffsetY;
      final bOrigX = entry.bandOriginX.toDouble();
      final bOrigY = entry.bandOriginY.toDouble();
      final bCount = entry.bandCount.toDouble();
      final colsF = cols.toDouble();
      final rowsF = rows.toDouble();

      // Emit (rows + 1) x (cols + 1) shared grid vertices.
      // CRITICAL Dilation Seam Rule:
      //   dilateX == -1 ONLY at col == 0, +1 ONLY at col == cols, 0 interior.
      //   dilateY == +1 ONLY at row == 0, -1 ONLY at row == rows, 0 interior.
      for (var row = 0; row <= rows; row++) {
        final tv = row * invRows;
        final emY = maxY + spanY * tv;
        final dilateY = row == 0 ? 1.0 : (row == rows ? -1.0 : 0.0);
        final rowF = row.toDouble();

        for (var col = 0; col <= cols; col++) {
          final tu = col * invCols;
          final emX = minX + spanX * tu;
          final dilateX = col == 0 ? -1.0 : (col == cols ? 1.0 : 0.0);

          final (emojiX, emojiY) = clipTransform.transformPoint(emX, emY);
          final rawLocalX = originX + emojiX * glyphFontSize;
          final localX = mirrored ? (mirrorAxisX - rawLocalX) : rawLocalX;
          final localY = originY - emojiY * glyphFontSize;

          vecVerts.add36(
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
            signedInvFontSize,
            clusterIndex,
            pivotX,
            pivotY,
            0.0,
            col.toDouble(),
            rowF,
            colsF,
            rowsF,
          );
        }
      }

      vecIdx.addGrid(vecBaseVert, cols, rows);
      vecBaseVert += vertsPerQuad;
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

    final clusters = layout.clusters;
    for (final placed in layout.glyphs) {
      final fontSize = placed.fontSize ?? defaultFontSize;
      final invFontSize = 1.0 / fontSize;
      final signedInvFontSize = mirrorSignX * invFontSize;
      final originX = contentOffset.dx + placed.x + placed.xOffset;
      final originY = contentOffset.dy + placed.baselineY - placed.yOffset;
      final cIdx = placed.clusterIndex;
      final double rawPivotX;
      final double pivotY;
      if (cIdx >= 0 && cIdx < clusters.length) {
        final cluster = clusters[cIdx];
        rawPivotX = contentOffset.dx + 0.5 * (cluster.minX + cluster.maxX);
        pivotY = contentOffset.dy + 0.5 * (cluster.minY + cluster.maxY);
      } else {
        rawPivotX = originX + 0.5 * placed.xAdvance;
        pivotY = originY - 0.35 * fontSize;
      }
      final pivotX = mirrored ? (mirrorAxisX - rawPivotX) : rawPivotX;
      final cIdxF = cIdx.toDouble();
      final colorGlyph = resolveColorGlyph(placed);

      switch (colorGlyph) {
        case null:
          final entry = atlas.glyphs[placed.key];
          if (entry == null || entry.isEmpty) continue;
          visibleLayoutGlyphs++;
          emitVectorQuad(
            entry: entry,
            glyphFontSize: fontSize,
            signedInvFontSize: signedInvFontSize,
            originX: originX,
            originY: originY,
            clusterIndex: cIdxF,
            pivotX: pivotX,
            pivotY: pivotY,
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
              glyphFontSize: fontSize,
              signedInvFontSize: signedInvFontSize,
              originX: originX,
              originY: originY,
              clusterIndex: cIdxF,
              pivotX: pivotX,
              pivotY: pivotY,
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
                    glyphFontSize: fontSize,
                    signedInvFontSize: signedInvFontSize,
                    originX: originX,
                    originY: originY,
                    clusterIndex: cIdxF,
                    pivotX: pivotX,
                    pivotY: pivotY,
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
                    glyphFontSize: fontSize,
                    signedInvFontSize: signedInvFontSize,
                    originX: originX,
                    originY: originY,
                    clusterIndex: cIdxF,
                    pivotX: pivotX,
                    pivotY: pivotY,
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
                    glyphFontSize: fontSize,
                    signedInvFontSize: signedInvFontSize,
                    originX: originX,
                    originY: originY,
                    clusterIndex: cIdxF,
                    pivotX: pivotX,
                    pivotY: pivotY,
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
                    glyphFontSize: fontSize,
                    signedInvFontSize: signedInvFontSize,
                    originX: originX,
                    originY: originY,
                    clusterIndex: cIdxF,
                    pivotX: pivotX,
                    pivotY: pivotY,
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
              clusterIndex: cIdxF,
              pivotX: pivotX,
              pivotY: pivotY,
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
            clusterIndex: cIdxF,
            pivotX: pivotX,
            pivotY: pivotY,
          ));
      }
    }

    // Emit subdivided sprite vertices AFTER all sprites in this layout have
    // registered, so normalized v coordinates reflect the final spriteAtlas.height.
    final spriteAtlasHeight = spriteAtlas.height;
    final invAtlasW = 1.0 / spriteAtlas.width;
    final invAtlasH = 1.0 / spriteAtlasHeight;
    final spriteVerts = _Float32ListBuilder(
      pendingSprites.length *
          vertsPerQuad *
          SlugBuiltMesh.spriteFloatsPerVertex,
    );
    final spriteIdx = _Uint32ListBuilder(
      pendingSprites.length * indicesPerQuad,
    );
    var spriteBaseVert = 0;
    final colsF = cols.toDouble();
    final rowsF = rows.toDouble();

    for (final s in pendingSprites) {
      final u0 = s.region.x * invAtlasW;
      final v0 = s.region.y * invAtlasH;
      final u1 = (s.region.x + s.region.width) * invAtlasW;
      final v1 = (s.region.y + s.region.height) * invAtlasH;

      for (var row = 0; row <= rows; row++) {
        final ty = row * invRows;
        final localY = s.topY + (s.bottomY - s.topY) * ty;
        final tv = v0 + (v1 - v0) * ty;
        final rowF = row.toDouble();
        for (var col = 0; col <= cols; col++) {
          final tx = col * invCols;
          final rawLocalX = s.leftX + (s.rightX - s.leftX) * tx;
          final localX = mirrored ? (mirrorAxisX - rawLocalX) : rawLocalX;
          final tu = u0 + (u1 - u0) * tx;
          spriteVerts.add16(
            localX,
            localY,
            tu,
            tv,
            1.0,
            1.0,
            1.0,
            1.0,
            s.clusterIndex,
            s.pivotX,
            s.pivotY,
            mirrorSignX,
            col.toDouble(),
            rowF,
            colsF,
            rowsF,
          );
        }
      }

      spriteIdx.addGrid(spriteBaseVert, cols, rows);
      spriteBaseVert += vertsPerQuad;
    }

    return SlugBuiltMesh(
      lod: lod,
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
