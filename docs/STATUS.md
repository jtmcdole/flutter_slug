# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs (multi-face keys, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji & ligature hit-test contracts), test fonts, golden harness, CI | Complete |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, `SlugFontChain` fallback, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji decoding, incremental `SlugAtlasAccumulator` (`SlugAtlasDelta`), ligature-aware `SlugTextLayout` hit-testing, `SlugCpuEvaluator` | Ready for Check-In #1 |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` + PNG emoji rendering, flat/planar3D text and emoji goldens | Pending |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`) and front-to-back stencil passes | Pending |
| Step 4 | `SlugGlyphMotionModifier`, `autoRetained` cache promotion, ligature-aware selection/caret UX in `SlugText`, debug overlays | Pending |
| Step 5 | `apps/gallery_bench`, Perfetto benchmark gates, soak tests, release hardening | Pending |

## Step 1 Deliverables Checklist

- [x] HarfBuzz IO (`harfbuzz_ffi`) and Web (`harfbuzz.wasm` v15.0.0 driven directly via `dart:js_interop` with zero `<script>` wrapper) behind conditional imports in `SlugFontFace.loadFromBytes`
- [x] Monotonic `faceId` allocation (`1..SlugGlyphKey.maxFaceId`) and refcounted `withVariations(...)` blob/face sharing with independent disposal safety
- [x] UTF-8 `HB_BUFFER_CLUSTER_LEVEL_MONOTONE_GRAPHEMES` shaping with exact bidirectional UTF-8 <-> Dart UTF-16 cluster/feature mapping, explicit direction/script/language, and compiled `SlugFontFeatures`
- [x] Shared quadratic Bezier outline extraction (`hb_font_draw_glyph`) with midpoint lines, degenerate filtering, and `1e-3` em recursive cubic-to-quadratic subdivision
- [x] Full color emoji decoding across both IO and Wasm (`harfbuzz.wasm` exports 100% of required symbols: `hb_ot_color_has_layers`, `hb_ot_color_glyph_get_layers`, `hb_ot_color_palette_get_colors`, `hb_ot_color_has_paint`, `hb_ot_color_glyph_has_paint`, `hb_font_paint_glyph`, `hb_paint_funcs_*`, `hb_color_line_get_color_stops`, `hb_color_line_get_extend`, `hb_ot_color_has_png`, `hb_ot_color_glyph_reference_png`, and `hb_ot_layout_get_ligature_carets`):
  - `COLRv0` (`SlugColrV0Glyph` with `CPAL` `0xBBGGRRAA` unpacking and foreground layers)
  - `COLRv1` (`SlugColrV1Glyph` with transform stack, solid, linear/radial/sweep gradients, and composite blend graphs)
  - `sbix`/`CBDT` PNG strikes (`SlugBitmapGlyph` with `IHDR` dimension parsing and bearings)
- [x] Deterministic open-licensed color emoji subsets vendored in `packages/slug_font/test_assets/` (`TwemojiMozilla-COLRv0-subset.ttf` 21.5 KB, `NotoColorEmoji-COLRv1-subset.ttf` 37.3 KB, `NotoColorEmoji-CBDT-subset.ttf` 10.1 KB; licenses and SHA-256 recorded in `test_assets/LICENSES.md`)
- [x] Pure-Dart UAX #29 extended grapheme cluster segmenter (`grapheme_clusters.dart`), grapheme-safe `SlugFontChain.itemize` / `resolveFaceForCluster`, and ligature-aware `SlugParagraphLayout` (`SlugTextLayout.layout`) with `GDEF` ligature caret query + uniform fallback, `hitTest`, `caretForOffset`, and fractional `selectionBoxesForRange`
- [x] Incremental multi-face `SlugAtlasAccumulator` / `SlugAtlasBaker` with 4096-wide `RGBA32F` curve + `RGBA8` band packing, exact `SlugAtlasDelta` dirty row ranges and resize flags, automatic `COLRv0`/`COLRv1` sub-glyph curve registration, and `SlugCpuEvaluator` (`0x2E74` root eligibility, linear fallback, descending early-exit)
- [x] Cross-platform verification suite passing on Dart VM (`45/45`) and Chrome `dart2wasm` (`43/43`), including live VM-FFI vs. Chrome-Wasm parity across `EBGaramond`, `FiraCode`, `COLRv0`, `COLRv1`, and `CBDT` (`91.3%` pure-Dart VM line coverage)

## Step 1 Performance Metrics (Dart VM / `harfbuzz_ffi`, Windows x64)

| Benchmark | Result | Notes |
| :--- | :--- | :--- |
| Load 5 faces (serif, monospace, bold sibling, `COLRv0`, `COLRv1`) | `41.49 ms` | `withVariations` shares underlying blob/face |
| Multi-face grapheme itemization + shaping + wrapped ligature layout (`249` glyphs) | `0.326 ms / paragraph` | `EBGaramond` + `FiraCode` + `TwemojiMozilla` chain (`maxWidth: 480`) |
| Cold 94-glyph printable ASCII Slug bake (`EBGaramond`, `16` bands) | `22.53 ms` (`0.24 ms / glyph`) | `4,630` quadratic Beziers -> `3` curve rows, `6` band rows |
| Incremental append (`8` bold `FiraCode` glyphs + `COLRv0 🔥` + `COLRv1 🔥` auto-layers) | `8.76 ms` | Emits exact dirty row intervals via `SlugAtlasDelta` |
| `SlugCpuEvaluator.rasterizeGlyph` (`32x32` `'S'`, `16` bands) | `1.56 ms` | Pure-Dart reference evaluator |

## Step 2 Entry Criteria

Begin Step 2 only after Check-In #1 is approved and all items below remain green:

1. `dart analyze` reports zero issues across all workspace packages.
2. `packages/slug_font` passes `dart test` (VM FFI, `>= 90%` coverage) and `dart test -p chrome --compiler dart2wasm` (Chrome Wasm + live VM parity).
3. `packages/flutter_slug` passes `flutter test --enable-impeller` and `apps/gallery_bench` passes `flutter test` and `flutter build web --wasm`.
4. `packages/slug_font` maintains zero Flutter SDK / `dart:ui` imports and Unix `LF` line endings across all text files.
