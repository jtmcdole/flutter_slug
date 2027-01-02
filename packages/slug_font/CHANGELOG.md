## 0.1.2

 - **FEAT**(slug_font): support custom wasmUri and CDN fallback for DartPad ([#15](https://github.com/jtmcdole/flutter_slug/issues/15)). ([f928126d](https://github.com/jtmcdole/flutter_slug/commit/f928126da04b25f28fa5758abac1f6170f0941a5))
 - **FEAT**(gallery_bench): showcase skin-tone/ZWJ emoji and 4-face fallback on MULTI-FACE CHAIN card ([#14](https://github.com/jtmcdole/flutter_slug/issues/14)). ([bb6d825f](https://github.com/jtmcdole/flutter_slug/commit/bb6d825f47780bbe957470e8fd608a674cb3a0f9))
 - **DOCS**: add mental model, codelab, and API architecture guides ([#16](https://github.com/jtmcdole/flutter_slug/issues/16)). ([0694cf4a](https://github.com/jtmcdole/flutter_slug/commit/0694cf4a82a74c9cc4cbb0e5a43e6c2938492302))

## 0.1.1

 - **FIX**: resolve pub.dev pana deductions for LICENSE, example, and formatting ([#4](https://github.com/jtmcdole/flutter_slug/issues/4)). ([af054102](https://github.com/jtmcdole/flutter_slug/commit/af0541020176d712b83a74a7cffd8304e4bc0301))

## 0.1.0

* Initial release of `slug_font`, a pure-Dart OpenType shaping, outline extraction, color emoji decoding, ligature hit-testing, and Lengyel Slug atlas packing library backed by HarfBuzz (`harfbuzz_ffi` on IO, `harfbuzz.wasm` via `dart:js_interop` on Web).
* Added monotonic multi-face IDs (`SlugGlyphKey`), refcounted variable-axis sibling faces (`SlugFontFace.withVariations`), and strongly-typed OpenType configuration (`OpenTypeTag`, `SlugFontVariation`, `SlugFontFeatures`, `SlugShapingOptions`).
* Added quadratic Bezier outline extraction with `1e-3` em cubic subdivision and color emoji decoding for `COLRv0`, `COLRv1` (with `SlugAffine2D` clip/gradient transforms), and `sbix`/`CBDT` PNG strikes.
* Added pure-Dart UAX #29 extended grapheme segmentation, grapheme-safe `SlugFontChain` fallback, and ligature-aware `SlugParagraphLayout` caret and selection hit-testing.
* Added incremental `4096`-wide `SlugAtlasAccumulator` / `SlugAtlasBaker` returning `SlugAtlasDelta` dirty row ranges and `SlugCpuEvaluator` reference coverage rasterizer.
