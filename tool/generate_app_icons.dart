// Pure-Dart deterministic app icon generator for `apps/maltese_reader` and
// `apps/gallery_bench` across Windows (.ico), macOS (.appiconset), Linux, and
// Web (favicon + PWA + maskable icons).
//
// Run from the workspace root:
//   dart run tool/generate_app_icons.dart
//
// Uses zero third-party packages: extracts the real TrueType quadratic Bezier
// outline of `'S'` from `packages/slug_test_fonts/lib/fonts/EBGaramond.ttf`,
// rasterizes both icons via analytical SDFs + exact Lengyel Slug winding +
// supersampling, encodes RGBA PNGs via `dart:io` `ZLibEncoder`, and packs
// multi-resolution PNG-in-ICO containers for Windows Vista+ / MSVC `rc.exe`.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Entrypoint that regenerates all desktop and web icon assets for both sample
/// applications from the workspace root.
void main() {
  final root = _findWorkspaceRoot();
  final fontFile = File(
    '${root.path}/packages/slug_test_fonts/lib/fonts/EBGaramond.ttf',
  );
  if (!fontFile.existsSync()) {
    stderr.writeln('Missing canonical font fixture: ${fontFile.path}');
    exitCode = 1;
    return;
  }

  final garamondBytes = fontFile.readAsBytesSync();
  final glyphS = _TrueTypeGlyphExtractor.extractGlyph(
    garamondBytes,
    'S'.codeUnitAt(0),
  );
  stdout.writeln(
    'Loaded EBGaramond.ttf glyph "S": ${glyphS.curves.length} quadratic '
    'Bezier curves (bbox ${glyphS.xMin}..${glyphS.xMax}, '
    '${glyphS.yMin}..${glyphS.yMax}).',
  );

  final malteseRenderer = _MalteseReaderIconRenderer();
  final galleryRenderer = _GalleryBenchIconRenderer(glyphS);

  _generateAppIcons(
    appDir: Directory('${root.path}/apps/maltese_reader'),
    appName: 'maltese_reader',
    renderer: malteseRenderer,
  );
  _generateAppIcons(
    appDir: Directory('${root.path}/apps/gallery_bench'),
    appName: 'gallery_bench',
    renderer: galleryRenderer,
  );

  stdout.writeln('Generated all desktop and web icon assets cleanly.');
}

Directory _findWorkspaceRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    final marker = File('${dir.path}/pubspec.yaml');
    if (marker.existsSync() &&
        Directory('${dir.path}/packages/slug_test_fonts').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Run tool/generate_app_icons.dart from inside the flutter_slug workspace.',
  );
}

void _generateAppIcons({
  required Directory appDir,
  required String appName,
  required _IconRenderer renderer,
}) {
  stdout.writeln('Rendering icons for $appName...');

  // Cache rendered standard PNGs by size so shared resolutions (16, 32, 64,
  // 256) are rendered only once per app.
  final standardCache = <int, Uint8List>{};
  Uint8List renderStandard(int size) => standardCache.putIfAbsent(
    size,
    () => _encodePng(size, size, renderer.render(size, maskable: false)),
  );

  // 1. Windows multi-resolution PNG-in-ICO (16, 32, 48, 64, 256).
  const icoSizes = <int>[16, 32, 48, 64, 256];
  final icoFrames = <(int, Uint8List)>[
    for (final s in icoSizes) (s, renderStandard(s)),
  ];
  _writeBytes(
    '${appDir.path}/windows/runner/resources/app_icon.ico',
    _encodePngIco(icoFrames),
  );

  // 2. macOS AppIcon.appiconset PNGs matching Contents.json.
  const macSizes = <int>[16, 32, 64, 128, 256, 512, 1024];
  for (final s in macSizes) {
    _writeBytes(
      '${appDir.path}/macos/Runner/Assets.xcassets/AppIcon.appiconset/'
      'app_icon_$s.png',
      renderStandard(s),
    );
  }

  // 3. Linux 256x256 runner icon.
  _writeBytes(
    '${appDir.path}/linux/runner/app_icon.png',
    renderStandard(256),
  );

  // 4. Web favicon + PWA icons + safe-zone maskable icons.
  _writeBytes('${appDir.path}/web/favicon.png', renderStandard(32));
  _writeBytes('${appDir.path}/web/icons/Icon-192.png', renderStandard(192));
  _writeBytes('${appDir.path}/web/icons/Icon-512.png', renderStandard(512));
  _writeBytes(
    '${appDir.path}/web/icons/Icon-maskable-192.png',
    _encodePng(192, 192, renderer.render(192, maskable: true)),
  );
  _writeBytes(
    '${appDir.path}/web/icons/Icon-maskable-512.png',
    _encodePng(512, 512, renderer.render(512, maskable: true)),
  );
}

void _writeBytes(String path, Uint8List bytes) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes, flush: true);
}

// ---------------------------------------------------------------------------
// Core RGBA Canvas & Vector Math Helpers
// ---------------------------------------------------------------------------

final class _Color {
  const _Color(this.r, this.g, this.b, [this.a = 1.0]);

  const _Color.hex(int rgb, [this.a = 1.0])
    : r = ((rgb >> 16) & 0xFF) / 255.0,
      g = ((rgb >> 8) & 0xFF) / 255.0,
      b = (rgb & 0xFF) / 255.0;

  final double r;
  final double g;
  final double b;
  final double a;

  _Color withAlpha(double alpha) => _Color(r, g, b, (alpha).clamp(0.0, 1.0));

  static _Color lerp(_Color a, _Color b, double t) {
    final k = t.clamp(0.0, 1.0);
    return _Color(
      a.r + (b.r - a.r) * k,
      a.g + (b.g - a.g) * k,
      a.b + (b.b - a.b) * k,
      a.a + (b.a - a.a) * k,
    );
  }
}

final class _RgbaCanvas {
  _RgbaCanvas(this.size) : _data = Float64List(size * size * 4);

  final int size;
  // Premultiplied linear-ish sRGB working buffer (r, g, b, a in 0..1).
  final Float64List _data;

  void blendPixel(int x, int y, _Color src, double coverage) {
    if (coverage <= 0.0 || src.a <= 0.0) return;
    final sa = (src.a * coverage).clamp(0.0, 1.0);
    if (sa <= 0.0) return;
    final idx = (y * size + x) * 4;
    final invSa = 1.0 - sa;
    _data[idx] = src.r * sa + _data[idx] * invSa;
    _data[idx + 1] = src.g * sa + _data[idx + 1] * invSa;
    _data[idx + 2] = src.b * sa + _data[idx + 2] * invSa;
    _data[idx + 3] = sa + _data[idx + 3] * invSa;
  }

  Uint8List toStraightRgba8() {
    final out = Uint8List(size * size * 4);
    for (var i = 0; i < size * size; i++) {
      final idx = i * 4;
      final a = _data[idx + 3].clamp(0.0, 1.0);
      if (a <= 1e-6) continue;
      final invA = 1.0 / a;
      out[idx] = (_data[idx] * invA * 255.0).round().clamp(0, 255);
      out[idx + 1] = (_data[idx + 1] * invA * 255.0).round().clamp(0, 255);
      out[idx + 2] = (_data[idx + 2] * invA * 255.0).round().clamp(0, 255);
      out[idx + 3] = (a * 255.0).round().clamp(0, 255);
    }
    return out;
  }
}

double _clamp01(double v) => v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);

double _smoothCoverage(double signedDist, double pixelWidth) {
  return _clamp01(0.5 - signedDist / pixelWidth);
}

