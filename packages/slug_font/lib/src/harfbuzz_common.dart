import 'dart:math' as math;
import 'dart:typed_data';

import 'color_glyph.dart';
import 'font_features.dart';
import 'shaping_types.dart';
import 'slug_font_face.dart';
import 'slug_glyph_key.dart';

int _nextFaceId = 1;

/// Last-resort CORS-enabled CDN URL for `harfbuzz.wasm` probed on Web only
/// after explicit URIs and all local/relative asset candidates fail (for
/// example inside DartPad's sandboxed iframe).
const String kDefaultWebWasmCdnFallbackUrl =
    'https://cdn.jsdelivr.net/gh/jtmcdole/flutter_slug@main/'
    'packages/slug_font/lib/src/wasm/harfbuzz.wasm';

/// Builds the ordered, deduplicated list of candidate `harfbuzz.wasm` URLs to
/// probe on Web.
///
/// Resolution order:
/// 1. Explicit per-call [wasmUri] (resolved against [locationHref] if relative).
/// 2. Global [defaultWasmUri] (resolved against [locationHref] if relative).
/// 3. Local test-runner and relative package/Flutter Web asset URLs derived
///    from [locationHref], [locationOrigin], and [locationPathname].
/// 4. [kDefaultWebWasmCdnFallbackUrl] as a last-resort CORS-enabled fallback.
List<String> resolveWebWasmCandidateUrls({
  required String locationHref,
  required String locationOrigin,
  required String locationPathname,
  Uri? wasmUri,
  Uri? defaultWasmUri,
}) {
  final urls = <String>[];
  final seen = <String>{};

  void addUrl(String candidate) {
    if (candidate.isNotEmpty && seen.add(candidate)) {
      urls.add(candidate);
    }
  }

  final parsedBase = Uri.tryParse(locationHref);
  final hasResolvableBase =
      parsedBase != null &&
      (parsedBase.scheme == 'http' ||
          parsedBase.scheme == 'https' ||
          parsedBase.scheme == 'file') &&
      parsedBase.hasAuthority;

  final trimmedOrigin = locationOrigin.endsWith('/')
      ? locationOrigin.substring(0, locationOrigin.length - 1)
      : locationOrigin;
  final parsedOrigin = Uri.tryParse(trimmedOrigin);
  final hasValidOrigin =
      trimmedOrigin.isNotEmpty &&
      trimmedOrigin != 'null' &&
      parsedOrigin != null &&
      (parsedOrigin.scheme == 'http' || parsedOrigin.scheme == 'https') &&
      parsedOrigin.hasAuthority;

  void addCustomUri(Uri? uri) {
    if (uri == null) {
      return;
    }
    final raw = uri.toString();
    if (raw.isEmpty) {
      return;
    }
    if (uri.hasScheme) {
      addUrl(raw);
    } else if (hasResolvableBase) {
      addUrl(parsedBase.resolveUri(uri).toString());
    } else if (hasValidOrigin) {
      addUrl(parsedOrigin.resolveUri(uri).toString());
    } else {
      addUrl(raw);
    }
  }

  // 1. Explicit per-call wasmUri, then global defaultWebWasmUri.
  addCustomUri(wasmUri);
  addCustomUri(defaultWasmUri);

  // 2. Local `dart test -p chrome` tokenized paths (`/<token>/test/...`).
  if (hasValidOrigin) {
    final testIdx = locationPathname.indexOf('/test/');
    if (testIdx >= 0) {
      final prefix = locationPathname.substring(0, testIdx);
      addUrl('$trimmedOrigin$prefix/packages/slug_font/src/wasm/harfbuzz.wasm');
    }
  }

  // 3. Local relative package and Flutter Web asset paths.
  if (hasResolvableBase) {
    for (final rel in const [
      'packages/slug_font/src/wasm/harfbuzz.wasm',
      '../packages/slug_font/src/wasm/harfbuzz.wasm',
      'assets/packages/slug_font/src/wasm/harfbuzz.wasm',
      'assets/packages/flutter_slug/assets/wasm/harfbuzz.wasm',
      'assets/packages/flutter_slug/harfbuzz/harfbuzz.wasm',
      'assets/assets/wasm/harfbuzz.wasm',
      'harfbuzz/harfbuzz.wasm',
    ]) {
      addUrl(parsedBase.resolve(rel).toString());
    }
  }

  if (hasValidOrigin) {
    addUrl('$trimmedOrigin/packages/slug_font/src/wasm/harfbuzz.wasm');
    addUrl('$trimmedOrigin/assets/packages/slug_font/src/wasm/harfbuzz.wasm');
    addUrl(
      '$trimmedOrigin/assets/packages/flutter_slug/assets/wasm/harfbuzz.wasm',
    );
  }

  // 4. Last-resort CORS-enabled CDN fallback (reached only after all local
  // candidates fail so offline/self-hosted Flutter Web apps never hit the CDN).
  addUrl(kDefaultWebWasmCdnFallbackUrl);

  return urls;
}

