import 'dart:math' as math;
import 'dart:typed_data';

import 'color_glyph.dart';
import 'shaping_types.dart';
import 'slug_atlas_types.dart';
import 'slug_font_face.dart';
import 'slug_glyph_key.dart';

final class _Float32Builder {
  _Float32Builder([int initialCapacity = 16384])
    : _buffer = Float32List(initialCapacity);

  Float32List _buffer;
  int _length = 0;

  int get length => _length;

  void _ensureCapacity(int additional) {
    final needed = _length + additional;
    if (needed <= _buffer.length) return;
    var nextCap = _buffer.length * 2;
    while (nextCap < needed) {
      nextCap *= 2;
    }
    final next = Float32List(nextCap);
    next.setRange(0, _length, _buffer);
    _buffer = next;
  }

  void addZeros(int count) {
    if (count <= 0) return;
    _ensureCapacity(count);
    _length += count;
  }

  void addCurvePair(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) {
    _ensureCapacity(8);
    final i = _length;
    _buffer[i + 0] = x1;
    _buffer[i + 1] = y1;
    _buffer[i + 2] = x2;
    _buffer[i + 3] = y2;
    _buffer[i + 4] = x3;
    _buffer[i + 5] = y3;
    _buffer[i + 6] = 0.0;
    _buffer[i + 7] = 0.0;
    _length = i + 8;
  }

  void copyInto(Float32List target) {
    target.setRange(0, _length, _buffer);
  }
}

final class _Uint8Builder {
  _Uint8Builder([int initialCapacity = 16384])
    : _buffer = Uint8List(initialCapacity);

  Uint8List _buffer;
  int _length = 0;

  int get length => _length;

  void _ensureCapacity(int additional) {
    final needed = _length + additional;
    if (needed <= _buffer.length) return;
    var nextCap = _buffer.length * 2;
    while (nextCap < needed) {
      nextCap *= 2;
    }
    final next = Uint8List(nextCap);
    next.setRange(0, _length, _buffer);
    _buffer = next;
  }

  int reserveZeros(int count) {
    final start = _length;
    if (count > 0) {
      _ensureCapacity(count);
      _length += count;
    }
    return start;
  }

  void addUint16Pair(int first, int second) {
    _ensureCapacity(4);
    final i = _length;
    _buffer[i + 0] = first & 0xFF;
    _buffer[i + 1] = (first >> 8) & 0xFF;
    _buffer[i + 2] = second & 0xFF;
    _buffer[i + 3] = (second >> 8) & 0xFF;
    _length = i + 4;
  }

  void setUint16Pair(int byteOffset, int first, int second) {
    _buffer[byteOffset + 0] = first & 0xFF;
    _buffer[byteOffset + 1] = (first >> 8) & 0xFF;
    _buffer[byteOffset + 2] = second & 0xFF;
    _buffer[byteOffset + 3] = (second >> 8) & 0xFF;
  }

  void copyInto(Uint8List target) {
    target.setRange(0, _length, _buffer);
  }
}

/// Incremental multi-face Slug atlas builder that appends newly discovered
/// glyphs across primary, fallback, variable-weight, and `COLR` faces while
/// tracking dirty texture row ranges for partial GPU uploads.
final class SlugAtlasAccumulator {
  /// Creates an empty accumulator configured with [bandCount] bands per glyph.
  ///
  /// Throws an [ArgumentError] if [bandCount] is outside `1..64`.
  SlugAtlasAccumulator({this.bandCount = kSlugDefaultBandCount}) {
    if (bandCount < 1 || bandCount > 64) {
      throw ArgumentError.value(bandCount, 'bandCount', 'Must be in 1..64.');
    }
  }

  /// Number of horizontal (and vertical) bands generated per glyph.
  final int bandCount;

  static const double _bboxPadding = 1.0 / 1024.0;
  static const double _bandEpsilon = 1e-6;

  final Map<SlugGlyphKey, SlugGlyphEntry> _entries = {};
  final _Float32Builder _curveTexels = _Float32Builder(32768);
  final _Uint8Builder _bandTexels = _Uint8Builder(32768);

  int _curveTexelCursor = 0; // Always even (2 texels per curve).
  int _bandTexelCursor = 0;
  int _curveTexHeight = 1;
  int _bandTexHeight = 1;
  int _totalCurves = 0;