/// Signed distance to a continuous superellipse (macOS-style squircle) centered
/// at `(cx, cy)` with half-extent `halfSize` and exponent `power`.
double _sdSquircle(
  double x,
  double y, {
  double cx = 0.5,
  double cy = 0.5,
  double halfSize = 0.44,
  double power = 4.6,
}) {
  final dx = (x - cx).abs();
  final dy = (y - cy).abs();
  if (dx == 0.0 && dy == 0.0) return -halfSize;
  final nx = dx / halfSize;
  final ny = dy / halfSize;
  final f = math.pow(nx, power) + math.pow(ny, power);
  // First-order gradient correction makes the distance Euclidean near the rim.
  final fPow = math.pow(f, 1.0 / power).toDouble();
  final gx = nx == 0.0 ? 0.0 : math.pow(nx, power - 1.0).toDouble();
  final gy = ny == 0.0 ? 0.0 : math.pow(ny, power - 1.0).toDouble();
  final gradNorm =
      math.pow(f, (1.0 / power) - 1.0).toDouble() * math.sqrt(gx * gx + gy * gy);
  if (gradNorm < 1e-6) return (fPow - 1.0) * halfSize;
  return (fPow - 1.0) * halfSize / gradNorm;
}

/// Signed distance to a rounded rectangle centered at `(cx, cy)`.
double _sdRoundedRect(
  double x,
  double y, {
  required double cx,
  required double cy,
  required double halfW,
  required double halfH,
  required double radius,
}) {
  final qx = (x - cx).abs() - (halfW - radius);
  final qy = (y - cy).abs() - (halfH - radius);
  final outside = math.sqrt(
    math.max(qx, 0.0) * math.max(qx, 0.0) +
        math.max(qy, 0.0) * math.max(qy, 0.0),
  );
  final inside = math.min(math.max(qx, qy), 0.0);
  return outside + inside - radius;
}

/// Distance from `(px, py)` to line segment `(ax, ay)-(bx, by)`.
double _distToSegment(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final vx = bx - ax;
  final vy = by - ay;
  final wx = px - ax;
  final wy = py - ay;
  final len2 = vx * vx + vy * vy;
  final t = len2 > 1e-12 ? _clamp01((wx * vx + wy * vy) / len2) : 0.0;
  final dx = px - (ax + vx * t);
  final dy = py - (ay + vy * t);
  return math.sqrt(dx * dx + dy * dy);
}

/// Signed distance to a closed polygon given as `(x, y)` vertices.
double _sdPolygon(double px, double py, List<(double, double)> pts) {
  var minDist2 = double.infinity;
  var inside = false;
  final n = pts.length;
  for (var i = 0, j = n - 1; i < n; j = i++) {
    final (ax, ay) = pts[j];
    final (bx, by) = pts[i];
    final d = _distToSegment(px, py, ax, ay, bx, by);
    final d2 = d * d;
    if (d2 < minDist2) minDist2 = d2;
    final crosses =
        ((ay > py) != (by > py)) &&
        (px < (bx - ax) * (py - ay) / (by - ay) + ax);
    if (crosses) inside = !inside;
  }
  final dist = math.sqrt(minDist2);
  return inside ? -dist : dist;
}

/// Evaluates a quadratic Bezier at parameter `t`.
(double, double) _evalQuad(
  double x0,
  double y0,
  double cx,
  double cy,
  double x1,
  double y1,
  double t,
) {
  final mt = 1.0 - t;
  return (
    mt * mt * x0 + 2.0 * mt * t * cx + t * t * x1,
    mt * mt * y0 + 2.0 * mt * t * cy + t * t * y1,
  );
}

/// Exact Euclidean distance from point `(px, py)` to a quadratic Bezier curve
/// `(x0, y0)-(cx, cy)-(x1, y1)` using analytical cubic root solving.
double _distToQuadBezier(
  double px,
  double py,
  double x0,
  double y0,
  double cx,
  double cy,
  double x1,
  double y1,
) {
  final ax = cx - x0;
  final ay = cy - y0;
  final bx = x0 - 2.0 * cx + x1;
  final by = y0 - 2.0 * cy + y1;
  final dx0 = x0 - px;
  final dy0 = y0 - py;

  final bDotB = bx * bx + by * by;
  if (bDotB < 1e-12) {
    // Degenerate linear segment.
    return _distToSegment(px, py, x0, y0, x1, y1);
  }

  final kk = 1.0 / bDotB;
  final kx = kk * (ax * bx + ay * by);
  final ky = kk * (2.0 * (ax * ax + ay * ay) + (dx0 * bx + dy0 * by)) / 3.0;
  final kz = kk * (dx0 * ax + dy0 * ay);

  final p = ky - kx * kx;
  final p3 = p * p * p;
  final q = kx * (2.0 * kx * kx - 3.0 * ky) + kz;
  var h = q * q + 4.0 * p3;

  double evalDist2(double t) {
    final ct = _clamp01(t);
    final (qx, qy) = _evalQuad(x0, y0, cx, cy, x1, y1, ct);
    final ex = qx - px;
    final ey = qy - py;
    return ex * ex + ey * ey;
  }

  double best;
  if (h >= 0.0) {
    h = math.sqrt(h);
    final u = (h - q) * 0.5;
    final v = (-h - q) * 0.5;
    final cu = u < 0.0 ? -math.pow(-u, 1.0 / 3.0) : math.pow(u, 1.0 / 3.0);
    final cv = v < 0.0 ? -math.pow(-v, 1.0 / 3.0) : math.pow(v, 1.0 / 3.0);
    final t = (cu + cv).toDouble() - kx;
    best = evalDist2(t);
  } else {
    final z = math.sqrt(-p);
    final v = math.acos((q / (p * z * 2.0)).clamp(-1.0, 1.0)) / 3.0;
    final m = math.cos(v);
    final n = math.sin(v) * 1.7320508075688772;
    final t0 = (m + m) * z - kx;
    final t1 = (-n - m) * z - kx;
    final t2 = (n - m) * z - kx;
    best = math.min(evalDist2(t0), math.min(evalDist2(t1), evalDist2(t2)));
  }

  // Always check endpoints for numerical robustness.
  best = math.min(best, evalDist2(0.0));
  best = math.min(best, evalDist2(1.0));
  return math.sqrt(best);
}

// ---------------------------------------------------------------------------
// Base Icon Renderer Contract
// ---------------------------------------------------------------------------

abstract base class _IconRenderer {
  Uint8List render(int size, {required bool maskable});
}

// ---------------------------------------------------------------------------
// Icon 1: apps/maltese_reader ("Noir Book & Falcon Nib")
// ---------------------------------------------------------------------------

final class _MalteseReaderIconRenderer extends _IconRenderer {
  static const _Color _bgTop = _Color.hex(0x231E19);
  static const _Color _bgBottom = _Color.hex(0x13110F);
  static const _Color _rimTop = _Color.hex(0xE8BC5D);
  static const _Color _rimBottom = _Color.hex(0x8D6428);
  static const _Color _coverDark = _Color.hex(0x6E4C1E);
  static const _Color _coverMid = _Color.hex(0x9A6E31);
  static const _Color _pageBright = _Color.hex(0xFAF3E3);
  static const _Color _pageWarm = _Color.hex(0xEFE3CC);
  static const _Color _pageGutter = _Color.hex(0xC2AE8D);
  static const _Color _textHint = _Color.hex(0xA69274);
  static const _Color _goldLight = _Color.hex(0xF6D377);
  static const _Color _goldMid = _Color.hex(0xD9A441);
  static const _Color _goldDeep = _Color.hex(0xAD7820);
  static const _Color _inkDark = _Color.hex(0x181410);

