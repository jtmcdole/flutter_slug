import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:slug_font/slug_font.dart';

import 'png_decoder.dart';

/// Fixed width in pixels of the dynamic premultiplied `RGBA8` emoji sprite atlas.
const int kSlugSpriteAtlasWidth = 1024;

/// Packed pixel region and em-space bounds for a sprite in [SlugSpriteAtlas].
final class SlugSpriteRegion {
  /// Creates a packed sprite region descriptor.
  const SlugSpriteRegion({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.emMinX,
    required this.emMinY,
    required this.emMaxX,
    required this.emMaxY,
  });

  /// Left pixel coordinate inside the sprite atlas (excluding 1px border).
  final int x;

  /// Top pixel coordinate inside the sprite atlas (excluding 1px border).
  final int y;

  /// Sprite pixel width.
  final int width;

  /// Sprite pixel height.
  final int height;

  /// Em-space bounding box minimum X (used for composite `COLRv1` tiles).
  final double emMinX;

  /// Em-space bounding box minimum Y (Y-up).
  final double emMinY;

  /// Em-space bounding box maximum X.
  final double emMaxX;

  /// Em-space bounding box maximum Y (Y-up).
  final double emMaxY;
}

/// Dynamic shelf-packed premultiplied `RGBA8` sprite atlas for `sbix`/`CBDT`
/// PNG bitmap emoji strikes and complex non-`srcOver` `COLRv1` composite trees.
final class SlugSpriteAtlas {
  /// Creates an empty dynamic shelf-packed sprite atlas.
  SlugSpriteAtlas() : _pixels = Uint8List(kSlugSpriteAtlasWidth * 4);

  static const int _padding = 1;

  Uint8List _pixels;
  int _height = 1;
  int _shelfX = _padding;
  int _shelfY = _padding;
  int _shelfHeight = 0;

  bool _resized = true;
  int _dirtyStartRow = 0;
  int _dirtyEndRow = 1;
  int _generation = 1;

  final Map<Object, SlugSpriteRegion> _regions = {};

  /// Atlas width in pixels (`1024`).
  int get width => kSlugSpriteAtlasWidth;

  /// Current atlas height in pixels (`>= 1`).
  int get height => _height;

  /// Monotonic mutation generation for GPU texture synchronization.
  int get generation => _generation;

  /// Premultiplied RGBA8888 pixel data (`width * height * 4` bytes).
  Uint8List get pixels => _pixels;

  /// Whether GPU upload is pending.
  bool get hasPendingUpload => _resized || _dirtyEndRow > _dirtyStartRow;

  /// Whether atlas height grew since last [markUploaded].
  bool get resized => _resized;

  /// First dirty row (inclusive).
  int get dirtyStartRow => _dirtyStartRow;

  /// End dirty row (exclusive).
  int get dirtyEndRow => _dirtyEndRow;

  /// Number of packed sprites currently stored.
  int get spriteCount => _regions.length;

  /// Marks pending GPU uploads as complete.
  void markUploaded() {
    _resized = false;
    _dirtyStartRow = 0;
    _dirtyEndRow = 0;
  }

  /// Registers a `sbix`/`CBDT` [SlugBitmapGlyph] by decoding its PNG bytes
  /// synchronously into premultiplied RGBA8 and shelf-packing it once.
  SlugSpriteRegion registerBitmapGlyph(SlugBitmapGlyph bitmap) {
    final cacheKey = ('bitmap', bitmap.baseKey);
    final existing = _regions[cacheKey];
    if (existing != null) {
      return existing;
    }

    final decoded = decodePngToPremulRgba(bitmap.pngBytes);
    final region = _packPixels(
      srcRgba: decoded.premultipliedRgba,
      srcWidth: decoded.width,
      srcHeight: decoded.height,
      emMinX: bitmap.bearingX,
      emMinY: bitmap.bearingY - 1.0,
      emMaxX: bitmap.bearingX + 1.0,
      emMaxY: bitmap.bearingY,
    );
    _regions[cacheKey] = region;
    return region;
  }

