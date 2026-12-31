import 'dart:typed_data';

import 'package:meta/meta.dart';

/// Fixed width in texels required by Slug's 12-bit row-wrapping shader math.
const int kSlugAtlasWidth = 4096;

/// Default number of horizontal and vertical bands baked per glyph.
const int kSlugDefaultBandCount = 16;

/// Metadata for a single glyph packed into a [SlugAtlas].
@immutable
final class SlugGlyphEntry {
  /// Creates a baked glyph metadata entry.
  const SlugGlyphEntry({
    required this.glyphId,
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

  /// Glyph identifier within its font face.
  final int glyphId;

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

/// GPU-ready packed Lengyel Slug curve and band atlas textures.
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

  /// Map from HarfBuzz glyph ID to baked [SlugGlyphEntry].
  final Map<int, SlugGlyphEntry> glyphs;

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