  late final List<(double, double)> _leftPage = _buildLeftPagePoly();
  late final List<(double, double)> _rightPage = _buildRightPagePoly();
  late final List<(double, double)> _coverPoly = _buildCoverPoly();
  late final List<(double, double)> _nibOuter = _buildFalconNibPoly();
  late final List<(double, double)> _leftWing = _buildWingPoly(sign: -1.0);
  late final List<(double, double)> _rightWing = _buildWingPoly(sign: 1.0);

  static List<(double, double)> _buildLeftPagePoly() {
    final pts = <(double, double)>[];
    const steps = 16;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      pts.add(_evalQuad(0.155, 0.395, 0.335, 0.315, 0.500, 0.440, t));
    }
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      pts.add(_evalQuad(0.500, 0.785, 0.330, 0.698, 0.145, 0.745, t));
    }
    return pts;
  }

  static List<(double, double)> _buildRightPagePoly() {
    final pts = <(double, double)>[];
    const steps = 16;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      pts.add(_evalQuad(0.500, 0.440, 0.665, 0.315, 0.845, 0.395, t));
    }
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      pts.add(_evalQuad(0.855, 0.745, 0.670, 0.698, 0.500, 0.785, t));
    }
    return pts;
  }

  static List<(double, double)> _buildCoverPoly() {
    final pts = <(double, double)>[];
    const steps = 14;
    pts.add((0.120, 0.445));
    pts.add((0.880, 0.445));
    pts.add((0.892, 0.785));
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      pts.add(_evalQuad(0.892, 0.785, 0.695, 0.758, 0.500, 0.835, t));
    }
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      pts.add(_evalQuad(0.500, 0.835, 0.305, 0.758, 0.108, 0.785, t));
    }
    return pts;
  }

  // Sculpted Art-Deco fountain-pen nib crest rising from the center spine.
  static List<(double, double)> _buildFalconNibPoly() => const [
    (0.500, 0.155), // Sharp nib apex
    (0.568, 0.295), // Right upper bevel
    (0.600, 0.405), // Right nib shoulder
    (0.548, 0.555), // Right taper
    (0.534, 0.695), // Right ferrule base
    (0.500, 0.735), // Center spine keel
    (0.466, 0.695), // Left ferrule base
    (0.452, 0.555), // Left taper
    (0.400, 0.405), // Left nib shoulder
    (0.432, 0.295), // Left upper bevel
  ];

  // Sleek Art-Deco swept falcon wing silhouette (primary + secondary pinion
  // notch) flanking the fountain nib gracefully above the open spread.
  static List<(double, double)> _buildWingPoly({required double sign}) => [
    (0.500 + sign * 0.088, 0.315),
    (0.500 + sign * 0.295, 0.228), // Swept outer wingtip
    (0.500 + sign * 0.258, 0.300), // Primary feather step
    (0.500 + sign * 0.215, 0.308), // Feather notch
    (0.500 + sign * 0.236, 0.352), // Secondary feather tip
    (0.500 + sign * 0.114, 0.408), // Wing root meeting nib shoulder
  ];

  @override
  Uint8List render(int size, {required bool maskable}) {
    final canvas = _RgbaCanvas(size);
    final ss = size <= 48 ? 4 : (size <= 128 ? 2 : 1);
    final invSs = 1.0 / ss;
    final subWeight = 1.0 / (ss * ss);
    final pxWidth = 1.15 / size;
    final fgScale = maskable ? 0.76 : 1.0;

    for (var py = 0; py < size; py++) {
      for (var px = 0; px < size; px++) {
        var accR = 0.0;
        var accG = 0.0;
        var accB = 0.0;
        var accA = 0.0;

        for (var sy = 0; sy < ss; sy++) {
          for (var sx = 0; sx < ss; sx++) {
            final u = (px + (sx + 0.5) * invSs) / size;
            final v = (py + (sy + 0.5) * invSs) / size;
            final sample = _sample(
              u,
              v,
              size: size,
              pxWidth: pxWidth,
              maskable: maskable,
              fgScale: fgScale,
            );
            accR += sample.r * sample.a * subWeight;
            accG += sample.g * sample.a * subWeight;
            accB += sample.b * sample.a * subWeight;
            accA += sample.a * subWeight;
          }
        }

        if (accA > 1e-6) {
          final invA = 1.0 / accA;
          canvas.blendPixel(
            px,
            py,
            _Color(accR * invA, accG * invA, accB * invA, accA),
            1.0,
          );
        }
      }
    }
    return canvas.toStraightRgba8();
  }

  _Color _sample(
    double u,
    double v, {
    required int size,
    required double pxWidth,
    required bool maskable,
    required double fgScale,
  }) {
    var r = 0.0;
    var g = 0.0;
    var b = 0.0;
    var a = 0.0;

    void over(_Color c, double cov) {
      final sa = (c.a * cov).clamp(0.0, 1.0);
      if (sa <= 0.0) return;
      final inv = 1.0 - sa;
      r = c.r * sa + r * inv;
      g = c.g * sa + g * inv;
      b = c.b * sa + b * inv;
      a = sa + a * inv;
    }

    // 1. Background squircle (or full-bleed opaque fill for maskable icons).
    final bgCov = maskable
        ? 1.0
        : _smoothCoverage(_sdSquircle(u, v, halfSize: 0.455), pxWidth);
    if (bgCov <= 0.0) return const _Color(0, 0, 0, 0);

    var bg = _Color.lerp(_bgTop, _bgBottom, _clamp01((v - 0.06) / 0.88));
    // Subtle warm spotlight behind the falcon & open book.
    final gx = u - 0.50;
    final gy = v - 0.44;
    final glow = math.exp(-(gx * gx + gy * gy) * 6.5);
    bg = _Color.lerp(bg, const _Color.hex(0x423018), glow * 0.45);
    over(bg, bgCov);

    // Subtle warm gold border on standard icons.
    if (!maskable) {
      final sd = _sdSquircle(u, v, halfSize: 0.455);
      final borderW = math.max(0.017, 1.25 / size);
      final innerCov = _smoothCoverage(sd + borderW, pxWidth);
      final rimCov = (bgCov - innerCov).clamp(0.0, 1.0);
      if (rimCov > 0.0) {
        final rimCol = _Color.lerp(_rimTop, _rimBottom, v);
        over(rimCol.withAlpha(0.85), rimCov);
      }
    }

    // Map foreground coordinates for maskable safe-zone padding.
    final fu = 0.5 + (u - 0.5) / fgScale;
    final fv = 0.5 + (v - 0.5) / fgScale;
    final fgPx = pxWidth / fgScale;

    // 2. Book hard-cover base & gilt bottom ledge.
    final coverSd = _sdPolygon(fu, fv, _coverPoly);
    final coverCov = _smoothCoverage(coverSd, fgPx);
    if (coverCov > 0.0) {
      final coverCol = _Color.lerp(
        _coverMid,
        _coverDark,
        _clamp01((fv - 0.55) / 0.28),
      );
      over(coverCol, coverCov * bgCov);
    }

    // 3. Open 2-up ivory/parchment book spread.
    final leftSd = _sdPolygon(fu, fv, _leftPage);
    final rightSd = _sdPolygon(fu, fv, _rightPage);
    final pageSd = math.min(leftSd, rightSd);
    final pageCov = _smoothCoverage(pageSd, fgPx);
    if (pageCov > 0.0) {
      final distFromSpine = (fu - 0.50).abs();
      // Page curvature highlight: bright over page crest, shaded in gutter.
      final crest = math.exp(-math.pow((distFromSpine - 0.17) / 0.14, 2.0));
      var pageCol = _Color.lerp(_pageWarm, _pageBright, crest * 0.85);
      final gutterShadow = math.exp(-math.pow(distFromSpine / 0.068, 2.0));
      pageCol = _Color.lerp(pageCol, _pageGutter, gutterShadow * 0.88);
      // Slight bottom warmth/shadow along page edge.
      pageCol = _Color.lerp(
        pageCol,
        const _Color.hex(0xD8C7A8),
        _clamp01((fv - 0.64) / 0.16) * 0.45,
      );
      over(pageCol, pageCov * bgCov);

      // Subtle ruled text lines on left/right pages at >= 48px.
      if (size >= 48 && pageSd < -0.025) {
        final lineHalf = math.max(0.008, 0.65 / size);
        for (final rowY in const [0.495, 0.555, 0.615, 0.675]) {
          // Left column lines.
          final dL = _distToSegment(
            fu,
            fv,
            0.210,
            rowY - 0.012,
            0.375,
            rowY + 0.005,
          );
          final dR = _distToSegment(
            fu,
            fv,
            0.625,
            rowY + 0.005,
            0.790,
            rowY - 0.012,
          );
          final lineCov = _smoothCoverage(
            math.min(dL, dR) - lineHalf,
            fgPx,
          );
          if (lineCov > 0.0) {
            over(_textHint.withAlpha(0.55), lineCov * pageCov * bgCov);
          }
        }
      }

      // Crisp dark center spine crease line.
      final spineDist = _distToSegment(fu, fv, 0.500, 0.440, 0.500, 0.788);
      final spineW = math.max(0.008, 0.75 / size);
      final spineCov = _smoothCoverage(spineDist - spineW, fgPx);
      if (spineCov > 0.0) {
        over(_inkDark.withAlpha(0.55), spineCov * pageCov * bgCov);
      }
    }

    // 4. Swept Art-Deco falcon wings flanking the nib.
    final wingSd = math.min(
      _sdPolygon(fu, fv, _leftWing),
      _sdPolygon(fu, fv, _rightWing),
    );
    final wingHaloW = math.max(0.010, 0.9 / size);
    final wingHalo = _smoothCoverage(wingSd - wingHaloW, fgPx);
    if (wingHalo > 0.0) {
      over(_inkDark.withAlpha(0.88), wingHalo * bgCov);
    }
    final wingCov = _smoothCoverage(wingSd, fgPx);
    if (wingCov > 0.0) {
      final isRight = fu >= 0.50;
      final wingCol = isRight
          ? _Color.lerp(_goldLight, _goldMid, _clamp01((fv - 0.22) / 0.19))
          : _Color.lerp(_goldMid, _goldDeep, _clamp01((fv - 0.22) / 0.19));
      over(wingCol, wingCov * bgCov);
    }

    // 5. Bold antique-gold fountain nib / falcon emblem rising from center.
    final nibSd = _sdPolygon(fu, fv, _nibOuter);
    final nibOutlineW = math.max(0.011, 0.95 / size);
    final nibHaloCov = _smoothCoverage(nibSd - nibOutlineW, fgPx);
    if (nibHaloCov > 0.0) {
      over(_inkDark.withAlpha(0.92), nibHaloCov * bgCov);
    }

    final nibCov = _smoothCoverage(nibSd, fgPx);
    if (nibCov > 0.0) {
      final isRight = fu >= 0.50;
      final tVert = _clamp01((fv - 0.15) / 0.58);
      final nibCol = isRight
          ? _Color.lerp(_goldLight, _goldMid, tVert)
          : _Color.lerp(_goldMid, _goldDeep, tVert);
      over(nibCol, nibCov * bgCov);

      // Fountain-nib center slit + circular breather hole (dark espresso ink).
      final slitDist = _distToSegment(fu, fv, 0.500, 0.165, 0.500, 0.425);
      final slitW = math.max(0.009, 0.85 / size);
      final holeR = math.max(0.032, 1.35 / size);
      final holeDist = math.sqrt(
        (fu - 0.500) * (fu - 0.500) + (fv - 0.435) * (fv - 0.435),
      );
      final cutSd = math.min(slitDist - slitW, holeDist - holeR);
      final cutCov = _smoothCoverage(cutSd, fgPx);
      if (cutCov > 0.0) {
        over(_inkDark, cutCov * nibCov * bgCov);
      }

      // Gold collar band across nib ferrule for crisp Art-Deco detail.
      if (size >= 32) {
        final collarDist = _distToSegment(fu, fv, 0.456, 0.582, 0.544, 0.582);
        final collarCov = _smoothCoverage(collarDist - 0.010, fgPx);
        if (collarCov > 0.0) {
          over(_inkDark.withAlpha(0.85), collarCov * nibCov * bgCov);
        }
      }
    }

    if (a <= 1e-6) return const _Color(0, 0, 0, 0);
    return _Color(r / a, g / a, b / a, a);
  }
}

