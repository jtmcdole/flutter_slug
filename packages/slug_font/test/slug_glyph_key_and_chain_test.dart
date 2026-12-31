import 'dart:typed_data';

import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

final class _MockFontFace implements SlugFontFace {
  _MockFontFace(
    this.faceId, {
    required Set<int> runes,
    Set<(int, int)> variationRunes = const {},
  }) : _runes = runes,
       _variationRunes = variationRunes;

  @override
  final int faceId;

  final Set<int> _runes;
  final Set<(int, int)> _variationRunes;

  @override
  SlugFontMetrics get metrics => const SlugFontMetrics(
    upem: 1000,
    ascender: 0.85,
    descender: -0.25,
    lineGap: 0.10,
  );

  @override
  List<SlugFontVariation> get variations => const [];

  @override
  bool hasGlyph(int rune, {int? variationSelector}) {
    if (variationSelector != null) {
      return _variationRunes.contains((rune, variationSelector));
    }
    return _runes.contains(rune);
  }

  @override
  List<SlugShapedGlyph> shape(
    String text, {
    SlugShapingOptions options = const SlugShapingOptions(),
  }) => const [];

  @override
  SlugGlyphOutline extractOutline(int glyphId) =>
      SlugGlyphOutline.empty(glyphId);

  @override
  SlugColorGlyphFormat colorGlyphFormat(int glyphId) => .monochromeOutline;

  @override
  SlugColorGlyph? extractColorGlyph(int glyphId, {int paletteIndex = 0}) =>
      null;

  @override
  SlugFontFace withVariations(List<SlugFontVariation> variations) => this;

  @override
  void dispose() {}
}

