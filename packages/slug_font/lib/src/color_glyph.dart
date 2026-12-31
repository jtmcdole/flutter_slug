import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'slug_glyph_key.dart';

/// Rendering representation available for an OpenType glyph.
enum SlugColorGlyphFormat {
  /// Standard monochrome vector outline (`glyf`/`CFF`) rendered via Slug.
  monochromeOutline,

  /// Multi-layer flat-colored vector glyph (`COLR` v0 + `CPAL`).
  colrV0Layers,

  /// Paint-graph color vector glyph with gradients and compositing (`COLR` v1).
  colrV1PaintGraph,

  /// Embedded PNG bitmap color glyph fallback (`sbix` or `CBDT`/`CBLC`).
  bitmapPng,
}

/// Pure-Dart 8-bit sRGB RGBA color used by `slug_font` without `dart:ui`.
@immutable
final class SlugRgbaColor {
  /// Creates an RGBA color with channel values in `0..255`.
  const SlugRgbaColor(this.r, this.g, this.b, [this.a = 255])
    : assert(r >= 0 && r <= 255, 'r must be in 0..255.'),
      assert(g >= 0 && g <= 255, 'g must be in 0..255.'),
      assert(b >= 0 && b <= 255, 'b must be in 0..255.'),
      assert(a >= 0 && a <= 255, 'a must be in 0..255.');

  /// Red channel (`0..255`).
  final int r;

  /// Green channel (`0..255`).
  final int g;

  /// Blue channel (`0..255`).
  final int b;

  /// Alpha channel (`0..255`).
  final int a;

  /// Packed `0xAARRGGBB` integer matching Flutter's `Color.value` layout.
  int get argb32 => (a << 24) | (r << 16) | (g << 8) | b;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugRgbaColor &&
            other.r == r &&
            other.g == g &&
            other.b == b &&
            other.a == a);
  }

  @override
  int get hashCode => Object.hash(r, g, b, a);

  @override
  String toString() => 'SlugRgbaColor($r, $g, $b, $a)';
}

/// Single vector layer inside a `COLRv0` color glyph.
@immutable
final class SlugColorLayer {
  /// Creates a vector color layer referencing [glyphKey] in the Slug atlas.
  const SlugColorLayer({
    required this.glyphKey,
    this.color,
    this.useForegroundColor = false,
  }) : assert(
         useForegroundColor || color != null,
         'Non-foreground layers must specify a CPAL color.',
       );

  /// Composite `(faceId, glyphId)` for this layer's vector contour.
  final SlugGlyphKey glyphKey;

  /// Resolved `CPAL` palette color, or `null` when [useForegroundColor] is set.
  final SlugRgbaColor? color;

  /// Whether this layer inherits the caller's ink color (`CPAL` index `0xFFFF`).
  final bool useForegroundColor;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugColorLayer &&
            other.glyphKey == glyphKey &&
            other.color == color &&
            other.useForegroundColor == useForegroundColor);
  }

  @override
  int get hashCode => Object.hash(glyphKey, color, useForegroundColor);
}

/// Gradient stop inside a `COLRv1` paint node.
@immutable
final class SlugColorStop {
  /// Creates a normalized gradient stop.
  const SlugColorStop({
    required this.offset,
    required this.color,
    this.alpha = 1.0,
  }) : assert(alpha >= 0.0 && alpha <= 1.0, 'alpha must be in 0.0..1.0.');

  /// Stop position along the gradient line/circle/sweep.
  final double offset;

  /// Stop color from the active `CPAL` palette.
  final SlugRgbaColor color;

  /// Stop alpha multiplier in `0.0..1.0`.
  final double alpha;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugColorStop &&
            other.offset == offset &&
            other.color == color &&
            other.alpha == alpha);
  }

  @override
  int get hashCode => Object.hash(offset, color, alpha);
}

/// Gradient extend mode for `COLRv1` linear, radial, and sweep gradients.
enum SlugGradientExtend {
  /// Clamp edge stop color outside `[0, 1]`.
  pad,

  /// Repeat gradient cyclically.
  repeat,

  /// Mirror gradient cyclically.
  reflect,
}

/// Porter-Duff and blend composite modes defined by OpenType `COLRv1`.
enum SlugCompositeMode {
  /// Standard source-over alpha compositing.
  srcOver,

  /// Destination-over compositing.
  destOver,