// ---------------------------------------------------------------------------
// Icon 2: apps/gallery_bench ("GPU Bezier & Vector Serif Studio")
// ---------------------------------------------------------------------------

final class _GalleryBenchIconRenderer extends _IconRenderer {
  _GalleryBenchIconRenderer(this.glyph) {
    // Transform EBGaramond 'S' font coordinates (Y-up) into normalized icon
    // foreground coordinates (Y-down), optically centered at (0.50, 0.515).
    final gh = (glyph.yMax - glyph.yMin).toDouble();
    const targetHeight = 0.65;
    final scale = targetHeight / gh;
    final cx = 0.5 * (glyph.xMin + glyph.xMax);
    final cy = 0.5 * (glyph.yMin + glyph.yMax);

    (double, double) mapPt(double x, double y) => (
      0.50 + (x - cx) * scale,
      0.515 - (y - cy) * scale,
    );

    _curves = [
      for (final c in glyph.curves)
        _QuadCurve.fromPoints(
          mapPt(c.x0, c.y0),
          mapPt(c.cx, c.cy),
          mapPt(c.x1, c.y1),
        ),
    ];

    // Anchor two sweeping quadratic Bezier control cages directly onto the
    // real EBGaramond 'S' upper-left and lower-right outer bowl extremum
    // vertices so the cyan handles + amber off-curve vertices frame the glyph
    // cleanly at every size from 16x16 to 1024x1024.
    final topApex = _nearestOnCurvePoint(0.51, 0.18);
    final upperLeftFlank = _nearestOnCurvePoint(0.32, 0.36);
    _upperTriad = _HandleTriad(
      p0x: upperLeftFlank.$1,
      p0y: upperLeftFlank.$2,
      cx: 0.235,
      cy: 0.195,
      p1x: topApex.$1,
      p1y: topApex.$2,
      curve: _QuadCurve.fromPoints(
        upperLeftFlank,
        (upperLeftFlank.$1 - 0.015, topApex.$2 + 0.005),
        topApex,
      ),
    );

    final lowerRightFlank = _nearestOnCurvePoint(0.69, 0.65);
    final bottomApex = _nearestOnCurvePoint(0.49, 0.84);
    _lowerTriad = _HandleTriad(
      p0x: lowerRightFlank.$1,
      p0y: lowerRightFlank.$2,
      cx: 0.765,
      cy: 0.815,
      p1x: bottomApex.$1,
      p1y: bottomApex.$2,
      curve: _QuadCurve.fromPoints(
        lowerRightFlank,
        (lowerRightFlank.$1 + 0.015, bottomApex.$2 - 0.005),
        bottomApex,
      ),
    );

    // Compute glyph normalized bounding box for fast rejection outside bbox.
    var minX = 1.0;
    var minY = 1.0;
    var maxX = 0.0;
    var maxY = 0.0;
    for (final c in _curves) {
      minX = math.min(minX, math.min(c.x0, math.min(c.cx, c.x1)));
      minY = math.min(minY, math.min(c.y0, math.min(c.cy, c.y1)));
      maxX = math.max(maxX, math.max(c.x0, math.max(c.cx, c.x1)));
      maxY = math.max(maxY, math.max(c.y0, math.max(c.cy, c.y1)));
    }
    _bboxMinX = minX - 0.06;
    _bboxMinY = minY - 0.06;
    _bboxMaxX = maxX + 0.06;
    _bboxMaxY = maxY + 0.06;
  }

