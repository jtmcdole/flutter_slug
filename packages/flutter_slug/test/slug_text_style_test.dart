import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

final class _StubFontFace implements SlugFontFace {
  _StubFontFace(this.faceId);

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
  group('SlugTextStyle', () {
    test('normalizes single font and explicit fontChain consistently', () {
      final primary = _StubFontFace(1);
      final emoji = _StubFontFace(2);

      final singleStyle = SlugTextStyle(font: primary, fontSize: 18.0);
      expect(singleStyle.primaryFont.faceId, equals(1));
      expect(singleStyle.fontChain.faces, hasLength(1));
      expect(singleStyle.colorPaletteIndex, equals(0));

      final chain = SlugFontChain(primary: primary, fallbacks: [emoji]);
      final chainStyle = SlugTextStyle(
        fontChain: chain,
        fontSize: 20.0,
        colorPaletteIndex: 1,
      );
      expect(chainStyle.primaryFont.faceId, equals(1));
      expect(chainStyle.fontChain.faces, hasLength(2));
      expect(chainStyle.fontChain.fallbacks.single.faceId, equals(2));
      expect(chainStyle.colorPaletteIndex, equals(1));
    });

    test('rejects missing, ambiguous, or invalid style parameters', () {
      final primary = _StubFontFace(1);
      final chain = SlugFontChain.single(primary);

      expect(() => SlugTextStyle(fontSize: 16.0), throwsArgumentError);
      expect(
        () => SlugTextStyle(font: primary, fontChain: chain, fontSize: 16.0),
        throwsArgumentError,
      );
      expect(
        () => SlugTextStyle(font: primary, fontSize: 0.0),
        throwsArgumentError,
      );
      expect(
        () => SlugTextStyle(font: primary, fontSize: 16.0, lineHeight: -1.0),
        throwsArgumentError,
      );
      expect(
        () => SlugTextStyle(
          font: primary,
          fontSize: 16.0,
          letterSpacing: double.nan,
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            SlugTextStyle(font: primary, fontSize: 16.0, colorPaletteIndex: -1),
        throwsArgumentError,
      );
    });
  });
}