/// Allocates the next monotonic `faceId` in `1..SlugGlyphKey.maxFaceId`.
int allocateSlugFaceId() {
  if (_nextFaceId > SlugGlyphKey.maxFaceId) {
    throw StateError(
      'Exhausted monotonic SlugFontFace IDs '
      '(maximum ${SlugGlyphKey.maxFaceId}).',
    );
  }
  return _nextFaceId++;
}

/// Internal HarfBuzz-backed [SlugFontFace] capability for querying OpenType
/// `GDEF` ligature carets without expanding the public [SlugFontFace] contract.
abstract interface class SlugLigatureCaretFace implements SlugFontFace {
  /// Returns `GDEF` internal caret X offsets (in normalized em units relative
  /// to the glyph origin) for [glyphId], or an empty list if none are defined.
  List<double> ligatureCarets(
    int glyphId, {
    required SlugTextDirection direction,
  });
}

/// Encodes [text] as UTF-8 alongside exact bidirectional maps between UTF-8
/// byte offsets and Dart UTF-16 code-unit indices.
///
/// Paired surrogates map all 4 UTF-8 bytes to the high surrogate's UTF-16 index
/// and both UTF-16 units to the start of the 4-byte UTF-8 sequence. Unpaired
/// surrogates are encoded as U+FFFD (`EF BF BD`) mapped to their single UTF-16
/// code unit.
({Uint8List utf8Bytes, Int32List utf8ToUtf16, Int32List utf16ToUtf8})
encodeUtf8WithClusterMaps(String text) {
  final len = text.length;
  final utf16ToUtf8 = Int32List(len + 1);
  // Worst-case UTF-8 expansion from UTF-16 is 3 bytes per BMP code unit.
  final bytes = Uint8List(len * 3);
  final utf8ToUtf16Buf = Int32List(len * 3 + 1);

  var byteOffset = 0;
  var i = 0;
  while (i < len) {
    utf16ToUtf8[i] = byteOffset;
    final unit = text.codeUnitAt(i);
    if (unit < 0x80) {
      bytes[byteOffset] = unit;
      utf8ToUtf16Buf[byteOffset] = i;
      byteOffset += 1;
      i += 1;
    } else if (unit < 0x800) {
      bytes[byteOffset] = 0xC0 | (unit >> 6);
      bytes[byteOffset + 1] = 0x80 | (unit & 0x3F);
      utf8ToUtf16Buf[byteOffset] = i;
      utf8ToUtf16Buf[byteOffset + 1] = i;
      byteOffset += 2;
      i += 1;
    } else if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < len) {
      final low = text.codeUnitAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        final cp = 0x10000 + (((unit - 0xD800) << 10) | (low - 0xDC00));
        utf16ToUtf8[i + 1] = byteOffset;
        bytes[byteOffset] = 0xF0 | (cp >> 18);
        bytes[byteOffset + 1] = 0x80 | ((cp >> 12) & 0x3F);
        bytes[byteOffset + 2] = 0x80 | ((cp >> 6) & 0x3F);
        bytes[byteOffset + 3] = 0x80 | (cp & 0x3F);
        utf8ToUtf16Buf[byteOffset] = i;
        utf8ToUtf16Buf[byteOffset + 1] = i;
        utf8ToUtf16Buf[byteOffset + 2] = i;
        utf8ToUtf16Buf[byteOffset + 3] = i;
        byteOffset += 4;
        i += 2;
      } else {
        // Unpaired high surrogate -> U+FFFD.
        bytes[byteOffset] = 0xEF;
        bytes[byteOffset + 1] = 0xBF;
        bytes[byteOffset + 2] = 0xBD;
        utf8ToUtf16Buf[byteOffset] = i;
        utf8ToUtf16Buf[byteOffset + 1] = i;
        utf8ToUtf16Buf[byteOffset + 2] = i;
        byteOffset += 3;
        i += 1;
      }
    } else if (unit >= 0xD800 && unit <= 0xDFFF) {
      // Unpaired surrogate -> U+FFFD.
      bytes[byteOffset] = 0xEF;
      bytes[byteOffset + 1] = 0xBF;
      bytes[byteOffset + 2] = 0xBD;
      utf8ToUtf16Buf[byteOffset] = i;
      utf8ToUtf16Buf[byteOffset + 1] = i;
      utf8ToUtf16Buf[byteOffset + 2] = i;
      byteOffset += 3;
      i += 1;
    } else {
      bytes[byteOffset] = 0xE0 | (unit >> 12);
      bytes[byteOffset + 1] = 0x80 | ((unit >> 6) & 0x3F);
      bytes[byteOffset + 2] = 0x80 | (unit & 0x3F);
      utf8ToUtf16Buf[byteOffset] = i;
      utf8ToUtf16Buf[byteOffset + 1] = i;
      utf8ToUtf16Buf[byteOffset + 2] = i;
      byteOffset += 3;
      i += 1;
    }
  }

  utf16ToUtf8[len] = byteOffset;
  utf8ToUtf16Buf[byteOffset] = len;

  return (
    utf8Bytes: Uint8List.sublistView(bytes, 0, byteOffset),
    utf8ToUtf16: Int32List.sublistView(utf8ToUtf16Buf, 0, byteOffset + 1),
    utf16ToUtf8: utf16ToUtf8,
  );
}

