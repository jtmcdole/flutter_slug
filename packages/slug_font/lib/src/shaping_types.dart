import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'font_features.dart';
import 'open_type_tag.dart';

/// Text direction passed to HarfBuzz shaping.
enum SlugTextDirection {
  /// Lets HarfBuzz infer direction from the text segment properties.
  auto,

  /// Left-to-right horizontal text.
  ltr,

  /// Right-to-left horizontal text.
  rtl,

  /// Top-to-bottom vertical text.
  ttb,

  /// Bottom-to-top vertical text.
  btt,
}

/// Strongly-typed shaping configuration for a single text run.
@immutable
final class SlugShapingOptions {
  /// Creates shaping options with optional script, language, and feature flags.
  const SlugShapingOptions({
    this.direction = .auto,
    this.script,
    this.language,
    this.features = const SlugFontFeatures(),
  });

  /// Shaping direction (`auto` defers to HarfBuzz segment inference).
  final SlugTextDirection direction;

  /// Optional ISO 15924 script tag (for example `OpenTypeTag.latn`).
  final OpenTypeTag? script;

  /// Optional BCP 47 language tag (for example `'en-US'` or `'tr'`).
  final String? language;

  /// OpenType features applied during shaping.
  final SlugFontFeatures features;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugShapingOptions &&
            other.direction == direction &&
            other.script == script &&
            other.language == language &&
            other.features == features);
  }

  @override
  int get hashCode => Object.hash(direction, script, language, features);
}

/// Horizontal font metrics normalized in em units (Y-up).
@immutable
final class SlugFontMetrics {
  /// Creates normalized font metrics.
  const SlugFontMetrics({
    required this.upem,
    required this.ascender,
    required this.descender,
    required this.lineGap,
  }) : assert(upem > 0, 'Units per em must be positive.');

  /// Font design units per em (`head.unitsPerEm`).
  final int upem;

  /// Typographic ascender in em units (positive).
  final double ascender;

  /// Typographic descender in em units (typically negative).
  final double descender;

  /// Extra leading in em units.
  final double lineGap;

  /// Total default line advance in em units (`ascender - descender + lineGap`).
  double get lineHeight => ascender - descender + lineGap;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugFontMetrics &&
            other.upem == upem &&
            other.ascender == ascender &&
            other.descender == descender &&
            other.lineGap == lineGap);
  }

  @override
  int get hashCode => Object.hash(upem, ascender, descender, lineGap);
}

/// A single positioned glyph returned by HarfBuzz in normalized em units.
@immutable
final class SlugShapedGlyph {
  /// Creates a shaped glyph record.
  const SlugShapedGlyph({
    required this.glyphId,
    required this.cluster,
    required this.xAdvance,
    required this.yAdvance,
    required this.xOffset,
    required this.yOffset,
  });

  /// Font-specific glyph index (`hb_glyph_info_t.codepoint`).
  final int glyphId;

  /// Source Dart UTF-16 code-unit cluster offset (converted from HarfBuzz UTF-8
  /// `hb_glyph_info_t.cluster` offsets so surrogate pairs and non-ASCII text
  /// align directly with Dart `String` indexing across IO and Web).
  final int cluster;

  /// Horizontal pen advance in em units.
  final double xAdvance;

  /// Vertical pen advance in em units.
  final double yAdvance;

  /// Horizontal placement offset from the current pen in em units.
  final double xOffset;

  /// Vertical placement offset from the current pen in em units (Y-up).
  final double yOffset;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugShapedGlyph &&
            other.glyphId == glyphId &&
            other.cluster == cluster &&
            other.xAdvance == xAdvance &&
            other.yAdvance == yAdvance &&
            other.xOffset == xOffset &&
            other.yOffset == yOffset);
  }

  @override
  int get hashCode =>
      Object.hash(glyphId, cluster, xAdvance, yAdvance, xOffset, yOffset);
}

/// A quadratic Bezier curve in normalized font em-space (Y-up).
@immutable
final class SlugQuadraticBezier {
  /// Creates a quadratic Bezier with endpoints `(x1, y1)` and `(x3, y3)` and
  /// control point `(x2, y2)`.
  const SlugQuadraticBezier(
    this.x1,
    this.y1,
    this.x2,
    this.y2,
    this.x3,
    this.y3,
  );

  /// Start point X coordinate in em units.
  final double x1;

  /// Start point Y coordinate in em units.
  final double y1;

  /// Off-curve control point X coordinate in em units.
  final double x2;

  /// Off-curve control point Y coordinate in em units.
  final double y2;

  /// End point X coordinate in em units.
  final double x3;

  /// End point Y coordinate in em units.
  final double y3;

  /// Minimum X across all three control points.
  double get minX => math.min(x1, math.min(x2, x3));

  /// Maximum X across all three control points.
  double get maxX => math.max(x1, math.max(x2, x3));

  /// Minimum Y across all three control points.
  double get minY => math.min(y1, math.min(y2, y3));

  /// Maximum Y across all three control points.
  double get maxY => math.max(y1, math.max(y2, y3));

  /// Whether all three control points share the same Y coordinate.
  bool get isHorizontal => y1 == y2 && y2 == y3;

  /// Whether all three control points share the same X coordinate.
  bool get isVertical => x1 == x2 && x2 == x3;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugQuadraticBezier &&
            other.x1 == x1 &&
            other.y1 == y1 &&
            other.x2 == x2 &&
            other.y2 == y2 &&
            other.x3 == x3 &&
            other.y3 == y3);
  }

  @override
  int get hashCode => Object.hash(x1, y1, x2, y2, x3, y3);
}

/// Extracted quadratic Bezier contours and bounds for a single glyph ID.
@immutable
final class SlugGlyphOutline {
  /// Creates a glyph outline from precomputed [curves] and em-space bounds.
  const SlugGlyphOutline({
    required this.glyphId,
    required this.curves,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
  });

  /// Creates an empty outline (for whitespace or non-marking glyphs).
  const SlugGlyphOutline.empty(this.glyphId)
    : curves = const [],
      minX = 0.0,
      minY = 0.0,
      maxX = 0.0,
      maxY = 0.0;

  /// Glyph identifier within its font face.
  final int glyphId;

  /// Quadratic Bezier curves forming the closed contours of this glyph.
  final List<SlugQuadraticBezier> curves;

  /// Em-space bounding box minimum X.
  final double minX;

  /// Em-space bounding box minimum Y.
  final double minY;

  /// Em-space bounding box maximum X.
  final double maxX;

  /// Em-space bounding box maximum Y.
  final double maxY;

  /// Whether this glyph has no drawable curves.
  bool get isEmpty => curves.isEmpty;
}
