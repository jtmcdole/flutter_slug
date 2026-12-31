# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs (multi-face keys, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji & ligature hit-test contracts), test fonts, golden harness, CI | Complete |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, `SlugFontChain` fallback, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji decoding, incremental `SlugAtlasAccumulator` (`SlugAtlasDelta`), ligature-aware `SlugTextLayout` hit-testing, `SlugCpuEvaluator` | Complete |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` + PNG emoji rendering, flat/planar3D text and emoji goldens | Complete |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`), `LOD1` subdivided glyph meshes (`4x1` / `4x2`), and front-to-back stencil passes | Ready for Check-In #3 |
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
- [x] **Step 2 cross-GPU goldens & unit tests:** `step2_flat_serif_ligatures.png`, `step2_code_and_variations.png`, `step2_color_emojis_mixed.png`, and `step2_planar3d_card.png`, plus resource, LRU eviction, incremental delta, telemetry, PNG premultiplication, and byte-for-byte shader parity tests

## Step 3 Deliverables Checklist

- [x] **Closed-form deformers & analytic screen-space Jacobians (`shaders/surface_math.glsl` + `slug_uniforms.dart`):**
  - `SlugCylinderFoldDeformer` (`kind == 2.0`, presets `.cylinderFold`, `.pageTurn`, `.stickerPeel`, `.scrollUnroll`): explicit `foldOrigin` or progress-swept fold axis along unit `dir` derived from `angleRadians` / `reverseDirection`; piecewise `C1` planar (`s <= 0`), cylindrical roll (`0 < s < pi*R`), and reflected overturned flap (`s >= pi*R`) with exact closed-form partial derivatives and perspective quotient-rule Jacobian (`0.75px` outward dilation stays exact up to the grazing horizon `theta = pi/2`)
  - `SlugCurvedSurfaceDeformer` (`kind == 3.0`, `.curvedPanel`): concave/convex cylindrical and toroidal dome wrapping across `arcRadians` and `verticalCurvature` with `depthOffset`, perspective foreshortening, exact orthogonal normals, and closed-form `dPixDx`/`dPixDy`
  - `SlugWaveRibbonDeformer` (`kind == 4.0`, `.wave`): directional sinusoidal wave displacement (`amplitude`, `wavelength`, `phase`, `angleRadians`) with analytic slope `k*A*cos(k*u + phase)`, exact orthogonal wave normal `normalize(-gz*wDir, 1)`, and closed-form `dPixDx`/`dPixDy`
  - Added `sheet_surface.vert` and `sheet_surface.frag` (rounded-corner SDF, border stroke, cylindrical crease AO, flap/cast drop shadow, and directional normal lighting), added to `flutter_slug.shaderbundle.json`, `pubspec.yaml` (`platforms: [web]`), and synced byte-for-byte into `slug_web_shader_fallback.dart` while preserving all Four Hardware Shader & GPU Invariants
- [x] **`LOD1` subdivided mesh builders (`slug_mesh_builder.dart`):**
  - Dispatches on `deformer.meshLod` for both vector quads (including affine-transformed `COLRv1` layers and horizontally mirrored verso layouts) and sprite quads: `lod0Quad1x1` (`4` verts / `2` tris), `lod1Strip4x1` (`10` verts / `8` tris), and `lod1Grid4x2` (`15` verts / `16` tris)
  - Enforces the interior dilation seam rule (`a_dilateDir.x == 0.0` at interior columns `1..columns-1`, `a_dilateDir.y == 0.0` at interior row `1` of `4x2`) with shared interior vertex indices so affine `v_emCoord` slopes remain continuous across every cell seam
- [x] **Front-to-back hardware stencil passes & multi-layer compositing (`SlugLayer`, `SlugRenderPlan`, `SlugEngine.renderLayers`):**
  - Single resized hardware `DepthStencilAttachment` (`StorageMode.deviceTransient` with safe `defaultDepthStencilFormat` fallback) on `flutter_gpu` (`slug_engine_io.dart`) and WebGL2 `OffscreenCanvas` (`stencil: true`, resetting `gl.stencilMask(0xFF)` before every `gl.clear`) on Web (`slug_engine_web.dart`)
  - Disjoint-bit front-to-back stencil culling around the cylinder horizon `s = 0.5 * pi * R`: overturned flap stamps `0x01`, curling front face tests `(stencil & 0x01) == 0` and stamps `0x02`, revealed flat background tests `(stencil & 0x03) == 0` and stamps `0x04` while receiving cast drop shadows; single-sided `.stickerPeel` (`doubleSided: false`) stamps the matte backing sheet while culling back-facing overturned ink
  - Documented `SlugLayer`, `SlugEngine.renderLayers`, and stencil buffer telemetry accessors in `docs/spec/01_public_api.md`