/// Converts a Dart UTF-16 feature boundary into a HarfBuzz UTF-8 cluster
/// offset, preserving [SlugOpenTypeFeature.globalEnd].
int mapFeatureBoundaryToUtf8(int utf16Index, Int32List utf16ToUtf8) {
  if (utf16Index == SlugOpenTypeFeature.globalEnd) {
    return SlugOpenTypeFeature.globalEnd;
  }
  final maxIndex = utf16ToUtf8.length - 1;
  final clamped = utf16Index.clamp(0, maxIndex);
  return utf16ToUtf8[clamped];
}

/// Converts a HarfBuzz UTF-8 byte cluster offset into a Dart UTF-16 index.
int mapUtf8ClusterToUtf16(int utf8Offset, Int32List utf8ToUtf16) {
  final clamped = utf8Offset.clamp(0, utf8ToUtf16.length - 1);
  return utf8ToUtf16[clamped];
}

/// Maps [SlugTextDirection] to HarfBuzz `hb_direction_t` integer constants.
int directionToHbInt(SlugTextDirection direction) => switch (direction) {
  .auto => 0, // HB_DIRECTION_INVALID
  .ltr => 4, // HB_DIRECTION_LTR
  .rtl => 5, // HB_DIRECTION_RTL
  .ttb => 6, // HB_DIRECTION_TTB
  .btt => 7, // HB_DIRECTION_BTT
};

