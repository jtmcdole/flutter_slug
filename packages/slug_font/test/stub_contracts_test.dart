import 'dart:typed_data';

import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

final class _FakeFontFace implements SlugFontFace {
  _FakeFontFace([this.faceId = 1]);

  @override
  final int faceId;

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
  bool hasGlyph(int rune, {int? variationSelector}) => false;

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
  test('Step 1 stubs throw UnimplementedError("Step 1")', () {
    final step1Matcher = throwsA(
      isA<UnimplementedError>().having((e) => e.message, 'message', 'Step 1'),
    );

    expect(() => SlugFontFace.loadFromBytes(Uint8List(4)), step1Matcher);

    final face = _FakeFontFace(1);
    final baker = SlugAtlasBaker();
    expect(baker.bandCount, equals(kSlugDefaultBandCount));
    expect(() => SlugAtlasBaker(bandCount: 0), throwsArgumentError);
    expect(() => SlugAtlasBaker(bandCount: 65), throwsArgumentError);
    expect(() => baker.bake(face, const [1, 2]), step1Matcher);
    expect(
      () => baker.bakeMultiFace([
        (font: face, glyphIds: const [1, 2]),
      ]),
      step1Matcher,
    );

    final accumulator = baker.createAccumulator();
    expect(accumulator.bandCount, equals(kSlugDefaultBandCount));
    expect(() => SlugAtlasAccumulator(bandCount: 0), throwsArgumentError);
    expect(() => accumulator.contains(SlugGlyphKey(1, 1)), step1Matcher);
    expect(() => accumulator.append(face, const [1, 2]), step1Matcher);
    expect(() => accumulator.snapshot(), step1Matcher);

    final emptyAtlas = SlugAtlas(
      glyphs: const {},
      curveData: Float32List(kSlugAtlasWidth * 4),
      curveTexWidth: kSlugAtlasWidth,
      curveTexHeight: 1,
      bandData: Uint8List(kSlugAtlasWidth * 4),
      bandTexWidth: kSlugAtlasWidth,
      bandTexHeight: 1,
      totalCurves: 0,
      bandCount: kSlugDefaultBandCount,
    );
    const entry = SlugGlyphEntry(
      key: SlugGlyphKey.raw(1, 7),
      minX: 0,
      minY: 0,
      maxX: 1,
      maxY: 1,
      bandOriginX: 0,
      bandOriginY: 0,
      bandCount: 16,
      bandScaleX: 16,
      bandScaleY: 16,
      bandOffsetX: 0,
      bandOffsetY: 0,
      curveCount: 0,
    );
    expect(entry.faceId, equals(1));
    expect(entry.glyphId, equals(7));

    final evaluator = SlugCpuEvaluator(emptyAtlas);
    expect(
      () => evaluator.rasterizeGlyph(entry, width: 16, height: 16),
      step1Matcher,
    );
  });

  test('pure value types compute geometry bounds and metrics cleanly', () {
    const metrics = SlugFontMetrics(
      upem: 1000,
      ascender: 0.88,
      descender: -0.22,
      lineGap: 0.10,
    );
    expect(metrics.lineHeight, closeTo(1.20, 1e-9));

    const bezier = SlugQuadraticBezier(0.1, 0.2, 0.5, 0.9, 0.8, 0.2);
    expect(bezier.minX, equals(0.1));
    expect(bezier.maxX, equals(0.8));
    expect(bezier.minY, equals(0.2));
    expect(bezier.maxY, equals(0.9));
    expect(bezier.isHorizontal, isFalse);
    expect(bezier.isVertical, isFalse);

    const horizontal = SlugQuadraticBezier(0.0, 0.5, 0.5, 0.5, 1.0, 0.5);
    expect(horizontal.isHorizontal, isTrue);

    const vertical = SlugQuadraticBezier(0.5, 0.0, 0.5, 0.5, 0.5, 1.0);
    expect(vertical.isVertical, isTrue);
  });
}
