# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs (multi-face keys, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji & ligature hit-test contracts), test fonts, golden harness, CI | Complete |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, `SlugFontChain` fallback, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji decoding, incremental `SlugAtlasAccumulator` (`SlugAtlasDelta`), ligature-aware `SlugTextLayout` hit-testing, `SlugCpuEvaluator` | Complete |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` + PNG emoji rendering, flat/planar3D text and emoji goldens | Complete |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`), `LOD1` subdivided glyph meshes (`4x1` / `4x2`), and front-to-back stencil passes | Complete |
| Step 4 | `SlugGlyphMotionModifier`, `autoRetained` cache promotion, ligature-aware selection/caret UX in `SlugText`, debug overlays | Ready for Check-In #4 |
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
  - `SlugCylinderFoldDeformer` (`kind == 2.0`, presets `.cylinderFold`, `.pageTurn`, `.stickerPeel`, `.scrollUnroll`), `SlugCurvedSurfaceDeformer` (`kind == 3.0`, `.curvedPanel`), and `SlugWaveRibbonDeformer` (`kind == 4.0`, `.wave`) with exact closed-form partial derivatives and perspective quotient-rule Jacobians
  - `sheet_surface.vert` / `sheet_surface.frag` with rounded-corner SDF, border stroke, cylindrical crease AO, cast drop shadow, and directional lighting
- [x] **`LOD1` subdivided mesh builders (`slug_mesh_builder.dart`):** `lod0Quad1x1`, `lod1Strip4x1`, and `lod1Grid4x2` obeying the interior dilation seam rule across vector, `COLRv1`, mirrored verso, and sprite quads
- [x] **Front-to-back hardware stencil passes & multi-layer compositing (`SlugLayer`, `SlugRenderPlan`, `SlugEngine.renderLayers`):** Single resized hardware `DepthStencilAttachment` on native and `stencil: true` on WebGL2 with disjoint-bit culling around the cylinder horizon `s = 0.5 * pi * R`
- [x] **Step 3 cross-GPU goldens & LOD/stencil verification tests:** `step3_cylinder_page_turn.png`, `step3_sticker_peel_emojis.png`, `step3_curved_xr_panel.png`, and `step3_wave_ribbon.png`

## Step 4 Deliverables Checklist

- [x] **Orthogonal GPU per-cluster motion (`SlugGlyphMotionModifier` + `slug_motion_table.dart`):**
  - Wired `SlugStaticGlyphMotion` (`.none()`), `SlugClusterTransformMotion` (`.clusters(...)`), and `SlugCascadeGlyphMotion` (`.cascade(...)`) across both `slug_text.vert` (monochrome, `COLRv0`, `COLRv1` solid & gradient) and `emoji_sprite.vert` (`sbix`/`CBDT` + composite sprites), composing orthogonally before all 5 `SlugDeformer` surfaces
  - Stored `a_clusterMeta` `(clusterIndex, pivotX, pivotY, mirrorSignX)` and `a_gridCoord` `(col, row, cols, rows)` in cached GPU meshes and packed per-frame cluster transforms into a `1024`-wide `RGBA32F` `u_motionTex` (`1x1` identity placeholder when `.none()`, zero GPU uploads on `.none()` and zero `SlugBuiltMesh` rebuilds during 60–120 FPS motion animations)
  - Rotated & scaled `a_emBasis` (`uLocal`, `vLocal`) by the exact cluster 2x2 scale-rotation matrix prior to `evalSurfaceWithJacobian` so `0.75px` outward Jacobian dilation remains exact under rotation/scaling while handling `scale == 0.0` / `opacity == 0.0` cleanly with zero `NaN`s and preserving unmoved `v_paintCoord` gradients and premultiplied alpha invariants
- [x] **Ring-isolated retained surface caching (`SlugRenderPolicy` + `SlugText` + `SlugScene`):**
  - Implemented `alwaysLiveVector`, `autoRetained`, and `aggressiveCache` in `SlugText` and the new multi-layer `SlugScene` widget using dedicated widget-owned `StorageMode.devicePrivate` textures (`isolateOutput: true` on `SlugEngine`) that never alias the shared 4-slot `_colorRing`
  - Fixed multi-widget single-frame `HostBuffer` rotation (post-frame reset + safe block budget) and same-frame `_colorRing` overflow isolation so arbitrarily many sibling live `SlugText` widgets sharing one `SlugEngine` never corrupt each other's uniforms or pending render targets
  - Tracked active retained handles via `SlugEngine.retainedSnapshotCount` / `releaseRetainedImage`, exposing `atlasEpoch` and `recordRetainedCacheHit`, with immediate disposal upon any `RenderSignature` mutation (including canvas zoom/scale changes) or widget `dispose()`
- [x] **Ligature-aware selection, caret & deformer-aware hit-testing UX (`SlugText`, `SlugLayer`, `SlugSurfaceHitMapper`, `decor_quad.vert/.frag`):**
  - Added typed `selection`, `selectionColor`, `caretOffset`, `caretAffinity`, `caretColor`, `caretWidth`, `onTapDown`, and `onPanUpdate` to `SlugText` (and deformed selection/caret rendering on `SlugLayer` / `SlugEngine.renderFrame`)
  - Batched fractional ligature selection boxes and caret bars through `decor_quad.vert` + `decor_quad.frag` (`surface_math.glsl`, dynamically subdivided on `LOD1` curved/wave/cylinder surfaces) right behind glyph ink with exact stencil and horizon parity
  - Implemented `SlugSurfaceHitMapper` (`projectToWidget` / `unprojectToLayout`) with exact O(1) identity (`flat`), closed-form 3x3 inverse homography (`planar3D`), and damped Newton-Raphson inversion (`curvedPanel`, `wave`, `cylinderFold`)