  final _GlyphOutline glyph;
  late final List<_QuadCurve> _curves;
  late final _HandleTriad _upperTriad;
  late final _HandleTriad _lowerTriad;
  late final double _bboxMinX;
  late final double _bboxMinY;
  late final double _bboxMaxX;
  late final double _bboxMaxY;

  static const _Color _bgTop = _Color.hex(0x162236);
  static const _Color _bgBottom = _Color.hex(0x0B101B);
  static const _Color _rimTop = _Color.hex(0x38BDF8);
  static const _Color _rimBottom = _Color.hex(0x6366F1);
  static const _Color _glyphTop = _Color.hex(0xFFFFFF);
  static const _Color _glyphBottom = _Color.hex(0xDCE7F5);
  static const _Color _cyan = _Color.hex(0x38BDF8);
  static const _Color _cyanBright = _Color.hex(0x7DD3FC);
  static const _Color _amber = _Color.hex(0xF59E0B);
  static const _Color _amberBright = _Color.hex(0xFCD34D);
  static const _Color _slateDark = _Color.hex(0x0B111D);

  (double, double) _nearestOnCurvePoint(double targetX, double targetY) {
    var best = (_curves.first.x0, _curves.first.y0);
    var bestDist2 = double.infinity;
    for (final c in _curves) {
      for (final pt in [(c.x0, c.y0), (c.x1, c.y1)]) {
        final dx = pt.$1 - targetX;
        final dy = pt.$2 - targetY;
        final d2 = dx * dx + dy * dy;
        if (d2 < bestDist2) {
          bestDist2 = d2;
          best = pt;
        }
      }
    }
    return best;
  }

  /// Exact Lengyel Slug winding number + analytical distance to the real
  /// EBGaramond `'S'` quadratic Bezier outline.
  double _sdGlyphS(double x, double y) {
    if (x < _bboxMinX || x > _bboxMaxX || y < _bboxMinY || y > _bboxMaxY) {
      return 1.0;
    }
    var winding = 0;
    var minDist = double.infinity;
    for (final c in _curves) {
      // Exact Slug root-code classification for horizontal ray to +infinity:
      // p0 -> bit 0, control point -> bit 1, p1 -> bit 2.
      final slugShift =
          (c.y0 > y ? 1 : 0) | (c.cy > y ? 2 : 0) | (c.y1 > y ? 4 : 0);
      final code = (0x2E74 >> (slugShift * 2)) & 3;
      if (code != 0) {
        final a = c.y0 - 2.0 * c.cy + c.y1;
        final b = c.y0 - c.cy;
        final cc = c.y0 - y;
        double t1;
        double t2;
        if (a.abs() < 1e-9) {
          final t = (b.abs() > 1e-12) ? (cc / (2.0 * b)) : -1.0;
          t1 = t;
          t2 = t;
        } else {
          final disc = math.sqrt(math.max(0.0, b * b - a * cc));
          t1 = (b - disc) / a;
          t2 = (b + disc) / a;
        }
        if ((code & 1) != 0) {
          final xAt = (1.0 - t1) * (1.0 - t1) * c.x0 +
              2.0 * (1.0 - t1) * t1 * c.cx +
              t1 * t1 * c.x1;
          if (xAt > x) winding += 1;
        }
        if ((code & 2) != 0) {
          final xAt = (1.0 - t2) * (1.0 - t2) * c.x0 +
              2.0 * (1.0 - t2) * t2 * c.cx +
              t2 * t2 * c.x1;
          if (xAt > x) winding -= 1;
        }
      }

      // Cheap AABB cull before exact cubic distance evaluation.
      final dxBox = math.max(
        math.max(c.minX - x, x - c.maxX),
        0.0,
      );
      final dyBox = math.max(
        math.max(c.minY - y, y - c.maxY),
        0.0,
      );
      if (dxBox * dxBox + dyBox * dyBox < minDist * minDist) {
        final d = _distToQuadBezier(x, y, c.x0, c.y0, c.cx, c.cy, c.x1, c.y1);
        if (d < minDist) minDist = d;
      }
    }
    return winding != 0 ? -minDist : minDist;
  }

  @override
  Uint8List render(int size, {required bool maskable}) {
    final canvas = _RgbaCanvas(size);
    final ss = size <= 48 ? 4 : (size <= 128 ? 2 : 1);
    final invSs = 1.0 / ss;
    final subWeight = 1.0 / (ss * ss);
    final pxWidth = 1.15 / size;
    final fgScale = maskable ? 0.76 : 1.0;

    for (var py = 0; py < size; py++) {
      for (var px = 0; px < size; px++) {
        var accR = 0.0;
        var accG = 0.0;
        var accB = 0.0;
        var accA = 0.0;

        for (var sy = 0; sy < ss; sy++) {
          for (var sx = 0; sx < ss; sx++) {
            final u = (px + (sx + 0.5) * invSs) / size;
            final v = (py + (sy + 0.5) * invSs) / size;
            final sample = _sample(
              u,
              v,
              size: size,
              pxWidth: pxWidth,
              maskable: maskable,
              fgScale: fgScale,
              upperTriad: _upperTriad,
              lowerTriad: _lowerTriad,
            );
            accR += sample.r * sample.a * subWeight;
            accG += sample.g * sample.a * subWeight;
            accB += sample.b * sample.a * subWeight;
            accA += sample.a * subWeight;
          }
        }

        if (accA > 1e-6) {
          final invA = 1.0 / accA;
          canvas.blendPixel(
            px,
            py,
            _Color(accR * invA, accG * invA, accB * invA, accA),
            1.0,
          );
        }
      }
    }
    return canvas.toStraightRgba8();
  }