- [x] **Step 3 cross-GPU goldens & LOD/stencil verification tests (`step3_deformers_goldens_test.dart`, `step3_stencil_and_lod_test.dart`):**
  - `step3_cylinder_page_turn.png` (`EBGaramond` + `ffi`/`ffl` ligatures + `COLRv1` `🔥` curling via `.pageTurn(progress: 0.42, radius: 44, tiltDegrees: 12)` with verso flap over revealed flat background page)
  - `step3_sticker_peel_emojis.png` (diagonal `.stickerPeel(progress: 0.38, radius: 28, peelAngleDegrees: 35)` badge with bold `FiraCode` ligatures and `COLRv0`/`COLRv1` `🚀`/`🎫` peeling off a revealed dark card with blank adhesive underside)
  - `step3_curved_xr_panel.png` (concave XR HUD `.curvedPanel(radius: 340, arcRadians: 1.05, verticalCurvature: 0.18)` with monospace telemetry, ligatures, and `COLRv1` emojis)
  - `step3_wave_ribbon.png` (traveling `.wave(amplitude: 16, wavelength: 220, phase: 0.8, angleRadians: 0.15)` banner exercising `LOD1 4x2` grid subdivision and wave lighting normals)
  - Automated checks for `LOD0`/`LOD1` triangle counts in `SlugTelemetryController`, interior seam continuity + affine slope invariance, pixel-level hardware stencil occlusion, and zero-leak stencil buffer resizing across 6 framebuffer dimensions/DPRs

## Step 3 Performance & Golden Metrics (Impeller `flutter_gpu`, Windows x64)

| Benchmark / Gate (`1920x1080`, `100` steady-state frames) | Result | Notes |
| :--- | :--- | :--- |
| `pageTurn` 2-layer stenciled (`1533` glyphs across front/verso/background, `26,286` tris, `6` draws) | `p50 = 0.246 ms`, `p95 = 0.455 ms`, `p99 = 0.594 ms` | Front-to-back disjoint-bit stencil (`0x01`/`0x02`/`0x04`) + `LOD1 4x1` + `64x64` sheets |
| `stickerPeel` 2-layer stenciled (`264` glyphs, `18,096` tris, `5` draws) | `p50 = 0.224 ms`, `p95 = 0.308 ms`, `p99 = 0.426 ms` | Single-sided diagonal peel (`doubleSided: false`) + rounded-corner SDF stencil |
| `curvedPanel` concave XR HUD (`132` glyphs, `9,560` tris, `2` draws) | `p50 = 0.244 ms`, `p95 = 0.333 ms`, `p99 = 0.442 ms` | `LOD1 4x1` strip + toroidal concave dome normals |
| `wave` sinusoidal banner (`511` glyphs, `16,992` tris, `2` draws) | `p50 = 0.234 ms`, `p95 = 0.298 ms`, `p99 = 0.370 ms` | `LOD1 4x2` grid (`15` verts / `16` tris per glyph) + analytic wave normals |
| Native color ring & depth-stencil attachment | `4` color textures + `1` transient depth-stencil texture | Tracks framebuffer resizes `1:1` with zero leaks; `0` after `dispose()` |
| Verification suites | `dart analyze`: 0 issues; `slug_font`: `45/45` VM + `43/43` Chrome Wasm; `flutter_slug`: `34/34` Impeller `--enable-flutter-gpu`; `gallery_bench`: `1/1` test + `flutter build web --wasm` (`24.3s`) | All 7 raw `.glsl` shaders + `harfbuzz.wasm` partitioned onto Web (zero `.shaderbundle` on Web); Linux CI runs `flutter test --platform chrome --wasm` |

## Step 4 Entry Criteria

Begin Step 4 only after Check-In #3 is approved and all items below remain green:

1. `dart analyze` reports zero issues across all workspace packages.
2. `packages/slug_font` passes `dart test` (VM FFI) and `dart test -p chrome --compiler dart2wasm` (Chrome Wasm + live VM parity).
3. `packages/flutter_slug` passes `flutter test --enable-impeller --enable-flutter-gpu` (Step 0 + Step 2 + Step 3 native Impeller goldens & LOD/stencil tests) and `flutter test --platform chrome --wasm` (Linux CI Chrome Wasm goldens).
4. `apps/gallery_bench` passes `flutter test` and `flutter build web --wasm`, bundling `harfbuzz.wasm` and all 7 raw `.glsl` shaders (excluding `.shaderbundle` on Web).
5. All text, shader, config, and doc files maintain Unix `LF` line endings and byte-for-byte `slug_web_shader_fallback.dart` parity.
