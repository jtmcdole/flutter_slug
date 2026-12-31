import 'dart:typed_data';

import 'font_variation.dart';
import 'shaping_types.dart';

/// Pure-Dart handle to a loaded OpenType/TrueType font face backed by HarfBuzz
/// (`harfbuzz_ffi` on IO, `harfbuzz.wasm` on Web).
abstract interface class SlugFontFace {
  /// Loads a font face asynchronously from raw `.ttf`/`.otf` [bytes] with
  /// optional variable-font [variations].
  static Future<SlugFontFace> loadFromBytes(
    Uint8List bytes, {
    List<SlugFontVariation> variations = const [],
  }) {
    throw UnimplementedError('Step 1');
  }

  /// Normalized horizontal font metrics in em units.
  SlugFontMetrics get metrics;

  /// Active variable-font axis coordinates applied to this font instance.
  List<SlugFontVariation> get variations;

  /// Shapes [text] into positioned glyphs using HarfBuzz.
  List<SlugShapedGlyph> shape(
    String text, {
    SlugShapingOptions options = const SlugShapingOptions(),
  });

  /// Extracts closed quadratic Bezier contours in em-space for [glyphId].
  SlugGlyphOutline extractOutline(int glyphId);

  /// Creates a sibling font instance sharing the underlying font blob with new
  /// variable-font [variations].
  SlugFontFace withVariations(List<SlugFontVariation> variations);

  /// Releases native or Wasm HarfBuzz resources held by this font face.
  void dispose();
}
