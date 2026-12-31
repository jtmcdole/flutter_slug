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
  test('validates arguments and empty-glyph behavior across Step 1 APIs', () {
    expect(
      () => SlugFontFace.loadFromBytes(Uint8List(0)),
      throwsArgumentError,
    );

    final face = _FakeFontFace(1);
    final baker = SlugAtlasBaker();
    expect(baker.bandCount, equals(kSlugDefaultBandCount));
    expect(() => SlugAtlasBaker(bandCount: 0), throwsArgumentError);
    expect(() => SlugAtlasBaker(bandCount: 65), throwsArgumentError);
    expect(() => SlugAtlasAccumulator(bandCount: 0), throwsArgumentError);
    expect(() => SlugAtlasAccumulator(bandCount: 65), throwsArgumentError);

    final accumulator = baker.createAccumulator();
    expect(accumulator.contains(SlugGlyphKey(1, 1)), isFalse);

    final delta1 = accumulator.append(face, const [1, 2]);
    expect(delta1.addedKeys, equals([SlugGlyphKey(1, 1), SlugGlyphKey(1, 2)]));
    expect(delta1.dirtyCurveRowCount, equals(0));
    expect(delta1.dirtyBandRowCount, equals(0));
    expect(accumulator.contains(SlugGlyphKey(1, 1)), isTrue);

    // Repeating already-baked keys returns SlugAtlasDelta.empty.
    final delta2 = accumulator.append(face, const [1, 2]);
    expect(delta2, equals(SlugAtlasDelta.empty));

    final atlas = accumulator.snapshot();
    expect(atlas.glyphCount, equals(2));
    expect(atlas.totalCurves, equals(0));
    expect(atlas.curveTexWidth, equals(kSlugAtlasWidth));
    expect(atlas.bandTexWidth, equals(kSlugAtlasWidth));

    final entry = atlas.glyphs[SlugGlyphKey(1, 1)]!;
    expect(entry.isEmpty, isTrue);

    final evaluator = SlugCpuEvaluator(atlas);
    final grid = evaluator.rasterizeGlyph(entry, width: 8, height: 8);
    expect(grid, hasLength(8));
    expect(grid.first, hasLength(8));
    expect(grid[4][4], equals(0.0));
    expect(
      () => evaluator.rasterizeGlyph(entry, width: 0, height: 8),
      throwsArgumentError,
    );
    expect(
      () => evaluator.rasterizeGlyph(entry, width: 8, height: 0),
      throwsArgumentError,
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