/// Unpacks a HarfBuzz `hb_color_t` (`HB_COLOR(b, g, r, a)` = `0xBBGGRRAA`)
/// into a pure-Dart [SlugRgbaColor].
SlugRgbaColor unpackHbColor(int hbColor) {
  final a = hbColor & 0xFF;
  final r = (hbColor >>> 8) & 0xFF;
  final g = (hbColor >>> 16) & 0xFF;
  final b = (hbColor >>> 24) & 0xFF;
  return SlugRgbaColor(r, g, b, a);
}

/// Packs opaque black `(0, 0, 0, 255)` as HarfBuzz `hb_color_t` (`0xBBGGRRAA`).
const int kHbOpaqueBlackColor = 0x000000FF;

/// Maps HarfBuzz `hb_paint_extend_t` to [SlugGradientExtend].
SlugGradientExtend gradientExtendFromHbInt(int value) => switch (value) {
  1 => .repeat,
  2 => .reflect,
  _ => .pad,
};

/// Maps HarfBuzz `hb_paint_composite_mode_t` to [SlugCompositeMode].
SlugCompositeMode compositeModeFromHbInt(int value) => switch (value) {
  3 => .srcOver,
  4 => .destOver,
  5 => .srcIn,
  7 => .srcOut,
  9 => .srcAtop,
  12 => .plus,
  13 => .screen,
  14 => .overlay,
  15 => .darken,
  16 => .lighten,
  23 => .multiply,
  _ => .srcOver,
};

/// Parses `(width, height)` from a PNG `IHDR` chunk, or returns `null` if
/// [bytes] is not a valid PNG header.
({int width, int height})? parsePngDimensions(Uint8List bytes) {
  if (bytes.length < 24) {
    return null;
  }
  // PNG magic bytes: 89 50 4E 47 0D 0A 1A 0A, followed by IHDR at 12..15.
  if (bytes[0] != 0x89 ||
      bytes[1] != 0x50 ||
      bytes[2] != 0x4E ||
      bytes[3] != 0x47 ||
      bytes[4] != 0x0D ||
      bytes[5] != 0x0A ||
      bytes[6] != 0x1A ||
      bytes[7] != 0x0A ||
      bytes[12] != 0x49 ||
      bytes[13] != 0x48 ||
      bytes[14] != 0x44 ||
      bytes[15] != 0x52) {
    return null;
  }
  final view = ByteData.sublistView(bytes);
  final width = view.getUint32(16, Endian.big);
  final height = view.getUint32(20, Endian.big);
  if (width <= 0 || height <= 0) {
    return null;
  }
  return (width: width, height: height);
}

/// Shared contour accumulator driven by HarfBuzz `hb_font_draw_glyph` callbacks
/// on both IO (FFI) and Web (Wasm) for bit-identical quadratic curves.
final class SlugOutlineBuilder {
  /// Creates a contour builder normalizing coordinates by [invUpem].
  SlugOutlineBuilder(this.invUpem);

  /// `1.0 / upem` normalization factor.
  final double invUpem;

  static const double _cubicTolerance = 1e-3;
  static const int _maxCubicDepth = 8;

  final List<SlugQuadraticBezier> _curves = [];
  double _curX = 0.0;
  double _curY = 0.0;
  double _startX = 0.0;
  double _startY = 0.0;
  bool _pathOpen = false;

  /// Handles HarfBuzz `move_to`.
  void moveTo(double toX, double toY) {
    _startX = toX * invUpem;
    _startY = toY * invUpem;
    _curX = _startX;
    _curY = _startY;
    _pathOpen = true;
  }

  /// Handles HarfBuzz `line_to`.
  void lineTo(double toX, double toY) {
    final nx = toX * invUpem;
    final ny = toY * invUpem;
    _emitLine(_curX, _curY, nx, ny);
    _curX = nx;
    _curY = ny;
  }

  /// Handles HarfBuzz `quadratic_to`.
  void quadraticTo(double controlX, double controlY, double toX, double toY) {
    final cx = controlX * invUpem;
    final cy = controlY * invUpem;
    final nx = toX * invUpem;
    final ny = toY * invUpem;
    if ((nx - _curX).abs() > 1e-9 ||
        (ny - _curY).abs() > 1e-9 ||
        (cx - _curX).abs() > 1e-9 ||
        (cy - _curY).abs() > 1e-9) {
      _curves.add(SlugQuadraticBezier(_curX, _curY, cx, cy, nx, ny));
    }
    _curX = nx;
    _curY = ny;
  }