  /// Evaluates a complex `COLRv1` paint tree containing non-`srcOver` blend
  /// modes (such as `multiply`, `screen`, `overlay`, `srcOut`, or overlapping
  /// `srcIn`) via [SlugCpuEvaluator] into a crisp high-DPI premultiplied RGBA8
  /// cached sprite tile.
  SlugSpriteRegion registerCompositeColrV1({
    required SlugGlyphKey baseKey,
    required int paletteIndex,
    required List<SlugColrV1Paint> paints,
    required SlugAtlas atlas,
    required Color foregroundColor,
    int tileSize = 128,
  }) {
    final fgArgb = foregroundColor.toARGB32();
    final cacheKey = ('colrv1_comp', baseKey, paletteIndex, fgArgb, tileSize);
    final existing = _regions[cacheKey];
    if (existing != null) {
      return existing;
    }

    // Compute union transformed em-bounds across all clipped contours.
    final bounds = _computePaintTreeEmBounds(paints, atlas);
    const pad = 0.04;
    final minX = bounds.minX - pad;
    final minY = bounds.minY - pad;
    final maxX = bounds.maxX + pad;
    final maxY = bounds.maxY + pad;
    final spanX = math.max(maxX - minX, 1e-4);
    final spanY = math.max(maxY - minY, 1e-4);

    final int w;
    final int h;
    if (spanX >= spanY) {
      w = tileSize;
      h = math.max(1, (tileSize * (spanY / spanX)).round());
    } else {
      h = tileSize;
      w = math.max(1, (tileSize * (spanX / spanY)).round());
    }

    final evaluator = SlugCpuEvaluator(atlas);
    final surface = Float32List(w * h * 4);
    for (final paint in paints) {
      _renderPaintNodeCpu(
        paint: paint,
        dst: surface,
        width: w,
        height: h,
        minX: minX,
        minY: minY,
        spanX: spanX,
        spanY: spanY,
        atlas: atlas,
        evaluator: evaluator,
        fg: foregroundColor,
      );
    }

    final rgba = Uint8List(w * h * 4);
    for (var i = 0; i < surface.length; i++) {
      rgba[i] = (surface[i].clamp(0.0, 1.0) * 255.0).round();
    }

    final region = _packPixels(
      srcRgba: rgba,
      srcWidth: w,
      srcHeight: h,
      emMinX: minX,
      emMinY: minY,
      emMaxX: maxX,
      emMaxY: maxY,
    );
    _regions[cacheKey] = region;
    return region;
  }

  SlugSpriteRegion _packPixels({
    required Uint8List srcRgba,
    required int srcWidth,
    required int srcHeight,
    required double emMinX,
    required double emMinY,
    required double emMaxX,
    required double emMaxY,
  }) {
    if (srcWidth + _padding * 2 > kSlugSpriteAtlasWidth) {
      throw ArgumentError(
        'Sprite width ($srcWidth) exceeds atlas width ($kSlugSpriteAtlasWidth).',
      );
    }

    if (_shelfX + srcWidth + _padding > kSlugSpriteAtlasWidth) {
      _shelfY += _shelfHeight + _padding;
      _shelfX = _padding;
      _shelfHeight = 0;
    }

    final dstX = _shelfX;
    final dstY = _shelfY;
    final neededHeight = dstY + srcHeight + _padding;

    if (neededHeight > _height) {
      var nextH = _height;
      if (nextH < 64) nextH = 64;
      while (nextH < neededHeight) {
        nextH = nextH * 2;
      }
      final grown = Uint8List(kSlugSpriteAtlasWidth * nextH * 4);
      grown.setRange(0, _pixels.length, _pixels);
      _pixels = grown;
      _height = nextH;
      _resized = true;
    }

    for (var row = 0; row < srcHeight; row++) {
      final srcOff = row * srcWidth * 4;
      final dstOff = ((dstY + row) * kSlugSpriteAtlasWidth + dstX) * 4;
      _pixels.setRange(dstOff, dstOff + srcWidth * 4, srcRgba, srcOff);
    }

    _shelfX += srcWidth + _padding;
    if (srcHeight > _shelfHeight) {
      _shelfHeight = srcHeight;
    }

    final firstRow = math.max(0, dstY - _padding);
    final lastRowExclusive = math.min(_height, dstY + srcHeight + _padding);
    if (_dirtyEndRow <= _dirtyStartRow) {
      _dirtyStartRow = firstRow;
      _dirtyEndRow = lastRowExclusive;
    } else {
      _dirtyStartRow = math.min(_dirtyStartRow, firstRow);
      _dirtyEndRow = math.max(_dirtyEndRow, lastRowExclusive);
    }
    _generation++;

    return SlugSpriteRegion(
      x: dstX,
      y: dstY,
      width: srcWidth,
      height: srcHeight,
      emMinX: emMinX,
      emMinY: emMinY,
      emMaxX: emMaxX,
      emMaxY: emMaxY,
    );
  }