void main() {
  group('SlugGlyphKey', () {
    test('packs (faceId, glyphId) into positive 31-bit SMI-safe integers', () {
      const zero = SlugGlyphKey.raw(0, 0);
      expect(zero.packed, equals(0));
      expect(zero.faceId, equals(0));
      expect(zero.glyphId, equals(0));

      const maxKey = SlugGlyphKey.raw(
        SlugGlyphKey.maxFaceId,
        SlugGlyphKey.maxGlyphId,
      );
      expect(maxKey.packed, equals(0x7FFFFFFF));
      expect(maxKey.faceId, equals(32767));
      expect(maxKey.glyphId, equals(65535));
      expect(maxKey.describe(), equals('face:32767/glyph:65535'));

      final primaryA = SlugGlyphKey(1, 42);
      final boldA = SlugGlyphKey(2, 42);
      expect(primaryA.packed, equals((1 << 16) | 42));
      expect(boldA.packed, equals((2 << 16) | 42));
      expect(primaryA, isNot(equals(boldA)));
      expect(SlugGlyphKey.fromPacked(primaryA.packed), equals(primaryA));

      // Verify collision-free map keying for identical glyphId across faces.
      final map = <SlugGlyphKey, String>{primaryA: 'regular', boldA: 'bold'};
      expect(map[SlugGlyphKey(1, 42)], equals('regular'));
      expect(map[SlugGlyphKey(2, 42)], equals('bold'));
    });

    test('rejects out-of-range faceId, glyphId, and packed values', () {
      expect(() => SlugGlyphKey(-1, 0), throwsRangeError);
      expect(() => SlugGlyphKey(32768, 0), throwsRangeError);
      expect(() => SlugGlyphKey(0, -1), throwsRangeError);
      expect(() => SlugGlyphKey(0, 65536), throwsRangeError);
      expect(() => SlugGlyphKey.fromPacked(-1), throwsRangeError);
      expect(() => SlugGlyphKey.fromPacked(0x80000000), throwsRangeError);
    });
  });

  group('SlugAtlasDelta', () {
    test('tracks dirty row ranges, resize flags, and value equality', () {
      expect(SlugAtlasDelta.empty.isEmpty, isTrue);
      expect(SlugAtlasDelta.empty.dirtyCurveRowCount, equals(0));
      expect(SlugAtlasDelta.empty.dirtyBandRowCount, equals(0));

      final deltaA = SlugAtlasDelta(
        startCurveRow: 2,
        endCurveRow: 5,
        startBandRow: 1,
        endBandRow: 3,
        addedKeys: [SlugGlyphKey(1, 10), SlugGlyphKey(2, 10)],
        curveTextureResized: true,
      );
      final deltaB = SlugAtlasDelta(
        startCurveRow: 2,
        endCurveRow: 5,
        startBandRow: 1,
        endBandRow: 3,
        addedKeys: [SlugGlyphKey(1, 10), SlugGlyphKey(2, 10)],
        curveTextureResized: true,
      );

      expect(deltaA.isEmpty, isFalse);
      expect(deltaA.dirtyCurveRowCount, equals(3));
      expect(deltaA.dirtyBandRowCount, equals(2));
      expect(deltaA.curveTextureResized, isTrue);
      expect(deltaA.bandTextureResized, isFalse);
      expect(deltaA, equals(deltaB));
      expect(deltaA.hashCode, equals(deltaB.hashCode));
    });
  });

  group('SlugFontChain', () {
    test('resolves runes and variation selectors in priority order', () {
      const heartRune = 0x2764;
      const emojiVs16 = 0xFE0F;
      const latinA = 0x0041;
      const cjkRune = 0x6F22;

      final latin = _MockFontFace(1, runes: {latinA, heartRune});
      final cjk = _MockFontFace(2, runes: {cjkRune});
      final emoji = _MockFontFace(
        3,
        runes: {heartRune},
        variationRunes: {(heartRune, emojiVs16)},
      );

      final fallbacks = [cjk, emoji];
      final chain = SlugFontChain(primary: latin, fallbacks: fallbacks);
      // Caller mutations must not affect chain contents.
      fallbacks.clear();

      expect(chain.primary.faceId, equals(1));
      expect(chain.faces, hasLength(3));
      expect(chain.fallbacks, hasLength(2));

      expect(chain.resolveFaceForRune(latinA)?.faceId, equals(1));
      expect(chain.resolveFaceForRune(cjkRune)?.faceId, equals(2));
      expect(chain.resolveFaceForRune(heartRune)?.faceId, equals(1));
      expect(
        chain
            .resolveFaceForRune(heartRune, variationSelector: emojiVs16)
            ?.faceId,
        equals(3),
      );
      expect(chain.resolveFaceForRune(0x10FFFF), isNull);

      final fromFaces = SlugFontChain.fromFaces([latin, cjk, emoji]);
      expect(fromFaces, equals(chain));
      expect(fromFaces.hashCode, equals(chain.hashCode));
      expect(() => SlugFontChain.fromFaces(const []), throwsArgumentError);
    });
  });

  group('Color emoji and ligature hit-test value contracts', () {
    test(
      'models COLRv0, COLRv1, and sbix/CBDT bitmap glyphs without dart:ui',
      () {
        const key = SlugGlyphKey.raw(3, 500);
        final colrV0 = SlugColrV0Glyph(
          baseKey: key,
          layers: const [
            SlugColorLayer(
              glyphKey: SlugGlyphKey.raw(3, 501),
              color: SlugRgbaColor(255, 200, 0),
            ),
            SlugColorLayer(
              glyphKey: SlugGlyphKey.raw(3, 502),
              useForegroundColor: true,
            ),
          ],
        );
        expect(colrV0.format, equals(SlugColorGlyphFormat.colrV0Layers));
        expect(colrV0.layers.first.color?.argb32, equals(0xFFFFC800));

        final colrV1 = SlugColrV1Glyph(
          baseKey: key,
          paints: [
            SlugColrV1CompositePaint(
              mode: .srcOver,
              backdrop: const SlugColrV1SolidPaint(
                glyphKey: SlugGlyphKey.raw(3, 501),
                color: SlugRgbaColor(240, 80, 40),
              ),
              source: SlugColrV1LinearGradientPaint(
                glyphKey: const SlugGlyphKey.raw(3, 502),
                x0: 0,
                y0: 0,
                x1: 1,
                y1: 1,
                x2: 0,
                y2: 1,
                stops: const [
                  SlugColorStop(
                    offset: 0.0,
                    color: SlugRgbaColor(255, 255, 255),
                  ),
                  SlugColorStop(offset: 1.0, color: SlugRgbaColor(255, 180, 0)),
                ],
              ),
            ),
          ],
        );
        expect(colrV1.format, equals(SlugColorGlyphFormat.colrV1PaintGraph));

        final bitmap = SlugBitmapGlyph(
          baseKey: key,
          pngBytes: Uint8List.fromList(const [0x89, 0x50, 0x4E, 0x47]),
          pixelWidth: 64,
          pixelHeight: 64,
          bearingX: 0.0,
          bearingY: 0.85,
          ppem: 64,
        );
        expect(bitmap.format, equals(SlugColorGlyphFormat.bitmapPng));
      },
    );

    test('models ligature clusters and caret hit-test results', () {
      const cluster = SlugTextCluster(
        utf16Start: 0,
        utf16End: 3,
        glyphStart: 0,
        glyphCount: 1,
        minX: 10.0,
        maxX: 34.0,
        minY: 0.0,
        maxY: 18.0,
        ligatureComponentCount: 3,
      );
      expect(cluster.width, closeTo(24.0, 1e-9));
      expect(cluster.height, closeTo(18.0, 1e-9));

      const result = SlugHitTestResult(
        caret: SlugCaretPosition(
          utf16Offset: 1,
          x: 18.0,
          topY: 0.0,
          bottomY: 18.0,
        ),
        clusterIndex: 0,
        ligatureComponentIndex: 1,
        isInsideGlyphBounds: true,
      );
      expect(result.caret.utf16Offset, equals(1));
      expect(result.ligatureComponentIndex, equals(1));
    });
  });
}
