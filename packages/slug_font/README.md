# slug_font

`slug_font` is a pure-Dart OpenType shaping, outline extraction, color emoji decoding, ligature hit-testing, and Lengyel Slug atlas packing library backed by HarfBuzz. It has zero dependency on Flutter or `dart:ui` and runs on Dart VM (`harfbuzz_ffi`) and Web/Wasm (`harfbuzz.wasm` via `dart:js_interop`).

## Pipeline Overview

```mermaid
flowchart LR
  Font["TTF / OTF Bytes"] --> Face["SlugFontFace (IO FFI / Web Wasm)"]
  Face --> Chain["SlugFontChain (UAX #29 Fallback)"]
  Chain --> Layout["SlugParagraphLayout (Wrap, Caret, Selection)"]
  Face --> Outline["Quadratic Bezier Extractor (1e-3 em Cubic Subdivision)"]
  Face --> Emoji["Color Emoji Extractor (COLRv0 / COLRv1 / sbix / CBDT)"]
  Outline --> Acc["SlugAtlasAccumulator (4096-wide RGBA32F + RGBA8)"]
  Acc --> Delta["SlugAtlasDelta (Incremental Dirty Row Ranges)"]
  Acc --> Cpu["SlugCpuEvaluator (Reference Winding Coverage)"]
```

## Capabilities

- Monotonic `faceId` allocation (`1..32767`) packed with 16-bit glyph IDs into SMI-safe 31-bit `SlugGlyphKey` values across Dart VM, `dart2wasm`, and `dart2js`.
- Refcounted `SlugFontFace.withVariations(...)` sibling faces that share the underlying font blob safely and dispose independently.
- Strongly-typed `OpenTypeTag`, `SlugFontVariation` (`weight`, `width`, `opticalSize`, `slant`, `italic`, `grade`, `custom`), `SlugFontFeatures` (`ligatures`, `numericFigure`, `kerning`, `smallCaps`, `slashedZero`, stylistic sets `ss01..ss20`, character variants `cv01..cv99`), and `SlugShapingOptions`.
- Color emoji extraction for Unicode faces: `COLRv0` flat vector layers, `COLRv1` paint graphs with gradients and `SlugAffine2D` transforms, and `sbix`/`CBDT` PNG strikes.
- Pure-Dart UAX #29 extended grapheme segmentation, grapheme-safe `SlugFontChain` itemization, and `SlugParagraphLayout` with `GDEF` ligature caret subdivision and fractional selection rectangles.
- Incremental multi-face `SlugAtlasAccumulator` returning half-open dirty row ranges (`SlugAtlasDelta`) for partial GPU texture uploads, paired with `SlugCpuEvaluator` for CPU reference verification.

## Usage

```dart
import 'dart:typed_data';
import 'package:slug_font/slug_font.dart';

Future<void> shapeAndBake(Uint8List serifBytes, Uint8List emojiBytes) async {
  final serif = await SlugFontFace.loadFromBytes(
    serifBytes,
    variations: const [SlugFontVariation.weight(500)],
  );
  final emoji = await SlugFontFace.loadFromBytes(emojiBytes);
  final chain = SlugFontChain(primary: serif, fallbacks: [emoji]);

  final layout = SlugTextLayout.layout(
    text: 'office waffle 🔥',
    fontChain: chain,
    fontSize: 32.0,
    maxWidth: 420.0,
    options: SlugShapingOptions(
      features: SlugFontFeatures(
        ligatures: .contextualAndStandard,
        numericFigure: .liningTabular,
        extras: [SlugOpenTypeFeature.stylisticSet(1)],
      ),
    ),
  );

  // Hit-test inside a 3-component "ffi" ligature and query selection boxes.
  final hit = layout.hitTest(42.0, 16.0);
  final boxes = layout.selectionBoxesForRange(1, 3);

  // Incrementally pack newly encountered glyphs into 4096-wide Slug atlases.
  final accumulator = SlugAtlasAccumulator(bandCount: 16);
  final delta = accumulator.append(serif, [
    for (final g in layout.glyphs)
      if (g.face.faceId == serif.faceId) g.glyphId,
  ]);
  final atlas = accumulator.snapshot();

  // Clean up HarfBuzz handles when done.
  serif.dispose();
  emoji.dispose();
}
```

## Testing and Parity Verification

Run both Dart VM (`harfbuzz_ffi`) and headless Chrome Wasm (`harfbuzz.wasm`) test suites from `packages/slug_font`:

```bash
dart test
dart test -p chrome --compiler dart2wasm
```

The Chrome Wasm test suite includes live hybrid-channel parity checks. It verifies identical glyph IDs, clusters, advances, quadratic Bezier curves, color layers, and `SlugCpuEvaluator` coverage grids across HarfBuzz FFI and `harfbuzz.wasm`.

## Developer Guides

- [Mental Model: Most of the Time, Nothing Is Running](https://github.com/jtmcdole/flutter_slug/blob/main/docs/MENTAL_MODEL.md)
- [Codelab: Plain GPU Text to 3D Stenciled Scenes & Pre-Warmed HUDs](https://github.com/jtmcdole/flutter_slug/blob/main/docs/CODELAB_FLUTTER_SLUG.md)
- [API Architecture, Standalone `slug_font` Recipes & UML Index](https://github.com/jtmcdole/flutter_slug/blob/main/docs/API_ARCHITECTURE.md)