  static ({double minX, double minY, double maxX, double maxY})
  _computePaintTreeEmBounds(List<SlugColrV1Paint> paints, SlugAtlas atlas) {
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    void includeGlyph(SlugGlyphKey key, SlugAffine2D t, bool isClipped) {
      if (!isClipped) return;
      final entry = atlas.glyphs[key];
      if (entry == null || entry.isEmpty) return;
      final corners = [
        t.transformPoint(entry.minX, entry.minY),
        t.transformPoint(entry.maxX, entry.minY),
        t.transformPoint(entry.minX, entry.maxY),
        t.transformPoint(entry.maxX, entry.maxY),
      ];
      for (final (cx, cy) in corners) {
        if (cx < minX) minX = cx;
        if (cy < minY) minY = cy;
        if (cx > maxX) maxX = cx;
        if (cy > maxY) maxY = cy;
      }
    }

    void visit(SlugColrV1Paint node) {
      switch (node) {
        case SlugColrV1SolidPaint(
          :final glyphKey,
          :final clipTransform,
          :final isClippedToGlyph,
        ):
          includeGlyph(glyphKey, clipTransform, isClippedToGlyph);
        case SlugColrV1LinearGradientPaint(
          :final glyphKey,
          :final clipTransform,
          :final isClippedToGlyph,
        ):
          includeGlyph(glyphKey, clipTransform, isClippedToGlyph);
        case SlugColrV1RadialGradientPaint(
          :final glyphKey,
          :final clipTransform,
          :final isClippedToGlyph,
        ):
          includeGlyph(glyphKey, clipTransform, isClippedToGlyph);
        case SlugColrV1SweepGradientPaint(
          :final glyphKey,
          :final clipTransform,
          :final isClippedToGlyph,
        ):
          includeGlyph(glyphKey, clipTransform, isClippedToGlyph);
        case SlugColrV1CompositePaint(:final backdrop, :final source):
          visit(backdrop);
          visit(source);
      }
    }

    for (final p in paints) {
      visit(p);
    }

    if (!minX.isFinite) {
      return (minX: 0.0, minY: -0.2, maxX: 1.0, maxY: 0.9);
    }
    return (minX: minX, minY: minY, maxX: maxX, maxY: maxY);
  }