  /// Handles HarfBuzz `cubic_to`, recursively subdividing into quadratics
  /// within `1e-3` em flatness tolerance.
  void cubicTo(
    double c1x,
    double c1y,
    double c2x,
    double c2y,
    double toX,
    double toY,
  ) {
    final x1 = c1x * invUpem;
    final y1 = c1y * invUpem;
    final x2 = c2x * invUpem;
    final y2 = c2y * invUpem;
    final x3 = toX * invUpem;
    final y3 = toY * invUpem;
    _subdivideCubic(_curX, _curY, x1, y1, x2, y2, x3, y3, 0);
    _curX = x3;
    _curY = y3;
  }

  /// Handles HarfBuzz `close_path`.
  void closePath() {
    if (_pathOpen) {
      _emitLine(_curX, _curY, _startX, _startY);
      _curX = _startX;
      _curY = _startY;
      _pathOpen = false;
    }
  }

  /// Builds an immutable [SlugGlyphOutline] for [glyphId].
  SlugGlyphOutline build(int glyphId) {
    if (_curves.isEmpty) {
      return SlugGlyphOutline.empty(glyphId);
    }
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final c in _curves) {
      if (c.minX < minX) minX = c.minX;
      if (c.minY < minY) minY = c.minY;
      if (c.maxX > maxX) maxX = c.maxX;
      if (c.maxY > maxY) maxY = c.maxY;
    }
    return SlugGlyphOutline(
      glyphId: glyphId,
      curves: List<SlugQuadraticBezier>.unmodifiable(_curves),
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
    );
  }

  void _emitLine(double x0, double y0, double x1, double y1) {
    if ((x1 - x0).abs() < 1e-7 && (y1 - y0).abs() < 1e-7) {
      return;
    }
    final mx = 0.5 * (x0 + x1);
    final my = 0.5 * (y0 + y1);
    _curves.add(SlugQuadraticBezier(x0, y0, mx, my, x1, y1));
  }

  void _subdivideCubic(
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
    int depth,
  ) {
    // Error bound of midpoint quadratic approximation to cubic Bezier:
    // max_t |C(t) - Q(t)| <= (sqrt(3) / 36) * |(P3 - 3*P2 + 3*P1 - P0)|
    final dx = x3 - 3.0 * x2 + 3.0 * x1 - x0;
    final dy = y3 - 3.0 * y2 + 3.0 * y1 - y0;
    final err = math.sqrt(dx * dx + dy * dy) * 0.04811252243246881;
    if (err <= _cubicTolerance || depth >= _maxCubicDepth) {
      final qx = 0.75 * (x1 + x2) - 0.25 * (x0 + x3);
      final qy = 0.75 * (y1 + y2) - 0.25 * (y0 + y3);
      _curves.add(SlugQuadraticBezier(x0, y0, qx, qy, x3, y3));
      return;
    }

    final x01 = 0.5 * (x0 + x1);
    final y01 = 0.5 * (y0 + y1);
    final x12 = 0.5 * (x1 + x2);
    final y12 = 0.5 * (y1 + y2);
    final x23 = 0.5 * (x2 + x3);
    final y23 = 0.5 * (y2 + y3);

    final x012 = 0.5 * (x01 + x12);
    final y012 = 0.5 * (y01 + y12);
    final x123 = 0.5 * (x12 + x23);
    final y123 = 0.5 * (y12 + y23);

    final xm = 0.5 * (x012 + x123);
    final ym = 0.5 * (y012 + y123);

    _subdivideCubic(x0, y0, x01, y01, x012, y012, xm, ym, depth + 1);
    _subdivideCubic(xm, ym, x123, y123, x23, y23, x3, y3, depth + 1);
  }
}