- [x] **All four GPU diagnostic overlays (`SlugDebugOverlayMode`):**
  - `.bandHeatmap`: counts actual horizontal + vertical band curve iterations executed before descending `maxCoord` early-exit `break` in `slug_text.frag` (navy -> blue -> cyan -> green -> yellow -> orange -> red) with crisp glyph contour highlights
  - `.wireframe`: anti-aliased `fwidth(v_grid.xy)` outer `0.75px` dilated quad bounds (cyan), interior `LOD1` `4x1`/`4x2` subdivision cell seams (amber), and faint cell diagonals across `slug_text.frag` and `emoji_sprite.frag`
  - `.overdraw`: true additive (`ONE + ONE`) hardware fragment touch accumulation distinguishing single-quad monochrome glyphs from multi-layer `COLRv0`/`COLRv1` emoji stacks while honoring opaque sheet stencil culling
  - `.cacheStatus`: pure-Canvas geometric overlay (`slug_cache_overlay.dart`, zero `TextPainter`) distinguishing `liveVector` (warm amber frame + lightning badge) from `retainedCache` (cool emerald frame + check badge) without tainting retained textures
- [x] **Step 4 cross-GPU goldens & verification tests (`step4_motion_cache_and_ux_test.dart`, `step4_goldens_test.dart`):**
  - `step4_motion_on_deformed_surface.png`, `step4_ligature_selection_and_caret.png`, and `step4_debug_overlays.png`
  - Automated proofs for zero-rebuild motion animations, `scale == 0` / `opacity == 0` safety, `autoRetained` 5-frame promotion with `drawCallCount == 0` and bit-for-bit `diffRatio == 0.0` pixel parity, `aggressiveCache` / `alwaysLiveVector` / canvas zoom wake, 6-widget shared-engine retained isolation under 4-slot ring churn + zero-leak disposal, 6-widget simultaneous live non-aliasing, and flat + `planar3D` `"ffi"` 1st/2nd/3rd-third ligature tap hit-testing

## Step 4 Performance & Golden Metrics (Impeller `flutter_gpu`, Windows x64)

| Benchmark / Gate (`1920x1080`, `100` steady-state frames) | Result | Notes |
| :--- | :--- | :--- |
| `.cascade` motion on `curvedPanel` (`480` glyphs + `COLRv1` emojis, `5,840` tris, `1` draw) | `p50 = 0.260 ms`, `p95 = 0.376 ms`, `p99 = 0.463 ms` | **`meshBuildMs p99 = 0.000 ms`** — zero mesh rebuilds across animated `progress` |
| Deformed selection + caret on `wave` (`480` glyphs, `12,304` tris, `2` draws) | `p50 = 0.332 ms`, `p95 = 0.607 ms`, `p99 = 0.770 ms` | `1` batched subdivided `decor_quad` draw + `1` `LOD1 4x2` Slug draw |
| `SlugText` `autoRetained` steady-state (`SlugRenderPath.retainedCache`) | `p50 = 0.010 ms`, `p95 = 0.017 ms`, `p99 = 0.047 ms` | **`drawCallCount == 0`**, `triangleCount == 0`, **`diffRatio == 0.0`** parity vs live frame |
| Ring isolation & resource bounds (`6` sibling `SlugText` widgets on `1` engine) | `colorRingTextureCount <= 4`, `retainedSnapshotCount = 6 -> 0` on dispose | `0.0` pixel diff across all `6` retained widgets after `8` live 4-slot ring churns |
| Verification suites | `dart analyze`: 0 issues; `slug_font`: `45/45` VM + `43/43` Chrome Wasm; `flutter_slug`: `44/44` Impeller `--enable-flutter-gpu`; `gallery_bench`: `1/1` test + `flutter build web --wasm` (`22.4s`) | All `9` raw shaders (`surface_math.glsl`, `slug_text.*`, `emoji_sprite.*`, `sheet_surface.*`, `decor_quad.*`) + `harfbuzz.wasm` partitioned onto Web (zero `.shaderbundle` on Web); `0` CRLF files; byte-for-byte `slug_web_shader_fallback.dart` parity |

## Step 5 Entry Criteria

Begin Step 5 only after Check-In #4 is approved and all items below remain green:

1. `dart analyze` reports zero issues across all workspace packages.
2. `packages/slug_font` passes `dart test` (VM FFI) and `dart test -p chrome --compiler dart2wasm` (Chrome Wasm + live VM parity).
3. `packages/flutter_slug` passes `flutter test --enable-impeller --enable-flutter-gpu` (Step 0 + Step 2 + Step 3 + Step 4 native Impeller goldens, motion, caching, hit-testing, and overlay tests) and `flutter test --platform chrome --wasm` (Linux CI Chrome Wasm goldens).
4. `apps/gallery_bench` passes `flutter test` and `flutter build web --wasm`, bundling `harfbuzz.wasm` and all 9 raw shaders (excluding `.shaderbundle` on Web).
5. All text, shader, config, and doc files maintain Unix `LF` line endings and byte-for-byte `slug_web_shader_fallback.dart` parity.