  static void _renderPaintNodeCpu({
    required SlugColrV1Paint paint,
    required Float32List dst,
    required int width,
    required int height,
    required double minX,
    required double minY,
    required double spanX,
    required double spanY,
    required SlugAtlas atlas,
    required SlugCpuEvaluator evaluator,
    required Color fg,
  }) {
    if (paint case SlugColrV1CompositePaint(
      :final mode,
      :final backdrop,
      :final source,
    )) {
      final bgBuf = Float32List(width * height * 4);
      final srcBuf = Float32List(width * height * 4);
      _renderPaintNodeCpu(
        paint: backdrop,
        dst: bgBuf,
        width: width,
        height: height,
        minX: minX,
        minY: minY,
        spanX: spanX,
        spanY: spanY,
        atlas: atlas,
        evaluator: evaluator,
        fg: fg,
      );
      _renderPaintNodeCpu(
        paint: source,
        dst: srcBuf,
        width: width,
        height: height,
        minX: minX,
        minY: minY,
        spanX: spanX,
        spanY: spanY,
        atlas: atlas,
        evaluator: evaluator,
        fg: fg,
      );
      final combined = Float32List(width * height * 4);
      for (var i = 0; i < combined.length; i += 4) {
        final (r, g, b, a) = _compositePixel(
          mode: mode,
          sr: srcBuf[i],
          sg: srcBuf[i + 1],
          sb: srcBuf[i + 2],
          sa: srcBuf[i + 3],
          dr: bgBuf[i],
          dg: bgBuf[i + 1],
          db: bgBuf[i + 2],
          da: bgBuf[i + 3],
        );
        combined[i] = r;
        combined[i + 1] = g;
        combined[i + 2] = b;
        combined[i + 3] = a;
      }
      _blendSrcOverInto(dst, combined);
      return;
    }

    final pixelsPerEmX = width / spanX;
    final pixelsPerEmY = height / spanY;
    final maxY = minY + spanY;

    final SlugGlyphKey glyphKey;
    final SlugAffine2D clipTransform;
    final bool isClipped;

    switch (paint) {
      case SlugColrV1SolidPaint():
        glyphKey = paint.glyphKey;
        clipTransform = paint.clipTransform;
        isClipped = paint.isClippedToGlyph;
      case SlugColrV1LinearGradientPaint():
        glyphKey = paint.glyphKey;
        clipTransform = paint.clipTransform;
        isClipped = paint.isClippedToGlyph;
      case SlugColrV1RadialGradientPaint():
        glyphKey = paint.glyphKey;
        clipTransform = paint.clipTransform;
        isClipped = paint.isClippedToGlyph;
      case SlugColrV1SweepGradientPaint():
        glyphKey = paint.glyphKey;
        clipTransform = paint.clipTransform;
        isClipped = paint.isClippedToGlyph;
      case SlugColrV1CompositePaint():
        return;
    }

    final entry = isClipped ? atlas.glyphs[glyphKey] : null;
    if (isClipped && (entry == null || entry.isEmpty)) {
      return;
    }
    final invClip = clipTransform.tryInvert();
    if (isClipped && invClip == null) {
      return;
    }

    final clipScaleX = math.sqrt(
      clipTransform.xx * clipTransform.xx + clipTransform.yx * clipTransform.yx,
    );
    final clipScaleY = math.sqrt(
      clipTransform.xy * clipTransform.xy + clipTransform.yy * clipTransform.yy,
    );
    final evalPpeX = math.max(pixelsPerEmX * clipScaleX, 1.0);
    final evalPpeY = math.max(pixelsPerEmY * clipScaleY, 1.0);

    for (var row = 0; row < height; row++) {
      final emojiY = maxY - ((row + 0.5) / height) * spanY;
      for (var col = 0; col < width; col++) {
        final emojiX = minX + ((col + 0.5) / width) * spanX;
        var cov = 1.0;
        if (isClipped) {
          final (gx, gy) = invClip!.transformPoint(emojiX, emojiY);
          if (gx < entry!.minX - 0.02 ||
              gx > entry.maxX + 0.02 ||
              gy < entry.minY - 0.02 ||
              gy > entry.maxY + 0.02) {
            continue;
          }
          cov = evaluator.evaluateCoverage(
            entry,
            gx,
            gy,
            pixelsPerEmX: evalPpeX,
            pixelsPerEmY: evalPpeY,
          );
          if (cov <= 0.001) continue;
        }

        final (pr, pg, pb, pa) = _evalLeafPaintCpu(paint, emojiX, emojiY, fg);
        final sr = pr * cov;
        final sg = pg * cov;
        final sb = pb * cov;
        final sa = pa * cov;

        final off = (row * width + col) * 4;
        final invSa = 1.0 - sa;
        dst[off] = sr + dst[off] * invSa;
        dst[off + 1] = sg + dst[off + 1] * invSa;
        dst[off + 2] = sb + dst[off + 2] * invSa;
        dst[off + 3] = sa + dst[off + 3] * invSa;
      }
    }
  }