  /// Source-in masking.
  srcIn,

  /// Source-out masking.
  srcOut,

  /// Source-atop compositing.
  srcAtop,

  /// Additive light blending.
  plus,

  /// Screen blending.
  screen,

  /// Multiply blending.
  multiply,

  /// Overlay blending.
  overlay,

  /// Darken blending.
  darken,

  /// Lighten blending.
  lighten,
}

/// Immutable 2D affine transform matrix in normalized em-space.
///
/// Maps a source point `(x, y)` to:
/// `x' = xx * x + xy * y + dx`
/// `y' = yx * x + yy * y + dy`
@immutable
final class SlugAffine2D {
  /// Creates a 2D affine transform matrix.
  const SlugAffine2D({
    this.xx = 1.0,
    this.yx = 0.0,
    this.xy = 0.0,
    this.yy = 1.0,
    this.dx = 0.0,
    this.dy = 0.0,
  });

  /// Identity 2D affine transform.
  static const SlugAffine2D identity = SlugAffine2D();

  /// X scale component.
  final double xx;

  /// Y skew (x -> y) component.
  final double yx;

  /// X skew (y -> x) component.
  final double xy;

  /// Y scale component.
  final double yy;

  /// X translation in normalized em units.
  final double dx;

  /// Y translation in normalized em units.
  final double dy;

  /// Whether this matrix equals the identity transform.
  bool get isIdentity =>
      xx == 1.0 &&
      yx == 0.0 &&
      xy == 0.0 &&
      yy == 1.0 &&
      dx == 0.0 &&
      dy == 0.0;

  /// Determinant of the 2x2 linear part (`xx * yy - xy * yx`).
  double get determinant => xx * yy - xy * yx;

  /// Returns the matrix composition `this * other`.
  SlugAffine2D multiply(SlugAffine2D other) => SlugAffine2D(
    xx: xx * other.xx + xy * other.yx,
    yx: yx * other.xx + yy * other.yx,
    xy: xx * other.xy + xy * other.yy,
    yy: yx * other.xy + yy * other.yy,
    dx: xx * other.dx + xy * other.dy + dx,
    dy: yx * other.dx + yy * other.dy + dy,
  );

  /// Applies this affine transform to `(x, y)`.
  (double, double) transformPoint(double x, double y) =>
      (xx * x + xy * y + dx, yx * x + yy * y + dy);

  /// Returns the inverse transform, or `null` if this matrix is singular.
  SlugAffine2D? tryInvert() {
    final det = determinant;
    if (det.abs() < 1e-12) {
      return null;
    }
    final invDet = 1.0 / det;
    final ixx = yy * invDet;
    final iyx = -yx * invDet;
    final ixy = -xy * invDet;
    final iyy = xx * invDet;
    return SlugAffine2D(
      xx: ixx,
      yx: iyx,
      xy: ixy,
      yy: iyy,
      dx: -(ixx * dx + ixy * dy),
      dy: -(iyx * dx + iyy * dy),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugAffine2D &&
            other.xx == xx &&
            other.yx == yx &&
            other.xy == xy &&
            other.yy == yy &&
            other.dx == dx &&
            other.dy == dy);
  }

  @override
  int get hashCode => Object.hash(xx, yx, xy, yy, dx, dy);

  @override
  String toString() =>
      'SlugAffine2D(xx: $xx, yx: $yx, xy: $xy, yy: $yy, dx: $dx, dy: $dy)';
}

/// Sealed `COLRv1` paint node describing vector fills, gradients, and blends.
@immutable
sealed class SlugColrV1Paint {
  const SlugColrV1Paint();
}

/// Solid color fill for a `COLRv1` glyph contour.
@immutable
final class SlugColrV1SolidPaint extends SlugColrV1Paint {
  /// Creates a solid fill paint node.
  const SlugColrV1SolidPaint({
    required this.glyphKey,
    this.color,
    this.alpha = 1.0,
    this.useForegroundColor = false,
    this.clipTransform = .identity,
    this.isClippedToGlyph = true,
  }) : assert(alpha >= 0.0 && alpha <= 1.0, 'alpha must be in 0.0..1.0.');

  /// Clipped vector glyph contour key.
  final SlugGlyphKey glyphKey;

  /// Resolved palette color, or `null` when inheriting foreground ink.
  final SlugRgbaColor? color;

