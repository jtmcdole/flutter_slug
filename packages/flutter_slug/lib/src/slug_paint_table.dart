import 'dart:math' as math;
import 'dart:typed_data';

import 'package:slug_font/slug_font.dart';

/// Fixed width in texels of `u_paintTex` (`RGBA32F`), matching `idx & 1023`
/// and `idx >> 10` in `slug_text.frag`.
const int kSlugPaintTexWidth = 1024;

/// Compact `RGBA32F` descriptor & stop table backing `u_paintTex` for `COLRv1`
/// linear, radial, and sweep gradients evaluated live in `slug_text.frag`.
final class SlugPaintTable {
  /// Creates an empty gradient descriptor table with 1 initial row.
  SlugPaintTable() : _texels = Float32List(kSlugPaintTexWidth * 4);

  Float32List _texels;
  int _texelCursor = 0;
  int _height = 1;
  int _dirtyStartRow = 0;
  int _dirtyEndRow = 1;
  bool _resized = true;
  int _generation = 1;

  final Map<Object, int> _cache = {};

  /// Current texture width (`1024`).
  int get width => kSlugPaintTexWidth;

  /// Current texture height in rows (`>= 1`).
  int get height => _height;

  /// Monotonic mutation counter for GPU upload synchronization.
  int get generation => _generation;

  /// Backing `RGBA32F` texel buffer (`width * height * 4` floats).
  Float32List get data => _texels;

  /// Whether rows were modified or resized since the last [markUploaded].
  bool get hasPendingUpload => _resized || _dirtyEndRow > _dirtyStartRow;

  /// Whether texture height grew since the last [markUploaded].
  bool get resized => _resized;

  /// First dirty row (inclusive) pending GPU upload.
  int get dirtyStartRow => _dirtyStartRow;

  /// End dirty row (exclusive) pending GPU upload.
  int get dirtyEndRow => _dirtyEndRow;

  /// Marks pending GPU uploads as complete.
  void markUploaded() {
    _resized = false;
    _dirtyStartRow = 0;
    _dirtyEndRow = 0;
  }

  /// Registers a `COLRv1` linear gradient and returns its base texel index.
  int registerLinearGradient(SlugColrV1LinearGradientPaint paint) {
    final key = Object.hash(
      1,
      paint.x0,
      paint.y0,
      paint.x1,
      paint.y1,
      paint.x2,
      paint.y2,
      paint.extend,
      Object.hashAll(paint.stops),
    );
    final existing = _cache[key];
    if (existing != null) return existing;

    final reduced = _reduceColorStops(paint.stops);
    final v1x = paint.x1 - paint.x0;
    final v1y = paint.y1 - paint.y0;
    final tMin = reduced.minOffset;
    final tMax = reduced.maxOffset;

    // Rescale p0..p1 along the OpenType COLRv1 reduced ColorLine range.
    final x0 = paint.x0 + tMin * v1x;
    final y0 = paint.y0 + tMin * v1y;
    final x1 = paint.x0 + tMax * v1x;
    final y1 = paint.y0 + tMax * v1y;
    final x2 = paint.x2 + tMin * v1x;
    final y2 = paint.y2 + tMin * v1y;

    final base = _appendDescriptor(
      invTransform: .identity,
      geom0: (x0, y0, x1, y1),
      geom1: (x2, y2, 0.0, 0.0),
      stops: reduced.stops,
    );
    _cache[key] = base;
    return base;
  }

  /// Registers a `COLRv1` radial gradient and returns its base texel index.
  int registerRadialGradient(SlugColrV1RadialGradientPaint paint) {
    final key = Object.hash(
      2,
      paint.cx0,
      paint.cy0,
      paint.r0,
      paint.cx1,
      paint.cy1,
      paint.r1,
      paint.paintTransform,
      paint.extend,
      Object.hashAll(paint.stops),
    );
    final existing = _cache[key];
    if (existing != null) return existing;

    final reduced = _reduceColorStops(paint.stops);
    final tMin = reduced.minOffset;
    final tMax = reduced.maxOffset;
    final dcx = paint.cx1 - paint.cx0;
    final dcy = paint.cy1 - paint.cy0;
    final dr = paint.r1 - paint.r0;

    final cx0 = paint.cx0 + tMin * dcx;
    final cy0 = paint.cy0 + tMin * dcy;
    final r0 = paint.r0 + tMin * dr;
    final cx1 = paint.cx0 + tMax * dcx;
    final cy1 = paint.cy0 + tMax * dcy;
    final r1 = paint.r0 + tMax * dr;

    final inv = paint.paintTransform.tryInvert() ?? .identity;
    final base = _appendDescriptor(
      invTransform: inv,
      geom0: (cx0, cy0, r0, r1),
      geom1: (cx1, cy1, 0.0, 0.0),
      stops: reduced.stops,
    );
    _cache[key] = base;
    return base;
  }