  /// Whether [key] has already been baked into this accumulator.
  bool contains(SlugGlyphKey key) => _entries.containsKey(key);

  /// Appends any unbaked glyph IDs from [font] (keyed by `(font.faceId, id)`)
  /// and returns the [SlugAtlasDelta] dirty row ranges for GPU sub-upload.
  ///
  /// When a glyph is a `COLRv0` or `COLRv1` vector color glyph, all referenced
  /// vector layer/clip sub-glyph contours from [font] are automatically baked
  /// into this accumulator alongside the base key.
  ///
  /// Returns [SlugAtlasDelta.empty] if every requested glyph (and its color
  /// sub-glyphs, if any) has already been baked.
  SlugAtlasDelta append(SlugFontFace font, Iterable<int> glyphIds) {
    final expanded = _expandWithColorSubGlyphs(font, glyphIds);
    return _appendRawGlyphIds(font, expanded);
  }

  /// Explicitly bakes every vector contour [SlugGlyphKey] referenced by an
  /// already-extracted [colorGlyph] belonging to [font].
  ///
  /// Returns [SlugAtlasDelta.empty] for [SlugBitmapGlyph] or when all
  /// referenced contours are already present in this accumulator.
  SlugAtlasDelta appendColorGlyph(
    SlugFontFace font,
    SlugColorGlyph colorGlyph,
  ) {
    if (colorGlyph.baseKey.faceId != font.faceId) {
      throw ArgumentError(
        'colorGlyph faceId (${colorGlyph.baseKey.faceId}) does not match '
        'font.faceId (${font.faceId}).',
      );
    }
    final subGlyphIds = <int>[];
    _collectColorGlyphIds(colorGlyph, subGlyphIds);
    if (subGlyphIds.isEmpty) {
      return SlugAtlasDelta.empty;
    }
    return _appendRawGlyphIds(font, subGlyphIds);
  }

  /// Returns an immutable [SlugAtlas] view of all glyphs baked so far.
  SlugAtlas snapshot() {
    final curveBuffer = Float32List(kSlugAtlasWidth * _curveTexHeight * 4);
    _curveTexels.copyInto(curveBuffer);

    final bandBuffer = Uint8List(kSlugAtlasWidth * _bandTexHeight * 4);
    _bandTexels.copyInto(bandBuffer);

    return SlugAtlas(
      glyphs: Map<SlugGlyphKey, SlugGlyphEntry>.unmodifiable(
        Map<SlugGlyphKey, SlugGlyphEntry>.of(_entries),
      ),
      curveData: curveBuffer,
      curveTexWidth: kSlugAtlasWidth,
      curveTexHeight: _curveTexHeight,
      bandData: bandBuffer,
      bandTexWidth: kSlugAtlasWidth,
      bandTexHeight: _bandTexHeight,
      totalCurves: _totalCurves,
      bandCount: bandCount,
    );
  }

  List<int> _expandWithColorSubGlyphs(
    SlugFontFace font,
    Iterable<int> glyphIds,
  ) {
    final result = <int>[];
    final seenInBatch = <int>{};

    void addCandidate(int glyphId) {
      if (!seenInBatch.add(glyphId)) {
        return;
      }
      result.add(glyphId);
    }

    for (final glyphId in glyphIds) {
      final key = SlugGlyphKey(font.faceId, glyphId);
      if (_entries.containsKey(key) && seenInBatch.contains(glyphId)) {
        continue;
      }
      addCandidate(glyphId);

      final fmt = font.colorGlyphFormat(glyphId);
      if (fmt == .colrV0Layers || fmt == .colrV1PaintGraph) {
        final colorGlyph = font.extractColorGlyph(glyphId);
        if (colorGlyph != null) {
          final subIds = <int>[];
          _collectColorGlyphIds(colorGlyph, subIds);
          for (final subId in subIds) {
            addCandidate(subId);
          }
        }
      }
    }
    return result;
  }

  static void _collectColorGlyphIds(SlugColorGlyph colorGlyph, List<int> out) {
    switch (colorGlyph) {
      case SlugColrV0Glyph(:final layers):
        for (final layer in layers) {
          out.add(layer.glyphKey.glyphId);
        }
      case SlugColrV1Glyph(:final paints):
        for (final paint in paints) {
          _collectColrV1PaintGlyphIds(paint, out);
        }
      case SlugBitmapGlyph():
        break;
    }
  }

