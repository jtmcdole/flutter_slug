# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs (multi-face keys, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji & ligature hit-test contracts), test fonts, golden harness, CI | Complete |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, `SlugFontChain` fallback, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji decoding, incremental `SlugAtlasAccumulator` (`SlugAtlasDelta`), ligature-aware `SlugTextLayout` hit-testing, `SlugCpuEvaluator` | Complete |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` + PNG emoji rendering, flat/planar3D text and emoji goldens | Ready for Check-In #2 |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`) and front-to-back stencil passes | Pending |
| Step 4 | `SlugGlyphMotionModifier`, `autoRetained` cache promotion, ligature-aware selection/caret UX in `SlugText`, debug overlays | Pending |
| Step 5 | `apps/gallery_bench`, Perfetto benchmark gates, soak tests, release hardening | Pending |

## Step 1 Deliverables Checklist

- [x] HarfBuzz IO (`harfbuzz_ffi`) and Web (`harfbuzz.wasm` v15.0.0 driven directly via `dart:js_interop` with zero `<script>` wrapper) behind conditional imports in `SlugFontFace.loadFromBytes`
- [x] Monotonic `faceId` allocation (`1..SlugGlyphKey.maxFaceId`) and refcounted `withVariations(...)` blob/face sharing with independent disposal safety
- [x] UTF-8 `HB_BUFFER_CLUSTER_LEVEL_MONOTONE_GRAPHEMES` shaping with exact bidirectional UTF-8 <-> Dart UTF-16 cluster/feature mapping, explicit direction/script/language, and compiled `SlugFontFeatures`
- [x] Shared quadratic Bezier outline extraction (`hb_font_draw_glyph`) with midpoint lines, degenerate filtering, and `1e-3` em recursive cubic-to-quadratic subdivision
- [x] Full color emoji decoding across both IO and Wasm (`COLRv0`, `COLRv1` with `SlugAffine2D` clip & gradient transforms + unclipped group-opacity backdrops, and `sbix`/`CBDT` PNG strikes)
- [x] Deterministic open-licensed color emoji subsets vendored in `packages/slug_font/test_assets/`
- [x] Pure-Dart UAX #29 extended grapheme cluster segmenter, grapheme-safe `SlugFontChain`, and ligature-aware `SlugParagraphLayout`
- [x] Incremental multi-face `SlugAtlasAccumulator` / `SlugAtlasBaker` (`4096`-wide `RGBA32F` curve + `RGBA8` band packing) and `SlugCpuEvaluator`

## Step 2 Deliverables Checklist

- [x] **`slug_font` `COLRv1` affine transforms & Flutter Web Wasm bundling:** Added immutable `SlugAffine2D`, preserved `clipTransform`, `paintTransform` (radial/sweep elliptical gradients), and `isClippedToGlyph` (unclipped `SRC_IN` group opacity backdrops) in `SlugColrV1PaintCollector`; packaged `harfbuzz.wasm` under `packages/flutter_slug/assets/wasm/harfbuzz.wasm` (`platforms: [web]`) and added Flutter Web candidate URLs in `harfbuzz_face_web.dart`
- [x] **Single-source GLSL 460 shaders & `hook/build.dart`:** Authored `surface_math.glsl`, `slug_text.vert`, `slug_text.frag`, `emoji_sprite.vert`, and `emoji_sprite.frag` obeying all Four Hardware Shader & GPU Invariants (`fwidth(v_emCoord)` hoisted to line 1 of `main()`, zero early returns, every declared uniform/sampler referenced, premultiplied alpha output), compiled via `flutter_gpu_shaders` into `flutter_slug.shaderbundle` on native (`if (!input.config.buildCodeAssets) return;`) and partitioned with `platforms:` for raw GLSL -> `#version 300 es` WebGL2 translation on Web
- [x] **Dual GPU `SlugEngine` backends (`slug_engine_io.dart` + `slug_engine_web.dart`):**
  - `flutter_gpu` (Impeller) backend with safe `defaultColorFormat` fallback, bounded `tuning.colorRingSlots` (`4`) `StorageMode.devicePrivate` color ring (zero `GpuImageSurface`), incremental `copyBufferToTexture` row-range `uploadAtlasDelta`, `RGBA32F` `u_paintTex` live `COLRv1` gradient descriptor table, and `RGBA8` dynamic sprite atlas
  - Zero-PlatformView WebGL2 `OffscreenCanvas` (`stencil: true`, `premultipliedAlpha: true`) backend with `texSubImage2D` dirty-row `uploadAtlasDelta`, `EXT_disjoint_timer_query_webgl2` GPU timing, context-loss recovery, and synchronous `transferToImageBitmap()` -> `ui_web.createImageFromImageBitmap()` export
  - Pure-Dart synchronous RFC 2083/1951 PNG decoder (`png_decoder.dart`) for frame-1 `sbix`/`CBDT` strikes + `SlugSpriteAtlas` CPU composite fallback for arbitrary non-`srcOver` `COLRv1` blend graphs
  - Bounded LRU mesh cache (`tuning.maxCachedMeshes`, default `24`), `SlugTelemetryController` recording, and `SlugTimelineSpans` traces