  /// Registers a `COLRv1` sweep gradient and returns its base texel index.
  int registerSweepGradient(SlugColrV1SweepGradientPaint paint) {
    final key = Object.hash(
      3,
      paint.centerX,
      paint.centerY,
      paint.startAngleRadians,
      paint.endAngleRadians,
      paint.paintTransform,
      paint.extend,
      Object.hashAll(paint.stops),
    );
    final existing = _cache[key];
    if (existing != null) return existing;

    final reduced = _reduceColorStops(paint.stops);
    final span = paint.endAngleRadians - paint.startAngleRadians;
    final startA = paint.startAngleRadians + reduced.minOffset * span;
    final endA = paint.startAngleRadians + reduced.maxOffset * span;

    final inv = paint.paintTransform.tryInvert() ?? .identity;
    final base = _appendDescriptor(
      invTransform: inv,
      geom0: (paint.centerX, paint.centerY, startA, endA),
      geom1: (0.0, 0.0, 0.0, 0.0),
      stops: reduced.stops,
    );
    _cache[key] = base;
    return base;
  }

  int _appendDescriptor({
    required SlugAffine2D invTransform,
    required (double, double, double, double) geom0,
    required (double, double, double, double) geom1,
    required List<({double r, double g, double b, double a, double offset})>
    stops,
  }) {
    final stopCount = math.min(stops.length, 64);
    final neededTexels = 4 + stopCount * 2;
    final baseTexel = _texelCursor;
    final endTexel = baseTexel + neededTexels;
    final neededRows = math.max(
      1,
      (endTexel + kSlugPaintTexWidth - 1) ~/ kSlugPaintTexWidth,
    );

    if (neededRows > _height) {
      final grown = Float32List(kSlugPaintTexWidth * neededRows * 4);
      grown.setRange(0, _texels.length, _texels);
      _texels = grown;
      _height = neededRows;
      _resized = true;
    }

    void writeTexel(int idx, double x, double y, double z, double w) {
      final f = idx * 4;
      _texels[f] = x;
      _texels[f + 1] = y;
      _texels[f + 2] = z;
      _texels[f + 3] = w;
    }

    writeTexel(
      baseTexel,
      invTransform.xx,
      invTransform.xy,
      invTransform.dx,
      stopCount.toDouble(),
    );
    writeTexel(
      baseTexel + 1,
      invTransform.yx,
      invTransform.yy,
      invTransform.dy,
      0.0,
    );
    writeTexel(baseTexel + 2, geom0.$1, geom0.$2, geom0.$3, geom0.$4);
    writeTexel(baseTexel + 3, geom1.$1, geom1.$2, geom1.$3, geom1.$4);

    for (var i = 0; i < stopCount; i++) {
      final s = stops[i];
      // Store premultiplied RGBA so fragment shader mixes directly per COLRv1.
      writeTexel(
        baseTexel + 4 + i * 2,
        s.r * s.a,
        s.g * s.a,
        s.b * s.a,
        s.a,
      );
      writeTexel(baseTexel + 4 + i * 2 + 1, s.offset, 0.0, 0.0, 0.0);
    }

    final firstRow = baseTexel ~/ kSlugPaintTexWidth;
    final lastRowExclusive = ((endTexel - 1) ~/ kSlugPaintTexWidth) + 1;
    if (_dirtyEndRow <= _dirtyStartRow) {
      _dirtyStartRow = firstRow;
      _dirtyEndRow = lastRowExclusive;
    } else {
      _dirtyStartRow = math.min(_dirtyStartRow, firstRow);
      _dirtyEndRow = math.max(_dirtyEndRow, lastRowExclusive);
    }

    _texelCursor = endTexel;
    _generation++;
    return baseTexel;
  }

  static ({
    double minOffset,
    double maxOffset,
    List<({double r, double g, double b, double a, double offset})> stops,
  })
  _reduceColorStops(List<SlugColorStop> rawStops) {
    if (rawStops.isEmpty) {
      return (
        minOffset: 0.0,
        maxOffset: 1.0,
        stops: const [(r: 0.0, g: 0.0, b: 0.0, a: 0.0, offset: 0.0)],
      );
    }
    final sorted = List<SlugColorStop>.of(rawStops)
      ..sort((a, b) => a.offset.compareTo(b.offset));
    final minOff = sorted.first.offset;
    final maxOff = sorted.last.offset;
    final span = maxOff - minOff;

    if (sorted.length == 1 || span.abs() < 1e-9) {
      final s = sorted.last;
      final alpha = (s.color.a / 255.0) * s.alpha;
      return (
        minOffset: 0.0,
        maxOffset: 1.0,
        stops: [
          (
            r: s.color.r / 255.0,
            g: s.color.g / 255.0,
            b: s.color.b / 255.0,
            a: alpha,
            offset: 0.0,
          ),
        ],
      );
    }

    return (
      minOffset: minOff,
      maxOffset: maxOff,
      stops: [
        for (final s in sorted)
          (
            r: s.color.r / 255.0,
            g: s.color.g / 255.0,
            b: s.color.b / 255.0,
            a: (s.color.a / 255.0) * s.alpha,
            offset: ((s.offset - minOff) / span).clamp(0.0, 1.0),
          ),
      ],
    );
  }
}