  static void _collectColrV1PaintGlyphIds(
    SlugColrV1Paint paint,
    List<int> out,
  ) {
    switch (paint) {
      case SlugColrV1SolidPaint(:final glyphKey, :final isClippedToGlyph):
        if (isClippedToGlyph) out.add(glyphKey.glyphId);
      case SlugColrV1LinearGradientPaint(
        :final glyphKey,
        :final isClippedToGlyph,
      ):
        if (isClippedToGlyph) out.add(glyphKey.glyphId);
      case SlugColrV1RadialGradientPaint(
        :final glyphKey,
        :final isClippedToGlyph,
      ):
        if (isClippedToGlyph) out.add(glyphKey.glyphId);
      case SlugColrV1SweepGradientPaint(
        :final glyphKey,
        :final isClippedToGlyph,
      ):
        if (isClippedToGlyph) out.add(glyphKey.glyphId);
      case SlugColrV1CompositePaint(:final source, :final backdrop):
        _collectColrV1PaintGlyphIds(backdrop, out);
        _collectColrV1PaintGlyphIds(source, out);
    }
  }

  SlugAtlasDelta _appendRawGlyphIds(SlugFontFace font, Iterable<int> glyphIds) {
    final addedKeys = <SlugGlyphKey>[];
    final prevCurveHeight = _curveTexHeight;
    final prevBandHeight = _bandTexHeight;

    int? minCurveRow;
    var maxCurveRow = -1;
    int? minBandRow;
    var maxBandRow = -1;

    for (final glyphId in glyphIds) {
      final key = SlugGlyphKey(font.faceId, glyphId);
      if (_entries.containsKey(key)) {
        continue;
      }

      final outline = font.extractOutline(glyphId);
      if (outline.isEmpty) {
        _entries[key] = _emptyGlyphEntry(key);
        addedKeys.add(key);
        continue;
      }

      final baked = _bakeGlyph(key: key, outline: outline);
      _entries[key] = baked.entry;
      addedKeys.add(key);
      _totalCurves += outline.curves.length;

      minCurveRow = minCurveRow == null
          ? baked.firstCurveRow
          : math.min(minCurveRow, baked.firstCurveRow);
      maxCurveRow = math.max(maxCurveRow, baked.lastCurveRow);

      minBandRow = minBandRow == null
          ? baked.firstBandRow
          : math.min(minBandRow, baked.firstBandRow);
      maxBandRow = math.max(maxBandRow, baked.lastBandRow);
    }

    if (addedKeys.isEmpty) {
      return SlugAtlasDelta.empty;
    }

    final neededCurveHeight = math.max(
      1,
      (_curveTexelCursor + kSlugAtlasWidth - 1) ~/ kSlugAtlasWidth,
    );
    final neededBandHeight = math.max(
      1,
      (_bandTexelCursor + kSlugAtlasWidth - 1) ~/ kSlugAtlasWidth,
    );

    final curveResized = neededCurveHeight > prevCurveHeight;
    final bandResized = neededBandHeight > prevBandHeight;
    if (curveResized) {
      _curveTexHeight = neededCurveHeight;
    }
    if (bandResized) {
      _bandTexHeight = neededBandHeight;
    }

    return SlugAtlasDelta(
      startCurveRow: minCurveRow ?? 0,
      endCurveRow: minCurveRow == null ? 0 : maxCurveRow + 1,
      startBandRow: minBandRow ?? 0,
      endBandRow: minBandRow == null ? 0 : maxBandRow + 1,
      addedKeys: List<SlugGlyphKey>.unmodifiable(addedKeys),
      curveTextureResized: curveResized,
      bandTextureResized: bandResized,
    );
  }

  SlugGlyphEntry _emptyGlyphEntry(SlugGlyphKey key) {
    return SlugGlyphEntry(
      key: key,
      minX: 0.0,
      minY: 0.0,
      maxX: 0.0,
      maxY: 0.0,
      bandOriginX: 0,
      bandOriginY: 0,
      bandCount: bandCount,
      bandScaleX: 0.0,
      bandScaleY: 0.0,
      bandOffsetX: 0.0,
      bandOffsetY: 0.0,
      curveCount: 0,
    );
  }