  /// Layer opacity multiplier in `0.0..1.0`.
  final double alpha;

  /// Whether to substitute the caller's ink color.
  final bool useForegroundColor;

  /// 2D affine transform active when [glyphKey] was pushed onto the clip stack.
  final SlugAffine2D clipTransform;

  /// Whether this paint is clipped to [glyphKey]'s contour (`false` for
  /// unclipped group backdrop fills such as `SRC_IN` opacity masks).
  final bool isClippedToGlyph;
}

/// Linear gradient fill for a `COLRv1` glyph contour.
@immutable
final class SlugColrV1LinearGradientPaint extends SlugColrV1Paint {
  /// Creates a linear gradient paint node in normalized emoji em-space.
  SlugColrV1LinearGradientPaint({
    required this.glyphKey,
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required List<SlugColorStop> stops,
    this.extend = .pad,
    this.clipTransform = .identity,
    this.isClippedToGlyph = true,
  }) : stops = List<SlugColorStop>.unmodifiable(stops);

  /// Clipped vector glyph contour key.
  final SlugGlyphKey glyphKey;

  /// OpenType `p0` anchor X in emoji em units (already affine-transformed).
  final double x0;

  /// OpenType `p0` anchor Y in emoji em units (already affine-transformed).
  final double y0;

  /// OpenType `p1` anchor X in emoji em units (already affine-transformed).
  final double x1;

  /// OpenType `p1` anchor Y in emoji em units (already affine-transformed).
  final double y1;

  /// OpenType `p2` rotation anchor X in emoji em units (already affine-transformed).
  final double x2;

  /// OpenType `p2` rotation anchor Y in emoji em units (already affine-transformed).
  final double y2;

  /// Ordered gradient color stops.
  final List<SlugColorStop> stops;

  /// Out-of-range gradient extend behavior.
  final SlugGradientExtend extend;

  /// 2D affine transform active when [glyphKey] was pushed onto the clip stack.
  final SlugAffine2D clipTransform;

  /// Whether this paint is clipped to [glyphKey]'s contour.
  final bool isClippedToGlyph;
}

/// Two-point conical/radial gradient fill for a `COLRv1` glyph contour.
@immutable
final class SlugColrV1RadialGradientPaint extends SlugColrV1Paint {
  /// Creates a radial gradient paint node in normalized em-space.
  SlugColrV1RadialGradientPaint({
    required this.glyphKey,
    required this.cx0,
    required this.cy0,
    required this.r0,
    required this.cx1,
    required this.cy1,
    required this.r1,
    required List<SlugColorStop> stops,
    this.extend = .pad,
    this.clipTransform = .identity,
    this.paintTransform = .identity,
    this.isClippedToGlyph = true,
  }) : stops = List<SlugColorStop>.unmodifiable(stops);

  /// Clipped vector glyph contour key.
  final SlugGlyphKey glyphKey;

  /// Start circle center X in gradient-local em units.
  final double cx0;

  /// Start circle center Y in gradient-local em units.
  final double cy0;

  /// Start circle radius in gradient-local em units.
  final double r0;

  /// End circle center X in gradient-local em units.
  final double cx1;

  /// End circle center Y in gradient-local em units.
  final double cy1;

  /// End circle radius in gradient-local em units.
  final double r1;

  /// Ordered gradient color stops.
  final List<SlugColorStop> stops;

  /// Out-of-range gradient extend behavior.
  final SlugGradientExtend extend;

  /// 2D affine transform active when [glyphKey] was pushed onto the clip stack.
  final SlugAffine2D clipTransform;

  /// 2D affine transform mapping gradient-local em-space into emoji em-space.
  ///
  /// Preserves anisotropic scaling, rotation, and reflection for elliptical
  /// radial gradients.
  final SlugAffine2D paintTransform;

  /// Whether this paint is clipped to [glyphKey]'s contour.
  final bool isClippedToGlyph;
}

/// Sweep (conic) gradient fill for a `COLRv1` glyph contour.
@immutable
final class SlugColrV1SweepGradientPaint extends SlugColrV1Paint {
  /// Creates a sweep gradient paint node in normalized em-space.
  SlugColrV1SweepGradientPaint({
    required this.glyphKey,
    required this.centerX,
    required this.centerY,
    required this.startAngleRadians,
    required this.endAngleRadians,
    required List<SlugColorStop> stops,
    this.extend = .pad,
    this.clipTransform = .identity,
    this.paintTransform = .identity,
    this.isClippedToGlyph = true,
  }) : stops = List<SlugColorStop>.unmodifiable(stops);