/// Shared `COLRv1` paint-graph collector driven by HarfBuzz `hb_font_paint_glyph`
/// callbacks on both IO and Web.
final class SlugColrV1PaintCollector {
  /// Creates a paint-graph collector for `(faceId, baseGlyphId)` normalized by
  /// [invUpem].
  SlugColrV1PaintCollector({
    required this.faceId,
    required this.baseGlyphId,
    required this.invUpem,
  }) : baseKey = SlugGlyphKey(faceId, baseGlyphId);

  /// Owning font face identifier.
  final int faceId;

  /// Base glyph identifier being painted.
  final int baseGlyphId;

  /// Composite key of the base glyph.
  final SlugGlyphKey baseKey;

  /// `1.0 / upem` normalization factor.
  final double invUpem;

  final List<SlugAffine2D> _transforms = [SlugAffine2D.identity];
  final List<({SlugGlyphKey? glyphKey, SlugAffine2D transform})> _clips = [];
  final List<List<SlugColrV1Paint>> _groups = [<SlugColrV1Paint>[]];

  ({SlugGlyphKey glyphKey, SlugAffine2D clipTransform, bool isClippedToGlyph})
  get _activeClip {
    for (var i = _clips.length - 1; i >= 0; i--) {
      final clip = _clips[i];
      if (clip.glyphKey case final key?) {
        return (
          glyphKey: key,
          clipTransform: clip.transform,
          isClippedToGlyph: true,
        );
      }
    }
    return (
      glyphKey: baseKey,
      clipTransform: .identity,
      isClippedToGlyph: false,
    );
  }

  SlugAffine2D get _currentTransform => _transforms.last;

  /// Handles `push_transform` (normalizing `dx, dy` from font units to ems).
  void pushTransform(
    double xx,
    double yx,
    double xy,
    double yy,
    double dx,
    double dy,
  ) {
    _transforms.add(
      _currentTransform.multiply(
        SlugAffine2D(
          xx: xx,
          yx: yx,
          xy: xy,
          yy: yy,
          dx: dx * invUpem,
          dy: dy * invUpem,
        ),
      ),
    );
  }

  /// Handles `pop_transform`.
  void popTransform() {
    if (_transforms.length > 1) {
      _transforms.removeLast();
    }
  }

  /// Handles `push_clip_glyph`, capturing the active 2D affine transform for
  /// this contour so transformed sub-glyphs render at their exact em position
  /// and scale.
  void pushClipGlyph(int glyphId) {
    _clips.add((
      glyphKey: SlugGlyphKey(faceId, glyphId),
      transform: _currentTransform,
    ));
  }

  /// Handles `push_clip_rectangle`.
  void pushClipRectangle() {
    _clips.add((glyphKey: null, transform: _currentTransform));
  }

  /// Handles `pop_clip`.
  void popClip() {
    if (_clips.isNotEmpty) {
      _clips.removeLast();
    }
  }

  /// Handles `color` (solid paint).
  void paintColor({required bool isForeground, required int hbColor}) {
    final rgba = unpackHbColor(hbColor);
    final clip = _activeClip;
    if (isForeground) {
      _groups.last.add(
        SlugColrV1SolidPaint(
          glyphKey: clip.glyphKey,
          alpha: rgba.a / 255.0,
          useForegroundColor: true,
          clipTransform: clip.clipTransform,
          isClippedToGlyph: clip.isClippedToGlyph,
        ),
      );
    } else {
      _groups.last.add(
        SlugColrV1SolidPaint(
          glyphKey: clip.glyphKey,
          color: rgba,
          clipTransform: clip.clipTransform,
          isClippedToGlyph: clip.isClippedToGlyph,
        ),
      );
    }
  }