- [x] **Declarative `SlugText` widget bring-up:** Wired `SlugText` for `.flat()` and `.planar3D(...)` via `CustomPaint`, physical-pixel DPR sizing, shared optional `engine`, automatic incremental `ensureLayoutBaked`, and immediate `ui.Image.dispose()` right after `Canvas.drawImageRect` (zero Flutter `TextPainter`/`Paragraph` usage)
- [x] **Step 2 cross-GPU goldens & unit tests:**
  - `step2_flat_serif_ligatures.png` (`EBGaramond` `1x` + `4x` serifs, em-dash, `ffi`/`ffl` ligatures)
  - `step2_code_and_variations.png` (`FiraCode` Light `300` & Bold `700` siblings sharing one `SlugEngine`/`SlugAtlasAccumulator` via incremental `uploadAtlasDelta`)
  - `step2_color_emojis_mixed.png` (multi-font `SlugFontChain` mixing `EBGaramond` with `COLRv0` Twemoji `🔥❤️`, `COLRv1` Noto elliptical radial gradient `🔥`, `🚀`, affine-transformed + group-opacity `🎫`, `CBDT` PNG `🔥🚀`, and `96px` zoomed vector inspection)
  - `step2_planar3d_card.png` (perspective-tilted `SlugDeformer.planar3D` card with serif, coding ligatures, and vector color emojis verifying `0.75px` analytic Jacobian dilation and specular lighting)
  - Resource, LRU eviction, incremental `uploadAtlasDelta`, telemetry, PNG premultiplication, `COLRv1` composite fallback, and byte-for-byte shader/asset parity tests

## Step 2 Performance & Golden Metrics (Impeller `flutter_gpu`, Windows x64)

| Benchmark / Gate | Result | Notes |
| :--- | :--- | :--- |
| `1080p` (`1920x1080`) Flat `renderFrame` CPU encode (`222` mixed serif/code/`COLRv1` glyphs, `912` tris) | `p50 = 0.198 ms`, `p95 = 0.299 ms`, `p99 = 0.431 ms` | Meets `p50 <= 0.25 ms`, `p99 <= 1.0 ms` target (`100` steady-state frames) |
| `1080p` (`1920x1080`) Planar3D `renderFrame` CPU encode (`specularIntensity: 0.30`) | `p50 = 0.193 ms`, `p95 = 0.288 ms`, `p99 = 0.308 ms` | Analytic quotient-rule Jacobian + `0.75px` vertex dilation |
| Cold multi-face Slug bake (`EBGaramond` + `FiraCode` + `NotoColorEmoji-COLRv1` `🔥🚀🎫`) | `29.96 ms` | Auto-bakes all `COLRv1` sub-glyph contours |
| Native color render-target ring | Exactly `4` textures (`colorRingSlots = 4`) | `StorageMode.devicePrivate`, zero `GpuImageSurface`, immediate `ui.Image.dispose()` |
| Verification suites | `dart analyze`: 0 issues; `slug_font`: `45/45` VM + `43/43` Chrome Wasm; `flutter_slug`: `26/26` Impeller `--enable-flutter-gpu`; `gallery_bench`: `1/1` test + `flutter build web --wasm` (`28.1s`) | Windows host verifies `dart2wasm` bundle + `harfbuzz.wasm` + raw `.glsl` partitioning; Linux CI runs `flutter test --platform chrome --wasm` |

## Step 3 Entry Criteria

Begin Step 3 only after Check-In #2 is approved and all items below remain green:

1. `dart analyze` reports zero issues across all workspace packages.
2. `packages/slug_font` passes `dart test` (VM FFI) and `dart test -p chrome --compiler dart2wasm` (Chrome Wasm + live VM parity).
3. `packages/flutter_slug` passes `flutter test --enable-impeller --enable-flutter-gpu` (native Impeller goldens) and `flutter test --platform chrome --wasm` (Linux CI Chrome Wasm goldens).
4. `apps/gallery_bench` passes `flutter test` and `flutter build web --wasm`, bundling `harfbuzz.wasm` and raw `.glsl` shaders (excluding `.shaderbundle` on Web).
5. All text, shader, config, and doc files maintain Unix `LF` line endings.
