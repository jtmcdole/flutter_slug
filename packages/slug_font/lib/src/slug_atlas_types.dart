import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'slug_glyph_key.dart';

/// Fixed width in texels required by Slug's 12-bit row-wrapping shader math.
const int kSlugAtlasWidth = 4096;

/// Default number of horizontal and vertical bands baked per glyph.
const int kSlugDefaultBandCount = 16;

/// Metadata for a single glyph packed into a [SlugAtlas].
@immutable
final class SlugGlyphEntry {
  /// Creates a baked glyph metadata entry keyed by [key].
  const SlugGlyphEntry({
    required this.key,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
    required this.bandOriginX,
    required this.bandOriginY,
    required this.bandCount,
    required this.bandScaleX,
    required this.bandScaleY,
    required this.bandOffsetX,
    required this.bandOffsetY,
    required this.curveCount,
  });

  /// Composite `(faceId, glyphId)` key uniquely identifying this glyph.
  final SlugGlyphKey key;

  /// Font face identifier unpacked from [key].
  int get faceId => key.faceId;

  /// OpenType glyph identifier unpacked from [key].
  int get glyphId => key.glyphId;

  /// Padded em-space bounding box minimum X.
  final double minX;

  /// Padded em-space bounding box minimum Y.
  final double minY;

  /// Padded em-space bounding box maximum X.
  final double maxX;

  /// Padded em-space bounding box maximum Y.
  final double maxY;

  /// Origin texel X in `u_bandTex` where this glyph's band headers begin.
  final int bandOriginX;

  /// Origin texel Y in `u_bandTex` where this glyph's band headers begin.
  final int bandOriginY;

  /// Number of horizontal (and vertical) bands for this glyph.
  final int bandCount;

  /// Em-space to vertical-band index scale factor.
  final double bandScaleX;

  /// Em-space to horizontal-band index scale factor.
  final double bandScaleY;

  /// Em-space to vertical-band index offset.
  final double bandOffsetX;

  /// Em-space to horizontal-band index offset.
  final double bandOffsetY;

  /// Number of quadratic Bezier curves baked for this glyph.
  final int curveCount;

  /// Whether this glyph contains no drawable curves.
  bool get isEmpty => curveCount == 0;
}

/// Dirty row ranges produced when appending new glyphs to a [SlugAtlas].
///
/// GPU backends use these half-open row intervals `[start, end)` to perform
/// partial `copyBufferToTexture` / `texSubImage2D` uploads without re-uploading
/// unchanged atlas rows.
@immutable
final class SlugAtlasDelta {
  /// Creates an atlas delta describing newly appended glyphs and dirty rows.
  const SlugAtlasDelta({
    required this.startCurveRow,
    required this.endCurveRow,
    required this.startBandRow,
    required this.endBandRow,
    required this.addedKeys,
    this.curveTextureResized = false,
    this.bandTextureResized = false,
  }) : assert(startCurveRow >= 0, 'startCurveRow must be non-negative.'),
       assert(
         endCurveRow >= startCurveRow,
         'endCurveRow must be >= startCurveRow.',
       ),
       assert(startBandRow >= 0, 'startBandRow must be non-negative.'),
       assert(
         endBandRow >= startBandRow,
         'endBandRow must be >= startBandRow.',
       );

  /// No-op delta returned when every requested glyph was already baked.
  static const SlugAtlasDelta empty = SlugAtlasDelta(
    startCurveRow: 0,
    endCurveRow: 0,
    startBandRow: 0,
    endBandRow: 0,
    addedKeys: [],
  );

  /// First modified row (inclusive) in `u_curveTex`.
  final int startCurveRow;

  /// End modified row (exclusive) in `u_curveTex`.
  final int endCurveRow;

  /// First modified row (inclusive) in `u_bandTex`.
  final int startBandRow;

  /// End modified row (exclusive) in `u_bandTex`.
  final int endBandRow;

  /// Newly added composite glyph keys included in this delta.
  final List<SlugGlyphKey> addedKeys;

  /// Whether `u_curveTex` height grew and requires GPU texture reallocation.
  final bool curveTextureResized;

  /// Whether `u_bandTex` height grew and requires GPU texture reallocation.
  final bool bandTextureResized;

  /// Number of dirty rows in `u_curveTex`.
  int get dirtyCurveRowCount => endCurveRow - startCurveRow;

  /// Number of dirty rows in `u_bandTex`.
  int get dirtyBandRowCount => endBandRow - startBandRow;

  /// Whether no new glyphs were added.
  bool get isEmpty => addedKeys.isEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SlugAtlasDelta ||
        other.startCurveRow != startCurveRow ||
        other.endCurveRow != endCurveRow ||
        other.startBandRow != startBandRow ||
        other.endBandRow != endBandRow ||
        other.curveTextureResized != curveTextureResized ||
        other.bandTextureResized != bandTextureResized ||
        other.addedKeys.length != addedKeys.length) {
      return false;
    }
    for (var i = 0; i < addedKeys.length; i++) {
      if (other.addedKeys[i] != addedKeys[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    startCurveRow,
    endCurveRow,
    startBandRow,
    endBandRow,
    curveTextureResized,
    bandTextureResized,
    Object.hashAll(addedKeys),
  );
}

/// GPU-ready packed Lengyel Slug curve and band atlas textures keyed across
/// multiple font faces and variable-font instances.
@immutable
final class SlugAtlas {
  /// Creates a packed Slug atlas.
  const SlugAtlas({
    required this.glyphs,
    required this.curveData,
    required this.curveTexWidth,
    required this.curveTexHeight,
    required this.bandData,
    required this.bandTexWidth,
    required this.bandTexHeight,
    required this.totalCurves,
    required this.bandCount,
  });

  /// Map from composite `(faceId, glyphId)` [SlugGlyphKey] to [SlugGlyphEntry].
  final Map<SlugGlyphKey, SlugGlyphEntry> glyphs;

  /// `RGBA32F` texels (`4 * curveTexWidth * curveTexHeight` floats).
  ///
  /// Each curve occupies two consecutive texels on the same row:
  /// `(x1, y1, x2, y2)` and `(x3, y3, 0, 0)`.
  final Float32List curveData;

  /// Width in texels of [curveData] (`4096`).
  final int curveTexWidth;

  /// Height in texels of [curveData].
  final int curveTexHeight;

  /// `RGBA8` UNorm texels (`4 * bandTexWidth * bandTexHeight` bytes).
  ///
  /// Each texel packs two little-endian `uint16` values (`R | G<<8, B | A<<8`).
  final Uint8List bandData;

  /// Width in texels of [bandData] (`4096`).
  final int bandTexWidth;

  /// Height in texels of [bandData].
  final int bandTexHeight;

  /// Total number of quadratic Bezier curves packed across all glyphs.
  final int totalCurves;

  /// Number of horizontal (and vertical) bands per glyph.
  final int bandCount;

  /// Number of glyphs recorded in [glyphs].
  int get glyphCount => glyphs.length;
}