  /// Clipped vector glyph contour key.
  final SlugGlyphKey glyphKey;

  /// Sweep center X in gradient-local em units.
  final double centerX;

  /// Sweep center Y in gradient-local em units.
  final double centerY;

  /// Start sweep angle in radians.
  final double startAngleRadians;

  /// End sweep angle in radians.
  final double endAngleRadians;

  /// Ordered gradient color stops.
  final List<SlugColorStop> stops;

  /// Out-of-range gradient extend behavior.
  final SlugGradientExtend extend;

  /// 2D affine transform active when [glyphKey] was pushed onto the clip stack.
  final SlugAffine2D clipTransform;

  /// 2D affine transform mapping gradient-local em-space into emoji em-space.
  final SlugAffine2D paintTransform;

  /// Whether this paint is clipped to [glyphKey]'s contour.
  final bool isClippedToGlyph;
}

/// Composite blend node combining [source] over [backdrop] using [mode].
@immutable
final class SlugColrV1CompositePaint extends SlugColrV1Paint {
  /// Creates a composite paint node.
  const SlugColrV1CompositePaint({
    required this.mode,
    required this.source,
    required this.backdrop,
  });

  /// OpenType compositing or blend mode.
  final SlugCompositeMode mode;

  /// Foreground paint subgraph.
  final SlugColrV1Paint source;

  /// Backdrop paint subgraph.
  final SlugColrV1Paint backdrop;
}

/// Sealed extracted color emoji / color glyph representation.
@immutable
sealed class SlugColorGlyph {
  const SlugColorGlyph({required this.baseKey});

  /// Composite `(faceId, glyphId)` of the shaped base glyph.
  final SlugGlyphKey baseKey;

  /// Format discriminator for this color glyph.
  SlugColorGlyphFormat get format;
}

/// Multi-layer flat-color vector glyph extracted from `COLRv0` + `CPAL`.
@immutable
final class SlugColrV0Glyph extends SlugColorGlyph {
  /// Creates a `COLRv0` layered glyph in back-to-front draw order.
  SlugColrV0Glyph({
    required super.baseKey,
    required List<SlugColorLayer> layers,
  }) : layers = List<SlugColorLayer>.unmodifiable(layers);

  /// Ordered vector layers drawn back-to-front using standard Slug contours.
  final List<SlugColorLayer> layers;

  @override
  SlugColorGlyphFormat get format => .colrV0Layers;
}

/// Paint-graph color vector glyph extracted from `COLRv1` + `CPAL`.
@immutable
final class SlugColrV1Glyph extends SlugColorGlyph {
  /// Creates a `COLRv1` paint-graph glyph.
  SlugColrV1Glyph({
    required super.baseKey,
    required List<SlugColrV1Paint> paints,
  }) : paints = List<SlugColrV1Paint>.unmodifiable(paints);

  /// Ordered paint nodes evaluated to render this color vector glyph.
  final List<SlugColrV1Paint> paints;

  @override
  SlugColorGlyphFormat get format => .colrV1PaintGraph;
}

/// Embedded PNG bitmap color glyph extracted from `sbix` or `CBDT`/`CBLC`.
@immutable
final class SlugBitmapGlyph extends SlugColorGlyph {
  /// Creates a PNG bitmap fallback glyph.
  const SlugBitmapGlyph({
    required super.baseKey,
    required this.pngBytes,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.bearingX,
    required this.bearingY,
    required this.ppem,
  }) : assert(pixelWidth > 0, 'pixelWidth must be positive.'),
       assert(pixelHeight > 0, 'pixelHeight must be positive.'),
       assert(ppem > 0, 'ppem must be positive.');

  /// Raw encoded PNG strike bytes.
  final Uint8List pngBytes;

  /// Bitmap pixel width.
  final int pixelWidth;

  /// Bitmap pixel height.
  final int pixelHeight;

  /// Horizontal bearing offset in em units.
  final double bearingX;

  /// Vertical bearing offset in em units (Y-up).
  final double bearingY;

  /// Strike pixels-per-em size selected from the font table.
  final int ppem;

  @override
  SlugColorGlyphFormat get format => .bitmapPng;
}