  ({
    SlugGlyphEntry entry,
    int firstCurveRow,
    int lastCurveRow,
    int firstBandRow,
    int lastBandRow,
  })
  _bakeGlyph({
    required SlugGlyphKey key,
    required SlugGlyphOutline outline,
  }) {
    final minX = outline.minX - _bboxPadding;
    final minY = outline.minY - _bboxPadding;
    final maxX = outline.maxX + _bboxPadding;
    final maxY = outline.maxY + _bboxPadding;
    final spanX = math.max(maxX - minX, 1e-5);
    final spanY = math.max(maxY - minY, 1e-5);

    final bandScaleX = bandCount / spanX;
    final bandScaleY = bandCount / spanY;
    final bandOffsetX = -minX * bandScaleX;
    final bandOffsetY = -minY * bandScaleY;

    // 1. Emit all curves for this glyph (2 texels per curve, never straddling
    //    a 4096-texel row boundary).
    final curves = outline.curves;
    final curveCoords = List<(int, int)>.filled(curves.length, (0, 0));
    var firstCurveRow = -1;

    for (var i = 0; i < curves.length; i++) {
      final col = _curveTexelCursor & (kSlugAtlasWidth - 1);
      if (col + 2 > kSlugAtlasWidth) {
        final pad = kSlugAtlasWidth - col;
        _curveTexels.addZeros(pad * 4);
        _curveTexelCursor += pad;
      }
      final cx = _curveTexelCursor & (kSlugAtlasWidth - 1);
      final cy = _curveTexelCursor >> 12;
      if (firstCurveRow < 0) {
        firstCurveRow = cy;
      }
      curveCoords[i] = (cx, cy);

      final c = curves[i];
      _curveTexels.addCurvePair(c.x1, c.y1, c.x2, c.y2, c.x3, c.y3);
      _curveTexelCursor += 2;
    }
    final lastCurveRow = (_curveTexelCursor - 1) >> 12;

    // 2. Slice into horizontal and vertical bands, sorted descending by max.
    final (hBands, vBands) = _sliceAndSortBands(
      curves: curves,
      minX: minX,
      minY: minY,
      spanX: spanX,
      spanY: spanY,
    );

    // 3. Pack band headers + curve-location lists without straddling row wrap
    //    for the glyph's 2*bandCount header block.
    final headerCount = bandCount * 2;
    final bandCol = _bandTexelCursor & (kSlugAtlasWidth - 1);
    if (bandCol + headerCount > kSlugAtlasWidth) {
      final pad = kSlugAtlasWidth - bandCol;
      _bandTexels.reserveZeros(pad * 4);
      _bandTexelCursor += pad;
    }

    final glyphBandOrigin = _bandTexelCursor;
    final bandOriginX = glyphBandOrigin & (kSlugAtlasWidth - 1);
    final bandOriginY = glyphBandOrigin >> 12;

    final headerByteStart = _bandTexels.reserveZeros(headerCount * 4);
    _bandTexelCursor += headerCount;

    _emitBands(
      key: key,
      headerByteStart: headerByteStart,
      glyphBandOrigin: glyphBandOrigin,
      curveCoords: curveCoords,
      hBands: hBands,
      vBands: vBands,
    );
    final lastBandRow = (_bandTexelCursor - 1) >> 12;

    final entry = SlugGlyphEntry(
      key: key,
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
      bandOriginX: bandOriginX,
      bandOriginY: bandOriginY,
      bandCount: bandCount,
      bandScaleX: bandScaleX,
      bandScaleY: bandScaleY,
      bandOffsetX: bandOffsetX,
      bandOffsetY: bandOffsetY,
      curveCount: curves.length,
    );

    return (
      entry: entry,
      firstCurveRow: firstCurveRow,
      lastCurveRow: lastCurveRow,
      firstBandRow: bandOriginY,
      lastBandRow: lastBandRow,
    );
  }