  static (double, double, double, double) _evalLeafPaintCpu(
    SlugColrV1Paint paint,
    double emojiX,
    double emojiY,
    Color fg,
  ) {
    switch (paint) {
      case SlugColrV1SolidPaint():
        if (paint.useForegroundColor) {
          final a = fg.a * paint.alpha;
          return (fg.r * a, fg.g * a, fg.b * a, a);
        }
        final c = paint.color!;
        final a = (c.a / 255.0) * paint.alpha;
        return ((c.r / 255.0) * a, (c.g / 255.0) * a, (c.b / 255.0) * a, a);
      case SlugColrV1LinearGradientPaint():
        final v1x = paint.x1 - paint.x0;
        final v1y = paint.y1 - paint.y0;
        final v2x = paint.x2 - paint.x0;
        final v2y = paint.y2 - paint.y0;
        final nx = (v2x * v2x + v2y * v2y > 1e-10) ? -v2y : v1x;
        final ny = (v2x * v2x + v2y * v2y > 1e-10) ? v2x : v1y;
        final denom = v1x * nx + v1y * ny;
        final rawT = denom.abs() > 1e-10
            ? ((emojiX - paint.x0) * nx + (emojiY - paint.y0) * ny) / denom
            : 0.0;
        return _sampleStopsCpu(paint.stops, rawT, paint.extend);
      case SlugColrV1RadialGradientPaint():
        final inv = paint.paintTransform.tryInvert() ?? .identity;
        final (px, py) = inv.transformPoint(emojiX, emojiY);
        final cdx = paint.cx1 - paint.cx0;
        final cdy = paint.cy1 - paint.cy0;
        final rd = paint.r1 - paint.r0;
        final dpx = px - paint.cx0;
        final dpy = py - paint.cy0;
        double t;
        if (cdx * cdx + cdy * cdy < 1e-10) {
          t = rd.abs() > 1e-7
              ? (math.sqrt(dpx * dpx + dpy * dpy) - paint.r0) / rd
              : 0.0;
        } else {
          final a = cdx * cdx + cdy * cdy - rd * rd;
          final b = dpx * cdx + dpy * cdy + paint.r0 * rd;
          final c = dpx * dpx + dpy * dpy - paint.r0 * paint.r0;
          if (a.abs() < 1e-7) {
            if (b.abs() <= 1e-9) return (0.0, 0.0, 0.0, 0.0);
            t = c / (2.0 * b);
            if (paint.r0 + t * rd < 0.0) return (0.0, 0.0, 0.0, 0.0);
          } else {
            final disc = b * b - a * c;
            if (disc < 0.0) return (0.0, 0.0, 0.0, 0.0);
            final sq = math.sqrt(disc);
            final s = a >= 0.0 ? sq : -sq;
            final tHi = (b + s) / a;
            final tLo = (b - s) / a;
            if (paint.r0 + tHi * rd >= 0.0) {
              t = tHi;
            } else if (paint.r0 + tLo * rd >= 0.0) {
              t = tLo;
            } else {
              return (0.0, 0.0, 0.0, 0.0);
            }
          }
        }
        return _sampleStopsCpu(paint.stops, t, paint.extend);
      case SlugColrV1SweepGradientPaint():
        final inv = paint.paintTransform.tryInvert() ?? .identity;
        final (px, py) = inv.transformPoint(emojiX, emojiY);
        var angle = math.atan2(py - paint.centerY, px - paint.centerX);
        if (angle < 0.0) angle += 2.0 * math.pi;
        final span = paint.endAngleRadians - paint.startAngleRadians;
        if (span.abs() < 1e-6) {
          return _sampleStopsCpu(paint.stops, 0.0, paint.extend);
        }
        const twoPi = 2.0 * math.pi;
        var diff = angle - paint.startAngleRadians;
        diff = diff - twoPi * (diff / twoPi).floor();
        var sSpan = span;
        if (sSpan < 0.0) {
          diff = twoPi - diff;
          sSpan = -sSpan;
        }
        final t = diff / sSpan;
        return _sampleStopsCpu(paint.stops, t, paint.extend);
      case SlugColrV1CompositePaint():
        return (0.0, 0.0, 0.0, 0.0);
    }
  }

