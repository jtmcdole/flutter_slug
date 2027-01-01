/// @docImport 'slug_atlas_types.dart';
library;

import 'dart:typed_data';

import 'color_glyph.dart';
import 'font_variation.dart';
import 'harfbuzz_face_io.dart'
    if (dart.library.js_interop) 'harfbuzz_face_web.dart';
import 'shaping_types.dart';

/// Pure-Dart handle to a loaded OpenType/TrueType font face backed by HarfBuzz
/// (`harfbuzz_ffi` on IO, `harfbuzz.wasm` on Web).
abstract interface class SlugFontFace {
  /// Loads a font face asynchronously from raw `.ttf`/`.otf` [bytes] with
  /// optional variable-font [variations].
  static Future<SlugFontFace> loadFromBytes(
    Uint8List bytes, {
    List<SlugFontVariation> variations = const [],
  }) => loadFontFaceFromBytes(bytes, variations: variations);

  /// Monotonically assigned identifier (`0..32767`) unique to this loaded face
  /// or [withVariations] sibling instance for multi-face [SlugAtlas] keying.
  int get faceId;

  /// Normalized horizontal font metrics in em units.
  SlugFontMetrics get metrics;

  /// Active variable-font axis coordinates applied to this font instance.
  List<SlugFontVariation> get variations;

  /// Whether this face provides a nominal or variation-selector glyph for the
  /// Unicode scalar value [rune] (and optional [variationSelector], such as
  /// `0xFE0F` emoji presentation or `0xFE0E` text presentation).
  bool hasGlyph(int rune, {int? variationSelector});

  /// Shapes [text] into positioned glyphs using HarfBuzz.
  List<SlugShapedGlyph> shape(
    String text, {
    SlugShapingOptions options = const SlugShapingOptions(),
  });

  /// Extracts closed quadratic Bezier contours in em-space for [glyphId].
  SlugGlyphOutline extractOutline(int glyphId);

  /// Reports whether [glyphId] is a monochrome outline, `COLRv0` layer set,
  /// `COLRv1` paint graph, or embedded PNG bitmap (`sbix`/`CBDT`).
  SlugColorGlyphFormat colorGlyphFormat(int glyphId);

  /// Extracts color glyph data for [glyphId] using `CPAL` [paletteIndex], or
  /// returns `null` if [glyphId] is monochrome.
  SlugColorGlyph? extractColorGlyph(int glyphId, {int paletteIndex = 0});

  /// Creates a sibling font instance sharing the underlying font blob with new
  /// variable-font [variations] and a distinct monotonic [faceId].
  SlugFontFace withVariations(List<SlugFontVariation> variations);

  /// Releases native or Wasm HarfBuzz resources held by this font face.
  void dispose();
}