  (List<List<int>>, List<List<int>>) _sliceAndSortBands({
    required List<SlugQuadraticBezier> curves,
    required double minX,
    required double minY,
    required double spanX,
    required double spanY,
  }) {
    final hBands = List<List<int>>.generate(bandCount, (_) => <int>[]);
    final vBands = List<List<int>>.generate(bandCount, (_) => <int>[]);
    final hStep = spanY / bandCount;
    final vStep = spanX / bandCount;

    for (var i = 0; i < curves.length; i++) {
      final c = curves[i];
      if (!c.isHorizontal) {
        final bMin = ((c.minY - _bandEpsilon - minY) / hStep).floor().clamp(
          0,
          bandCount - 1,
        );
        final bMax = ((c.maxY + _bandEpsilon - minY) / hStep).floor().clamp(
          0,
          bandCount - 1,
        );
        for (var b = bMin; b <= bMax; b++) {
          hBands[b].add(i);
        }
      }
      if (!c.isVertical) {
        final bMin = ((c.minX - _bandEpsilon - minX) / vStep).floor().clamp(
          0,
          bandCount - 1,
        );
        final bMax = ((c.maxX + _bandEpsilon - minX) / vStep).floor().clamp(
          0,
          bandCount - 1,
        );
        for (var b = bMin; b <= bMax; b++) {
          vBands[b].add(i);
        }
      }
    }

    for (final band in hBands) {
      band.sort((a, b) => curves[b].maxX.compareTo(curves[a].maxX));
    }
    for (final band in vBands) {
      band.sort((a, b) => curves[b].maxY.compareTo(curves[a].maxY));
    }
    return (hBands, vBands);
  }

  void _emitBands({
    required SlugGlyphKey key,
    required int headerByteStart,
    required int glyphBandOrigin,
    required List<(int, int)> curveCoords,
    required List<List<int>> hBands,
    required List<List<int>> vBands,
  }) {
    void emitOne(int headerIndex, List<int> curveIndices) {
      final relOffset = _bandTexelCursor - glyphBandOrigin;
      if (curveIndices.length > 0xFFFF || relOffset > 0xFFFF) {
        throw StateError(
          'Band metadata overflow for ${key.describe()}: '
          'count=${curveIndices.length}, offset=$relOffset',
        );
      }
      _bandTexels.setUint16Pair(
        headerByteStart + headerIndex * 4,
        curveIndices.length,
        relOffset,
      );
      for (final ci in curveIndices) {
        final (cx, cy) = curveCoords[ci];
        _bandTexels.addUint16Pair(cx, cy);
        _bandTexelCursor++;
      }
    }

    for (var b = 0; b < bandCount; b++) {
      emitOne(b, hBands[b]);
    }
    for (var b = 0; b < bandCount; b++) {
      emitOne(bandCount + b, vBands[b]);
    }
  }
}

/// Bakes quadratic Bezier outlines extracted from one or more [SlugFontFace]s
/// into 4096-wide Lengyel Slug curve (`RGBA32F`) and band (`RGBA8`) textures.
final class SlugAtlasBaker {
  /// Creates a baker using [bandCount] horizontal and vertical bands per glyph.
  ///
  /// Throws an [ArgumentError] if [bandCount] is outside `1..64`.
  SlugAtlasBaker({this.bandCount = kSlugDefaultBandCount}) {
    if (bandCount < 1 || bandCount > 64) {
      throw ArgumentError.value(bandCount, 'bandCount', 'Must be in 1..64.');
    }
  }

  /// Number of horizontal (and vertical) bands generated per glyph.
  final int bandCount;

  /// Creates a stateful [SlugAtlasAccumulator] for incremental multi-face
  /// glyph appending and dirty-row GPU sub-uploads.
  SlugAtlasAccumulator createAccumulator() {
    return SlugAtlasAccumulator(bandCount: bandCount);
  }

  /// Convenience batch entrypoint that bakes every unique glyph ID in
  /// [glyphIds] from [font] into a fresh [SlugAtlas].
  SlugAtlas bake(SlugFontFace font, Iterable<int> glyphIds) {
    final accumulator = createAccumulator();
    accumulator.append(font, glyphIds);
    return accumulator.snapshot();
  }

  /// Convenience batch entrypoint that bakes glyphs from multiple [batches]
  /// (primary, fallback, emoji, or variation faces) into one shared [SlugAtlas].
  SlugAtlas bakeMultiFace(
    Iterable<({SlugFontFace font, Iterable<int> glyphIds})> batches,
  ) {
    final accumulator = createAccumulator();
    for (final batch in batches) {
      accumulator.append(batch.font, batch.glyphIds);
    }
    return accumulator.snapshot();
  }
}