  static (double, double, double, double) _sampleStopsCpu(
    List<SlugColorStop> stops,
    double rawT,
    SlugGradientExtend extend,
  ) {
    if (stops.isEmpty) return (0.0, 0.0, 0.0, 0.0);
    final sorted = List<SlugColorStop>.of(stops)
      ..sort((a, b) => a.offset.compareTo(b.offset));
    final minOff = sorted.first.offset;
    final maxOff = sorted.last.offset;
    final span = maxOff - minOff;
    final norm = span.abs() > 1e-9 ? (rawT - minOff) / span : 0.0;
    final double t = switch (extend) {
      .pad => norm.clamp(0.0, 1.0),
      .repeat => norm - norm.floor(),
      .reflect => 1.0 - ((norm.abs() % 2.0) - 1.0).abs(),
    };
    final mappedT = minOff + t * span;

    (double, double, double, double) premul(SlugColorStop s) {
      final a = (s.color.a / 255.0) * s.alpha;
      return (
        (s.color.r / 255.0) * a,
        (s.color.g / 255.0) * a,
        (s.color.b / 255.0) * a,
        a,
      );
    }

    if (mappedT <= sorted.first.offset) return premul(sorted.first);
    for (var i = 1; i < sorted.length; i++) {
      if (mappedT <= sorted[i].offset) {
        final s0 = sorted[i - 1];
        final s1 = sorted[i];
        final seg = s1.offset - s0.offset;
        final f = seg > 1e-6
            ? ((mappedT - s0.offset) / seg).clamp(0.0, 1.0)
            : 1.0;
        final p0 = premul(s0);
        final p1 = premul(s1);
        return (
          p0.$1 + (p1.$1 - p0.$1) * f,
          p0.$2 + (p1.$2 - p0.$2) * f,
          p0.$3 + (p1.$3 - p0.$3) * f,
          p0.$4 + (p1.$4 - p0.$4) * f,
        );
      }
    }
    return premul(sorted.last);
  }

  static void _blendSrcOverInto(Float32List dst, Float32List src) {
    for (var i = 0; i < dst.length; i += 4) {
      final sa = src[i + 3];
      if (sa <= 0.0) continue;
      final invSa = 1.0 - sa;
      dst[i] = src[i] + dst[i] * invSa;
      dst[i + 1] = src[i + 1] + dst[i + 1] * invSa;
      dst[i + 2] = src[i + 2] + dst[i + 2] * invSa;
      dst[i + 3] = sa + dst[i + 3] * invSa;
    }
  }

  static (double, double, double, double) _compositePixel({
    required SlugCompositeMode mode,
    required double sr,
    required double sg,
    required double sb,
    required double sa,
    required double dr,
    required double dg,
    required double db,
    required double da,
  }) {
    switch (mode) {
      case .srcOver:
        final invSa = 1.0 - sa;
        return (
          sr + dr * invSa,
          sg + dg * invSa,
          sb + db * invSa,
          sa + da * invSa,
        );
      case .destOver:
        final invDa = 1.0 - da;
        return (
          dr + sr * invDa,
          dg + sg * invDa,
          db + sb * invDa,
          da + sa * invDa,
        );
      case .srcIn:
        return (sr * da, sg * da, sb * da, sa * da);
      case .srcOut:
        final invDa = 1.0 - da;
        return (sr * invDa, sg * invDa, sb * invDa, sa * invDa);
      case .srcAtop:
        final invSa = 1.0 - sa;
        return (
          sr * da + dr * invSa,
          sg * da + dg * invSa,
          sb * da + db * invSa,
          da,
        );
      case .plus:
        return (
          math.min(1.0, sr + dr),
          math.min(1.0, sg + dg),
          math.min(1.0, sb + db),
          math.min(1.0, sa + da),
        );
      case .screen:
      case .multiply:
      case .overlay:
      case .darken:
      case .lighten:
        final csR = sa > 1e-6 ? sr / sa : 0.0;
        final csG = sa > 1e-6 ? sg / sa : 0.0;
        final csB = sa > 1e-6 ? sb / sa : 0.0;
        final cdR = da > 1e-6 ? dr / da : 0.0;
        final cdG = da > 1e-6 ? dg / da : 0.0;
        final cdB = da > 1e-6 ? db / da : 0.0;

        double blendChannel(double cs, double cd) => switch (mode) {
          .multiply => cs * cd,
          .screen => cs + cd - cs * cd,
          .overlay =>
            cd <= 0.5 ? (2.0 * cs * cd) : (1.0 - 2.0 * (1.0 - cs) * (1.0 - cd)),
          .darken => math.min(cs, cd),
          .lighten => math.max(cs, cd),
          _ => cs,
        };

        final bR = blendChannel(csR, cdR);
        final bG = blendChannel(csG, cdG);
        final bB = blendChannel(csB, cdB);

        final invSa = 1.0 - sa;
        final invDa = 1.0 - da;
        final outA = sa + da - sa * da;
        return (
          sa * da * bR + sr * invDa + dr * invSa,
          sa * da * bG + sg * invDa + dg * invSa,
          sa * da * bB + sb * invDa + db * invSa,
          outA,
        );
    }
  }
}