  /// Handles `linear_gradient`.
  void paintLinearGradient({
    required double x0,
    required double y0,
    required double x1,
    required double y1,
    required double x2,
    required double y2,
    required List<SlugColorStop> stops,
    required SlugGradientExtend extend,
  }) {
    final clip = _activeClip;
    final t = _currentTransform;
    final (tx0, ty0) = t.transformPoint(x0 * invUpem, y0 * invUpem);
    final (tx1, ty1) = t.transformPoint(x1 * invUpem, y1 * invUpem);
    final (tx2, ty2) = t.transformPoint(x2 * invUpem, y2 * invUpem);
    _groups.last.add(
      SlugColrV1LinearGradientPaint(
        glyphKey: clip.glyphKey,
        x0: tx0,
        y0: ty0,
        x1: tx1,
        y1: ty1,
        x2: tx2,
        y2: ty2,
        stops: stops,
        extend: extend,
        clipTransform: clip.clipTransform,
        isClippedToGlyph: clip.isClippedToGlyph,
      ),
    );
  }

  /// Handles `radial_gradient`.
  void paintRadialGradient({
    required double x0,
    required double y0,
    required double r0,
    required double x1,
    required double y1,
    required double r1,
    required List<SlugColorStop> stops,
    required SlugGradientExtend extend,
  }) {
    final clip = _activeClip;
    _groups.last.add(
      SlugColrV1RadialGradientPaint(
        glyphKey: clip.glyphKey,
        cx0: x0 * invUpem,
        cy0: y0 * invUpem,
        r0: r0 * invUpem,
        cx1: x1 * invUpem,
        cy1: y1 * invUpem,
        r1: r1 * invUpem,
        stops: stops,
        extend: extend,
        clipTransform: clip.clipTransform,
        paintTransform: _currentTransform,
        isClippedToGlyph: clip.isClippedToGlyph,
      ),
    );
  }

  /// Handles `sweep_gradient`.
  void paintSweepGradient({
    required double x0,
    required double y0,
    required double startAngleRadians,
    required double endAngleRadians,
    required List<SlugColorStop> stops,
    required SlugGradientExtend extend,
  }) {
    final clip = _activeClip;
    _groups.last.add(
      SlugColrV1SweepGradientPaint(
        glyphKey: clip.glyphKey,
        centerX: x0 * invUpem,
        centerY: y0 * invUpem,
        startAngleRadians: startAngleRadians,
        endAngleRadians: endAngleRadians,
        stops: stops,
        extend: extend,
        clipTransform: clip.clipTransform,
        paintTransform: _currentTransform,
        isClippedToGlyph: clip.isClippedToGlyph,
      ),
    );
  }

  /// Handles `push_group`.
  void pushGroup() {
    _groups.add(<SlugColrV1Paint>[]);
  }

  /// Handles `pop_group`.
  void popGroup(int hbCompositeMode) {
    if (_groups.length <= 1) {
      return;
    }
    final sourcePaints = _groups.removeLast();
    if (sourcePaints.isEmpty) {
      return;
    }
    final parent = _groups.last;
    final mode = compositeModeFromHbInt(hbCompositeMode);
    if (parent.isEmpty || mode == .srcOver) {
      parent.addAll(sourcePaints);
      return;
    }
    final backdrop = _foldSrcOver(parent);
    final source = _foldSrcOver(sourcePaints);
    parent
      ..clear()
      ..add(
        SlugColrV1CompositePaint(
          mode: mode,
          source: source,
          backdrop: backdrop,
        ),
      );
  }

  static SlugColrV1Paint _foldSrcOver(List<SlugColrV1Paint> paints) {
    var acc = paints.first;
    for (var i = 1; i < paints.length; i++) {
      acc = SlugColrV1CompositePaint(
        mode: .srcOver,
        source: paints[i],
        backdrop: acc,
      );
    }
    return acc;
  }

  /// Builds the collected [SlugColrV1Glyph], or `null` if nothing was painted.
  SlugColrV1Glyph? build() {
    while (_groups.length > 1) {
      popGroup(3); // HB_PAINT_COMPOSITE_MODE_SRC_OVER
    }
    final paints = _groups.first;
    if (paints.isEmpty) {
      return null;
    }
    return SlugColrV1Glyph(baseKey: baseKey, paints: paints);
  }
}