  _Color _sample(
    double u,
    double v, {
    required int size,
    required double pxWidth,
    required bool maskable,
    required double fgScale,
    required _HandleTriad upperTriad,
    required _HandleTriad lowerTriad,
  }) {
    var r = 0.0;
    var g = 0.0;
    var b = 0.0;
    var a = 0.0;

    void over(_Color c, double cov) {
      final sa = (c.a * cov).clamp(0.0, 1.0);
      if (sa <= 0.0) return;
      final inv = 1.0 - sa;
      r = c.r * sa + r * inv;
      g = c.g * sa + g * inv;
      b = c.b * sa + b * inv;
      a = sa + a * inv;
    }

    // 1. Background squircle (or full-bleed opaque fill for maskable icons).
    final bgCov = maskable
        ? 1.0
        : _smoothCoverage(_sdSquircle(u, v, halfSize: 0.455), pxWidth);
    if (bgCov <= 0.0) return const _Color(0, 0, 0, 0);

    var bg = _Color.lerp(_bgTop, _bgBottom, _clamp01((v - 0.05) / 0.90));
    final g1 = math.exp(-((u - 0.32) * (u - 0.32) + (v - 0.28) * (v - 0.28)) * 5.0);
    final g2 = math.exp(-((u - 0.72) * (u - 0.72) + (v - 0.74) * (v - 0.74)) * 5.0);
    bg = _Color.lerp(bg, const _Color.hex(0x123856), g1 * 0.42);
    bg = _Color.lerp(bg, const _Color.hex(0x252154), g2 * 0.36);
    over(bg, bgCov);

    // Map foreground coordinates for maskable safe-zone padding.
    final fu = 0.5 + (u - 0.5) / fgScale;
    final fv = 0.5 + (v - 0.5) / fgScale;
    final fgPx = pxWidth / fgScale;

    // Subtle Slug em-space band grid lines at >= 48px.
    if (size >= 48) {
      final gridHalf = math.max(0.0025, 0.45 / size);
      var minGrid = double.infinity;
      for (final gPos in const [0.22, 0.36, 0.50, 0.64, 0.78]) {
        minGrid = math.min(minGrid, (fu - gPos).abs());
        minGrid = math.min(minGrid, (fv - gPos).abs());
      }
      final gridCov = _smoothCoverage(minGrid - gridHalf, fgPx);
      if (gridCov > 0.0) {
        over(_cyan.withAlpha(0.11), gridCov * bgCov);
      }
    }

    // Cyan-to-indigo crisp outer rim on standard icons.
    if (!maskable) {
      final sd = _sdSquircle(u, v, halfSize: 0.455);
      final borderW = math.max(0.017, 1.25 / size);
      final innerCov = _smoothCoverage(sd + borderW, pxWidth);
      final rimCov = (bgCov - innerCov).clamp(0.0, 1.0);
      if (rimCov > 0.0) {
        final rimCol = _Color.lerp(_rimTop, _rimBottom, (u + v) * 0.5);
        over(rimCol.withAlpha(0.85), rimCov);
      }
    }

    // 2. Soft dark shadow behind the EBGaramond 'S' glyph.
    final shadowSd = _sdGlyphS(fu - 0.012, fv - 0.018);
    if (shadowSd < 0.04) {
      final shadowCov = _smoothCoverage(shadowSd - 0.006, fgPx * 3.5);
      if (shadowCov > 0.0) {
        over(const _Color.hex(0x03060C, 0.55), shadowCov * bgCov);
      }
    }

    // 3. Real EBGaramond.ttf serif 'S' glyph (slightly boldened at <= 32px
    //    so hairlines and serifs remain crisp at favicon / taskbar size).
    final glyphSd = _sdGlyphS(fu, fv) - (size <= 32 ? 0.009 : 0.0);
    final glyphCov = _smoothCoverage(glyphSd, fgPx);
    if (glyphCov > 0.0) {
      final glyphCol = _Color.lerp(
        _glyphTop,
        _glyphBottom,
        _clamp01((fv - 0.18) / 0.66),
      );
      over(glyphCol, glyphCov * bgCov);
    }

    // 4. Electric-cyan & amber quadratic Bezier control handles + vertices.
    final handleW = size <= 32
        ? math.max(0.015, 1.0 / size)
        : math.max(0.010, 0.90 / size);
    final arcW = math.max(0.0085, 0.85 / size);
    final anchorHalf = size <= 32 ? 0.034 : 0.025;
    final ctrlRadius = size <= 32 ? 0.052 : 0.041;

    void drawTriad(_HandleTriad triad) {
      // Selected Bezier curve highlight tracing the real EBGaramond arc.
      final c = triad.curve;
      final curveDist = _distToQuadBezier(
        fu,
        fv,
        c.x0,
        c.y0,
        c.cx,
        c.cy,
        c.x1,
        c.y1,
      );
      final arcCov = _smoothCoverage(curveDist - arcW, fgPx);
      if (arcCov > 0.0) {
        over(_cyanBright.withAlpha(0.95), arcCov * bgCov);
      }

      // Two tangent legs connecting on-curve anchors to the off-curve control.
      final leg1 = _distToSegment(
        fu,
        fv,
        triad.p0x,
        triad.p0y,
        triad.cx,
        triad.cy,
      );
      final leg2 = _distToSegment(
        fu,
        fv,
        triad.cx,
        triad.cy,
        triad.p1x,
        triad.p1y,
      );
      final legDist = math.min(leg1, leg2);
      final legHaloCov = _smoothCoverage(legDist - (handleW + 0.008), fgPx);
      if (legHaloCov > 0.0) {
        over(_slateDark.withAlpha(0.75), legHaloCov * bgCov);
      }
      final legCov = _smoothCoverage(legDist - handleW, fgPx);
      if (legCov > 0.0) {
        over(_cyan, legCov * bgCov);
      }

      // Square on-curve anchor vertices (white center + electric cyan border).
      for (final (ax, ay) in [(triad.p0x, triad.p0y), (triad.p1x, triad.p1y)]) {
        final sqOuter = _sdRoundedRect(
          fu,
          fv,
          cx: ax,
          cy: ay,
          halfW: anchorHalf + 0.011,
          halfH: anchorHalf + 0.011,
          radius: 0.007,
        );
        final sqHalo = _smoothCoverage(sqOuter, fgPx);
        if (sqHalo > 0.0) {
          over(_slateDark.withAlpha(0.90), sqHalo * bgCov);
        }
        final sqBorder = _sdRoundedRect(
          fu,
          fv,
          cx: ax,
          cy: ay,
          halfW: anchorHalf,
          halfH: anchorHalf,
          radius: 0.005,
        );
        final sqCov = _smoothCoverage(sqBorder, fgPx);
        if (sqCov > 0.0) {
          over(_cyan, sqCov * bgCov);
          final sqInner = _sdRoundedRect(
            fu,
            fv,
            cx: ax,
            cy: ay,
            halfW: anchorHalf * 0.56,
            halfH: anchorHalf * 0.56,
            radius: 0.003,
          );
          final innerCov = _smoothCoverage(sqInner, fgPx);
          if (innerCov > 0.0) {
            over(_glyphTop, innerCov * bgCov);
          }
        }
      }

      // Vibrant amber circular off-curve Bezier control-point vertex.
      final cd = math.sqrt(
        (fu - triad.cx) * (fu - triad.cx) + (fv - triad.cy) * (fv - triad.cy),
      );
      final ringCov = _smoothCoverage(cd - (ctrlRadius + 0.014), fgPx);
      if (ringCov > 0.0) {
        over(_slateDark.withAlpha(0.95), ringCov * bgCov);
      }
      final dotCov = _smoothCoverage(cd - ctrlRadius, fgPx);
      if (dotCov > 0.0) {
        final hi = _clamp01(1.0 - (fv - (triad.cy - ctrlRadius)) / (ctrlRadius * 2.0));
        final dotCol = _Color.lerp(_amber, _amberBright, hi * 0.75);
        over(dotCol, dotCov * bgCov);
      }
    }

    drawTriad(upperTriad);
    drawTriad(lowerTriad);

    if (a <= 1e-6) return const _Color(0, 0, 0, 0);
    return _Color(r / a, g / a, b / a, a);
  }
}

final class _HandleTriad {
  const _HandleTriad({
    required this.p0x,
    required this.p0y,
    required this.cx,
    required this.cy,
    required this.p1x,
    required this.p1y,
    required this.curve,
  });

  final double p0x;
  final double p0y;
  final double cx;
  final double cy;
  final double p1x;
  final double p1y;
  final _QuadCurve curve;
}

// ---------------------------------------------------------------------------
// Minimal Pure-Dart TrueType (`glyf`) Quadratic Bezier Outline Extractor
// ---------------------------------------------------------------------------

final class _QuadCurve {
  const _QuadCurve({
    required this.x0,
    required this.y0,
    required this.cx,
    required this.cy,
    required this.x1,
    required this.y1,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
  });

  factory _QuadCurve.fromPoints(
    (double, double) p0,
    (double, double) c,
    (double, double) p1,
  ) {
    final (x0, y0) = p0;
    final (cx, cy) = c;
    final (x1, y1) = p1;
    return _QuadCurve(
      x0: x0,
      y0: y0,
      cx: cx,
      cy: cy,
      x1: x1,
      y1: y1,
      minX: math.min(x0, math.min(cx, x1)),
      minY: math.min(y0, math.min(cy, y1)),
      maxX: math.max(x0, math.max(cx, x1)),
      maxY: math.max(y0, math.max(cy, y1)),
    );
  }

  final double x0;
  final double y0;
  final double cx;
  final double cy;
  final double x1;
  final double y1;
  final double minX;
  final double minY;
  final double maxX;
  final double maxY;
}

final class _GlyphOutline {
  const _GlyphOutline({
    required this.xMin,
    required this.yMin,
    required this.xMax,
    required this.yMax,
    required this.curves,
  });

  final int xMin;
  final int yMin;
  final int xMax;
  final int yMax;
  final List<_QuadCurve> curves;
}

final class _TrueTypeGlyphExtractor {
  static _GlyphOutline extractGlyph(Uint8List bytes, int codePoint) {
    final data = ByteData.sublistView(bytes);
    final tables = _readTableDirectory(bytes, data);

    final head = tables['head']!;
    final cmap = tables['cmap']!;
    final loca = tables['loca']!;
    final glyf = tables['glyf']!;

    final indexToLocFormat = data.getInt16(head.offset + 50, Endian.big);
    final glyphId = _lookupCmap(data, cmap.offset, codePoint);
    if (glyphId <= 0) {
      throw StateError('Glyph for U+${codePoint.toRadixString(16)} not found.');
    }

    final int glyphOffset;
    final int nextOffset;
    if (indexToLocFormat == 0) {
      glyphOffset = data.getUint16(loca.offset + glyphId * 2, Endian.big) * 2;
      nextOffset =
          data.getUint16(loca.offset + (glyphId + 1) * 2, Endian.big) * 2;
    } else {
      glyphOffset = data.getUint32(loca.offset + glyphId * 4, Endian.big);
      nextOffset = data.getUint32(loca.offset + (glyphId + 1) * 4, Endian.big);
    }
    if (glyphOffset == nextOffset) {
      throw StateError('Glyph $glyphId has an empty outline.');
    }

    final base = glyf.offset + glyphOffset;
    final contourCount = data.getInt16(base, Endian.big);
    if (contourCount <= 0) {
      throw StateError('Expected simple TrueType glyph, got $contourCount.');
    }

    final xMin = data.getInt16(base + 2, Endian.big);
    final yMin = data.getInt16(base + 4, Endian.big);
    final xMax = data.getInt16(base + 6, Endian.big);
    final yMax = data.getInt16(base + 8, Endian.big);

    var pos = base + 10;
    final endPts = List<int>.filled(contourCount, 0);
    for (var i = 0; i < contourCount; i++) {
      endPts[i] = data.getUint16(pos, Endian.big);
      pos += 2;
    }

    final instructionLength = data.getUint16(pos, Endian.big);
    pos += 2 + instructionLength;

    final numPoints = endPts.last + 1;
    final flags = Uint8List(numPoints);
    var fi = 0;
    while (fi < numPoints) {
      final flag = bytes[pos++];
      flags[fi++] = flag;
      if ((flag & 0x08) != 0) {
        final repeat = bytes[pos++];
        for (var r = 0; r < repeat; r++) {
          flags[fi++] = flag;
        }
      }
    }

    final xs = Int32List(numPoints);
    var curX = 0;
    for (var i = 0; i < numPoints; i++) {
      final flag = flags[i];
      if ((flag & 0x02) != 0) {
        final dx = bytes[pos++];
        curX += (flag & 0x10) != 0 ? dx : -dx;
      } else if ((flag & 0x10) == 0) {
        curX += data.getInt16(pos, Endian.big);
        pos += 2;
      }
      xs[i] = curX;
    }

    final ys = Int32List(numPoints);
    var curY = 0;
    for (var i = 0; i < numPoints; i++) {
      final flag = flags[i];
      if ((flag & 0x04) != 0) {
        final dy = bytes[pos++];
        curY += (flag & 0x20) != 0 ? dy : -dy;
      } else if ((flag & 0x20) == 0) {
        curY += data.getInt16(pos, Endian.big);
        pos += 2;
      }
      ys[i] = curY;
    }

    final curves = <_QuadCurve>[];
    var start = 0;
    for (final end in endPts) {
      final pts = <(double, double, bool)>[
        for (var i = start; i <= end; i++)
          (xs[i].toDouble(), ys[i].toDouble(), (flags[i] & 0x01) != 0),
      ];
      _appendContourCurves(pts, curves);
      start = end + 1;
    }

    return _GlyphOutline(
      xMin: xMin,
      yMin: yMin,
      xMax: xMax,
      yMax: yMax,
      curves: curves,
    );
  }

  static void _appendContourCurves(
    List<(double, double, bool)> pts,
    List<_QuadCurve> out,
  ) {
    final n = pts.length;
    if (n < 2) return;

    // Expand TrueType implicit on-curve midpoints into an ordered list of
    // (p0, ctrl, p1) quadratic Bezier segments.
    final firstOnIdx = pts.indexWhere((p) => p.$3);
    (double, double) cur;
    int startIdx;
    if (firstOnIdx >= 0) {
      cur = (pts[firstOnIdx].$1, pts[firstOnIdx].$2);
      startIdx = firstOnIdx + 1;
    } else {
      // All off-curve contour: start at midpoint of last and first points.
      cur = (
        0.5 * (pts.last.$1 + pts.first.$1),
        0.5 * (pts.last.$2 + pts.first.$2),
      );
      startIdx = 0;
    }
    final contourStart = cur;

    var i = 0;
    while (i < n) {
      final idx = (startIdx + i) % n;
      final (px, py, onCurve) = pts[idx];
      if (onCurve) {
        final next = (px, py);
        if (next != cur) {
          final mid = (0.5 * (cur.$1 + next.$1), 0.5 * (cur.$2 + next.$2));
          out.add(_QuadCurve.fromPoints(cur, mid, next));
          cur = next;
        }
        i += 1;
      } else {
        final ctrl = (px, py);
        final nextIdx = (startIdx + i + 1) % n;
        final (nx, ny, nextOn) = pts[nextIdx];
        if (nextOn) {
          final endPt = (nx, ny);
          out.add(_QuadCurve.fromPoints(cur, ctrl, endPt));
          cur = endPt;
          i += 2;
        } else {
          final mid = (0.5 * (ctrl.$1 + nx), 0.5 * (ctrl.$2 + ny));
          out.add(_QuadCurve.fromPoints(cur, ctrl, mid));
          cur = mid;
          i += 1;
        }
      }
    }

    if (cur != contourStart) {
      final mid = (
        0.5 * (cur.$1 + contourStart.$1),
        0.5 * (cur.$2 + contourStart.$2),
      );
      out.add(_QuadCurve.fromPoints(cur, mid, contourStart));
    }
  }

  static Map<String, ({int offset, int length})> _readTableDirectory(
    Uint8List bytes,
    ByteData data,
  ) {
    final numTables = data.getUint16(4, Endian.big);
    final result = <String, ({int offset, int length})>{};
    for (var i = 0; i < numTables; i++) {
      final entry = 12 + i * 16;
      final tag = String.fromCharCodes(bytes.sublist(entry, entry + 4));
      final offset = data.getUint32(entry + 8, Endian.big);
      final length = data.getUint32(entry + 12, Endian.big);
      result[tag] = (offset: offset, length: length);
    }
    return result;
  }

  static int _lookupCmap(ByteData data, int cmapOffset, int codePoint) {
    final numSubtables = data.getUint16(cmapOffset + 2, Endian.big);
    int? format4Offset;
    int? format12Offset;

    for (var i = 0; i < numSubtables; i++) {
      final rec = cmapOffset + 4 + i * 8;
      final platformId = data.getUint16(rec, Endian.big);
      final encodingId = data.getUint16(rec + 2, Endian.big);
      final subOffset = cmapOffset + data.getUint32(rec + 4, Endian.big);
      final format = data.getUint16(subOffset, Endian.big);
      if (format == 12 &&
          ((platformId == 3 && encodingId == 10) || platformId == 0)) {
        format12Offset = subOffset;
      } else if (format == 4 &&
          ((platformId == 3 && encodingId == 1) || platformId == 0)) {
        format4Offset ??= subOffset;
      }
    }

    if (format12Offset != null) {
      final numGroups = data.getUint32(format12Offset + 12, Endian.big);
      for (var i = 0; i < numGroups; i++) {
        final g = format12Offset + 16 + i * 12;
        final startChar = data.getUint32(g, Endian.big);
        final endChar = data.getUint32(g + 4, Endian.big);
        final startGlyph = data.getUint32(g + 8, Endian.big);
        if (codePoint >= startChar && codePoint <= endChar) {
          return startGlyph + (codePoint - startChar);
        }
      }
    }

    if (format4Offset != null && codePoint <= 0xFFFF) {
      final segCount = data.getUint16(format4Offset + 6, Endian.big) >> 1;
      final endCodes = format4Offset + 14;
      final startCodes = endCodes + segCount * 2 + 2;
      final idDeltas = startCodes + segCount * 2;
      final idRangeOffsets = idDeltas + segCount * 2;

      for (var i = 0; i < segCount; i++) {
        final endCode = data.getUint16(endCodes + i * 2, Endian.big);
        if (codePoint > endCode) continue;
        final startCode = data.getUint16(startCodes + i * 2, Endian.big);
        if (codePoint < startCode) return 0;
        final idDelta = data.getInt16(idDeltas + i * 2, Endian.big);
        final rangeOffPos = idRangeOffsets + i * 2;
        final idRangeOffset = data.getUint16(rangeOffPos, Endian.big);
        if (idRangeOffset == 0) {
          return (codePoint + idDelta) & 0xFFFF;
        }
        final glyphIndexAddr =
            rangeOffPos + idRangeOffset + (codePoint - startCode) * 2;
        final glyphIndex = data.getUint16(glyphIndexAddr, Endian.big);
        return glyphIndex == 0 ? 0 : ((glyphIndex + idDelta) & 0xFFFF);
      }
    }
    return 0;
  }
}

// ---------------------------------------------------------------------------
// Pure-Dart RGBA8 PNG Encoder (`ZLibEncoder`) & Multi-Size PNG-in-ICO Packer
// ---------------------------------------------------------------------------

final Uint32List _crc32Table = () {
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c;
  }
  return table;
}();

Uint8List _encodePng(int width, int height, Uint8List rgba) {
  final stride = width * 4;
  // Use PNG Sub filter (type 1) on every scanline for compact lossless output.
  final filtered = Uint8List(height * (1 + stride));
  for (var y = 0; y < height; y++) {
    final dstRow = y * (1 + stride);
    final srcRow = y * stride;
    filtered[dstRow] = 1; // Filter type: Sub
    for (var x = 0; x < stride; x++) {
      final raw = rgba[srcRow + x];
      final left = x >= 4 ? rgba[srcRow + x - 4] : 0;
      filtered[dstRow + 1 + x] = (raw - left) & 0xFF;
    }
  }

  final compressed = ZLibEncoder(level: 9).convert(filtered);
  final ihdr = Uint8List(13);
  final ihdrView = ByteData.sublistView(ihdr);
  ihdrView.setUint32(0, width, Endian.big);
  ihdrView.setUint32(4, height, Endian.big);
  ihdr[8] = 8; // Bit depth: 8 bits per channel
  ihdr[9] = 6; // Color type: Truecolor + Alpha (RGBA)
  ihdr[10] = 0; // Compression: deflate
  ihdr[11] = 0; // Filter: adaptive
  ihdr[12] = 0; // Interlace: none

  final out = BytesBuilder(copy: false)
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(_pngChunk('IHDR', ihdr))
    ..add(_pngChunk('IDAT', compressed))
    ..add(_pngChunk('IEND', const []));
  return out.takeBytes();
}

Uint8List _pngChunk(String type, List<int> payload) {
  final typeBytes = type.codeUnits;
  final out = Uint8List(12 + payload.length);
  final view = ByteData.sublistView(out);
  view.setUint32(0, payload.length, Endian.big);
  out.setRange(4, 8, typeBytes);
  out.setRange(8, 8 + payload.length, payload);
  var crc = 0xFFFFFFFF;
  for (var i = 4; i < 8 + payload.length; i++) {
    crc = _crc32Table[(crc ^ out[i]) & 0xFF] ^ (crc >>> 8);
  }
  view.setUint32(8 + payload.length, crc ^ 0xFFFFFFFF, Endian.big);
  return out;
}

/// Packs PNG frames into a standard Windows Vista+ multi-resolution `.ico`
/// binary (`ICONDIR` + `ICONDIRENTRY[]` + tightly packed PNG payloads).
Uint8List _encodePngIco(List<(int, Uint8List)> frames) {
  final headerSize = 6 + frames.length * 16;
  var totalSize = headerSize;
  for (final (_, png) in frames) {
    totalSize += png.length;
  }

  final out = Uint8List(totalSize);
  final view = ByteData.sublistView(out);
  view.setUint16(0, 0, Endian.little); // idReserved = 0
  view.setUint16(2, 1, Endian.little); // idType = 1 (ICO)
  view.setUint16(4, frames.length, Endian.little); // idCount

  var dataOffset = headerSize;
  for (var i = 0; i < frames.length; i++) {
    final (size, png) = frames[i];
    final dimByte = size >= 256 ? 0 : size;
    final entry = 6 + i * 16;
    out[entry] = dimByte; // bWidth (0 encodes 256)
    out[entry + 1] = dimByte; // bHeight (0 encodes 256)
    out[entry + 2] = 0; // bColorCount
    out[entry + 3] = 0; // bReserved
    view.setUint16(entry + 4, 1, Endian.little); // wPlanes
    view.setUint16(entry + 6, 32, Endian.little); // wBitCount
    view.setUint32(entry + 8, png.length, Endian.little); // dwBytesInRes
    view.setUint32(entry + 12, dataOffset, Endian.little); // dwImageOffset
    out.setRange(dataOffset, dataOffset + png.length, png);
    dataOffset += png.length;
  }
  return out;
}
