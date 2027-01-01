# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs (multi-face keys, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji & ligature hit-test contracts), test fonts, golden harness, CI | Complete |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, `SlugFontChain` fallback, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji decoding, incremental `SlugAtlasAccumulator` (`SlugAtlasDelta`), ligature-aware `SlugTextLayout` hit-testing, `SlugCpuEvaluator` | Complete |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` + PNG emoji rendering, flat/planar3D text and emoji goldens | Complete |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`), `LOD1` subdivided glyph meshes (`4x1` / `4x2`), and front-to-back stencil passes | Complete |
| Step 4 | `SlugGlyphMotionModifier`, `autoRetained` cache promotion, ligature-aware selection/caret UX in `SlugText`, debug overlays | Complete |
| Step 5 | `apps/gallery_bench`, Perfetto benchmark gates, soak tests, `dart doc` validation, READMEs, release hardening | Complete |
| Publish-Prep Step 1 | Deduplicate `.ttf` fonts into `packages/slug_test_fonts` and `harfbuzz.wasm` into `packages/slug_font`, verbatim license compliance + `LicenseRegistry`, `pub.dev` metadata / `CHANGELOG.md` / `.pubignore` | Complete |
| Publish-Prep Step 2 | Promote book-grade typography (`SlugTextAlign`, `firstLineIndent`, `sliceLines`, `compose`), 2-up book spread + gutter AO + paper grain + `SlugCamera` into `slug_font` & `flutter_slug`, and port `../gpu_text` completely to `apps/maltese_reader` (253-page pressure test) | Complete |
| Publish-Prep Step 3 | Right-sized Linux CI workflows (`lint.yml`, `slug_font.yml`, `flutter_slug.yml`, `apps.yml`) with `local-gpu` tag separation (`--exclude-tags=local-gpu` in CI vs `melos run test:gpu` locally) and `hooks_runner` cache, Chrome Wasm hang fixes, Melos 8+ release/OIDC `pub.dev` workflows (`release-{prepare,tag,publish}.yml`), publishable `slug_font` & `flutter_slug` metadata (GitHub Pages left manual) | Complete |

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

## Step 5 Deliverables Checklist

- [x] **`apps/gallery_bench` Flagship Interactive Studio (Native Desktop + Web Wasm):**
  - Shared `SlugEngine`, `StudioFontBundle` (all 5 bundled open-licensed fonts), and non-reentrant `SlugTelemetryController` (`ValueNotifier` post-frame bridge preventing idle repaint loops) with GPU-rendered `SlugText` / `SlugLabel` headers and live telemetry readouts
  - **Tab 1 (`BookCurlTab`):** Multi-page *The Maltese Falcon* reader (`MalteseFalconCorpus`) with smart quotes, `ffi`/`ffl` ligatures, inline `COLRv1` emojis, double-sided verso sheet text, pointer drag-to-curl + `SpringSimulation` settle physics, `progress`/`radius`/`angle` sliders, true live-vector `1x`/`3x`/`6x` cylinder-horizon zoom inspector, and switchable **Diagonal Sticker Peel** (`SlugDeformer.stickerPeel`)
  - **Tab 2 (`CardTabletopTab`):** Six interactive 3D perspective tabletop cards mixing serif headings, variable-weight `FiraCode` (`wght` `300..700` slider with cached derived siblings), `COLRv0`/`COLRv1`/`CBDT` emojis, live hover/drag `planar3D` tilt with specular sheen (`liveVector` amber under `.cacheStatus`), and resting `retainedCache` promotion (`0` GPU draws, emerald under `.cacheStatus`)
  - **Tab 3 (`KineticHudTab`):** Switchable `flat` / `planar3D` / `curvedPanel` / `wave` deformer playground with live `.cascade` / word-pop `SlugGlyphMotionModifier` scrubbers and click/drag text selection + caret stepping visibly slicing 1/3 and 2/3 across `ffi`, `ffl`, `!==`, and `=>` ligatures directly on 3D surfaces
  - **Tab 4 (`FontLabTab`):** Runtime `.ttf`/`.otf` font loading via pure HTML `<input type="file">` + `window` drag-and-drop on Web and local filesystem path + OS system font discovery on Desktop (zero native plugin bloat), emoji fallback chain toggles, full `SlugFontFeatures` (`SlugLigatureMode`, `SlugNumericFigure`, `kern`, `smallCaps`, `slashedZero`, `ss01`..`ss05`), and variable axis sliders (`wght`, `slnt`, `GRAD`)
  - **Global Diagnostic Toolbar & Drawer (`StudioDiagnosticDrawer` + `GalleryBenchmarkRunner`):** Live `SlugDebugOverlayMode`, `SlugRenderPolicy`, and `opticalStemBoost` toggles, live GPU resource counters, and one-click **600-Frame Benchmark Sweep** reporting `p50`/`p95`/`p99` `cpuEncodeMs`, `gpuTimeMs`, `meshBuildMs`, `drawCallCount`, `colorRingTextureCount`, `retainedSnapshotCount`, and `cachedMeshCount`
- [x] **Automated Memory Soak & Performance Gates (`step5_memory_soak_test.dart`, `step5_perf_gates_test.dart` + `apps/gallery_bench/test/widget_test.dart`):**
  - 500-frame multi-mode soak cycling all 5 `SlugDeformer`s, animated `SlugCascadeGlyphMotion`, incremental `ensureLayoutBaked` across all 5 vendored fonts + variable weight siblings, 5 framebuffer resize/DPR steps, and 6 `autoRetained` `SlugText` + `SlugScene` mount/unmount cycles asserting `colorRingTextureCount <= 4`, `stencilTextureCount <= 1`, `cachedMeshCount <= 24`, and `retainedSnapshotCount == 0`
  - Steady-state 1080p (`1920x1080`) latency gates recording exact `p50`/`p95`/`p99` with `meshBuild.p99Ms == 0.0` and CI-safe Lavapipe/Wasm bounds
  - `apps/gallery_bench` widget tests exercising all 4 tabs, every debug overlay and render policy, control interactions, and a 24-frame automated GPU benchmark sweep (passing cleanly under both plain `flutter test` and `flutter test --enable-impeller --enable-flutter-gpu`; CI updated to run both)
- [x] **Documentation, `dart doc`, & Release Hardening:**
  - Enabled `comment_references: true` across workspace `analysis_options.yaml` files and resolved all 10 cross-file doc imports; `dart doc` passes with `0 warnings` and `0 errors` in both `packages/slug_font` and `packages/flutter_slug`
  - Authored prose-audited developer `README.md`s at workspace root, `packages/slug_font/README.md`, and `packages/flutter_slug/README.md` with Mermaid architecture diagrams, typed API quickstarts, platform build notes, and verification/CI commands
  - Final hygiene audit verified `0` `_tmp_*` files, `0` forbidden `TextPainter`/`Paragraph`/`drawParagraph` calls in library rendering paths, `90.70%` pure-Dart `slug_font` LCOV coverage, byte-for-byte `slug_web_shader_fallback.dart` parity, and `0` CRLF files across the repository

## Step 5 Final Performance, Coverage & Verification Metrics (Windows x64, Impeller `flutter_gpu`)

| Gate / Suite | Observed Result | Bounds / Target |
| :--- | :--- | :--- |
| 1080p Flat Live Vector (`525` glyphs + `COLRv1`, `1,142` tris, `1` draw, `120` frames) | `cpuEncode`: `p50 = 0.180 ms`, `p95 = 0.276 ms`, `p99 = 0.432 ms` (uninstrumented); `0.191 / 0.346 / 0.655 ms` under LCOV; `meshBuild p99 = 0.000 ms` | Hardware target `p50 <= 0.25 ms`, `p99 <= 1.0 ms` (`<= 0.50 ms` gate) |
| 1080p CurvedPanel + Animated `.cascade` (`525` glyphs, `4,568` tris, `1` draw, `120` frames) | `cpuEncode`: `p50 = 0.216 ms`, `p95 = 0.354 ms`, `p99 = 1.185 ms` (uninstrumented); `0.252 / 0.497 / 0.954 ms` under LCOV; `meshBuild p99 = 0.000 ms` | Zero steady-state mesh rebuilds (`0.000 ms`) |
| 500-Frame Multi-Mode Soak + 6x `autoRetained` Mount/Unmount Cycles (`524` samples) | `cpuEncode p50 = 0.266 ms`, `ring = 4`, `stencil = 1`, `meshes = 24`, `retained = 0` at teardown | `ring <= 4`, `stencil <= 1`, `meshes <= 24`, `retained == 0` |
| Pure-Dart & Core LCOV Coverage | `packages/slug_font`: **`90.70%`** (`1969/2171`); `packages/flutter_slug` overall: `83.32%` (`3211/3854`, with `deformer` `94.1%`, `uniforms` `94.0%`, `motion_table` `97.9%`, `telemetry` `93.3%`, `tuning`/`engine`/`layer`/`cache_overlay`/`style` `100%`) | `>= 90%` pure-Dart core (`slug_font`) |
| `dart doc` & Static Analysis | `dart analyze` (`comment_references: true`): `0` issues; `slug_font` `dart doc`: `0` warnings / `0` errors; `flutter_slug` `dart doc`: `0` warnings / `0` errors | Zero warnings, zero errors |
| Full Verification Matrix | `slug_font`: `45/45` VM + `43/43` Chrome Wasm; `flutter_slug`: `48/48` Impeller `--enable-flutter-gpu`; `gallery_bench`: `2/2` CPU + `2/2` Impeller GPU + `flutter build web --wasm` (`31.9s`); `0` CRLF files; `0` forbidden text-engine calls; `0` `_tmp_*` files | All 5 bundled fonts + `harfbuzz.wasm` + all 9 raw GLSL shaders on Web (zero `.shaderbundle` on Web) |

## Publish-Prep Step 1 Deliverables Checklist

- [x] **Single canonical `.ttf` & `.wasm` sources across the workspace:**
  - Created internal pure-Dart workspace package `packages/slug_test_fonts` (`publish_to: none`, `resolution: workspace`, zero Flutter/UI dependencies) holding the sole canonical 5 `.ttf` fonts under `lib/fonts/` and 4 full verbatim license texts under `lib/licenses/` (`OFL-1.1.txt`, `Apache-2.0.txt`, `CC-BY-4.0.txt`, `MIT-HarfBuzz.txt`)
  - Deleted all duplicate `.ttf` folders (`packages/slug_font/test_assets/`, `packages/flutter_slug/test/test_fonts/`, `apps/gallery_bench/assets/fonts/`); `git ls-files '*.ttf'` outputs exactly 5 files
  - Deduplicated `harfbuzz.wasm` by referencing `packages/slug_font/src/wasm/harfbuzz.wasm` (`platforms: [web]`) directly in `packages/flutter_slug/pubspec.yaml` and deleting `packages/flutter_slug/assets/wasm/harfbuzz.wasm`; `git ls-files '*.wasm'` outputs exactly 1 file and `flutter build web --wasm` bundles `build/web/assets/packages/slug_font/src/wasm/harfbuzz.wasm` cleanly
  - Wired `packages/slug_font` (VM `Isolate.resolvePackageUri` + Chrome Wasm `spawnHybridUri`), `packages/flutter_slug` (`flutter_tester` `.dart_tool/package_config.json` + Web `/packages/slug_test_fonts/fonts/`), and `apps/gallery_bench` (`rootBundle.load('packages/slug_test_fonts/fonts/...')`) to `slug_test_fonts`
- [x] **Full open-source & font license compliance:**
  - Added MIT `LICENSE` (matching `../gpu_text/LICENSE`) with third-party notices for HarfBuzz (`harfbuzz.wasm`, MIT / Old MIT) and Eric Lengyel's Slug algorithm (U.S. Patent No. 10,373,352 public domain / MIT-Apache-2.0 reference shaders) at workspace root, `packages/slug_font/LICENSE`, and `packages/flutter_slug/LICENSE`
  - Added `apps/gallery_bench/lib/src/studio_licenses.dart` (`registerStudioLicenses()`) wired into `main()`, `GalleryStudioScreen.initState()`, and `StudioDiagnosticDrawer` (`showLicensePage`), verified by widget test asserting full verbatim license text in `LicenseRegistry.licenses`
- [x] **`pub.dev` readiness & verification:**
  - Added `CHANGELOG.md` (`0.1.0`), `repository` / `issue_tracker` metadata, `.pubignore` (excluding `test/`, `test_support/`, goldens, coverage, build artifacts), and self-contained `packages/slug_font/analysis_options.yaml`
  - Verified `dart analyze` (`0` issues), `slug_font` non-dev deps (zero Flutter/`dart:ui`), `dart doc --validate-links` (`0` warnings / `0` errors on both `slug_font` and `flutter_slug`), `slug_font` (`45/45` VM + `43/43` Chrome `dart2wasm`), `flutter_slug` (`48/48` Impeller `--enable-flutter-gpu`), `gallery_bench` (`3/3` CPU + `3/3` Impeller GPU + `flutter build web --wasm` with all 5 fonts, 4 licenses, `harfbuzz.wasm`, and 9 raw GLSL shaders in `build/web/assets/`), and `0` CRLF files

## Publish-Prep Step 2 Deliverables Checklist

- [x] **First-class library upgrades (`packages/slug_font` & `packages/flutter_slug`):**
  - Added `enum SlugTextAlign { start, center, end, justify }`, `firstLineIndent` (without synthetic spaces, preserving exact UTF-16 `clusters`/`hitTest`/`caretForOffset`/`selectionBoxesForRange`), per-glyph `fontSize` on `SlugPositionedGlyph`, `SlugLayoutBlock`, `SlugParagraphLayout.sliceLines(...)`, and `SlugParagraphLayout.compose(...)` in `packages/slug_font` (`text_align_and_indent_test.dart`, 48/48 VM + 46/46 Chrome Wasm)
  - Added `SlugCamera` (vertex-shader live-vector zoom/pan/fit with exact analytic Jacobians and zero mesh rebuilds), `SlugSpreadSide`, `spineAnchored` cylinder fold with smooth `t -> 1` landing taper, spine gutter ambient occlusion (`gutterShadowStrength`), cross-spine cast flap drop-shadow routing (`layerMode = 1.0`, `curlActive = 0.0` on opposite spread halves), zoom-adaptive `fwidth`-gated 2-octave procedural paper grain (`paperGrainIntensity` in `sheet_surface.frag`), and `SlugTextStyle` `textAlign`/`firstLineIndent` in `packages/flutter_slug`
  - Synced `slug_web_shader_fallback.dart` byte-for-byte with all 9 GLSL shaders, verified identical `VertUniforms` (`192` bytes) and `*FragUniforms` reflection across all 4 pipelines, updated `docs/spec/01_public_api.md`, and added `step6_two_up_spread_test.dart` + `step6_two_up_book_spread.png` golden
  - Hardened native `SlugEngineBackend` (`slug_engine_io.dart`) with a 4-frame `_inFlightResources` / `_inFlightRetainedDisposals` retention ring, dedicated `DeviceBuffer` uploads for `decor_quad` geometry, and wall-time/byte-budget gated `HostBuffer.reset()`, eliminating an intermittent Windows `flutter_tester.exe` `0xC0000005` race during rapid synthetic tab-switch pumps (`apps/gallery_bench` Impeller GPU passes **5/5 consecutive runs**)
- [x] **Full port of `../gpu_text` to `apps/maltese_reader` (zero custom engine plumbing):**
  - Registered `apps/maltese_reader` in root `pubspec.yaml` workspace depending only on `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, and `material_ui` (zero direct `flutter_gpu`, `harfbuzz_ffi`, `dart:ffi`, WebGL2, or custom shaders; zero duplicated `.ttf` or `.wasm` files)
  - Bundled Dashiell Hammett's 1930 US public-domain *The Maltese Falcon* HTML corpus (`assets/corpus/maltese_falcon.html`, Unix LF), `CorpusLoader`, chunked `BookPaginator` (`253` pages, `20` chapters, `363,705` chars, `367,613` glyphs, `84` unique glyphs through `SlugTextLayout.layout` + `SlugParagraphLayout.compose`), `ReaderSceneBuilder` (`1-up` and `2-up` spreads), `PageTurnQueue` rapid spring chaining (`280 -> 3000` stiffness), interactive pointer drag/wheel/keyboard curls, page scrubber & chapter jump, `1x`/`2.5x`/`6x` crispness zoom + pan lens, `SlugDebugOverlayMode` menu, `autoRetained` `0`-GPU-draw idle sleep, `ReaderBenchmarkRunner` 600-frame sweep HUD, and verbatim `LicenseRegistry` registration
  - Updated `.github/workflows/ci.yml` to test and build `apps/maltese_reader` (CPU, Linux Impeller GPU via `xvfb-run`, and Web Wasm) and added dual GitHub Pages build scripts (`tool/build_pages.sh`, `tool/build_pages.ps1`) serving `apps/maltese_reader` at `/flutter_slug/` and `apps/gallery_bench` at `/flutter_slug/studio/`

## Publish-Prep Step 2 Full-Novel & Verification Metrics (Windows x64, Impeller `flutter_gpu`)

| Gate / Suite | Observed Result | Bounds / Target |
| :--- | :--- | :--- |
| Full-novel pagination (*The Maltese Falcon*, 20 chapters) | `253` pages, `363,705` chars, `367,613` glyphs, `84` unique glyphs; `486–700 ms` total (`1.92–2.77 ms/pg`) | 100% via `SlugTextLayout.layout` (`justify` + `firstLineIndent`) + `SlugParagraphLayout.compose` |
| `apps/maltese_reader` Impeller GPU multi-spread curl sweep (`1280x578`, 4 spreads, 2-up) | `134.4–260.8 fps`, `cpuEncode p50 = 0.34–0.73 ms`, **`meshBuild p99 = 0.000 ms`**, `avgDraws = 7.5`, `ring = 4`, `stencil = 1`, `meshes = 18` | `ring <= 4`, `stencil <= 1`, `meshes <= 24`, zero steady-state mesh rebuilds |
| `apps/maltese_reader` idle sleep (`autoRetained`) | Promotes resting flat spread to `retainedCache (0 GPU draws)` | `0` GPU draws while reading a settled page |
| Duplication, leak & hygiene gates | `git ls-files '*.ttf'` = `5`; `git ls-files '*.wasm'` = `1`; `0` custom engine leaks in `apps/maltese_reader/lib`; `0` CRLF files; `0` `_tmp_*`/`_diag_*` files | Strict zero duplication and LF-only hygiene |
| Full Verification Matrix | `dart analyze`: `0` issues; `slug_font`: `48/48` VM + `46/46` Chrome Wasm + `dart doc` (`0` warnings); `flutter_slug`: `52/52` Impeller `--enable-flutter-gpu` + `dart doc` (`0` warnings); `gallery_bench`: `3/3` CPU + **5/5 consecutive** Impeller GPU (`3/3`) + `flutter build web --wasm` (`50.8s`); `maltese_reader`: `3/3` CPU + `3/3` Impeller GPU + `flutter build web --wasm` (`47.0s`) | Both Web Wasm builds ship all 9 raw GLSL shaders + `harfbuzz.wasm` + canonical `slug_test_fonts` (zero `.shaderbundle` on Web). Note: Windows `flutter test --platform chrome --wasm` hits Flutter 3.50's known `flutter.js` iframe host stall (CI Linux runs Chrome Wasm goldens). |

## Publish-Prep Step 3 Deliverables Checklist (Multi-VM CI, Chrome Wasm Hardening & Melos 8+ Release Workflows)

- [x] **Right-sized Linux CI workflows and `local-gpu` hardware test separation (manual GitHub Pages preserved):** Replaced monolithic `.github/workflows/ci.yml` with 4 dedicated SHA-pinned workflows (`lint.yml`, `slug_font.yml`, `flutter_slug.yml`, `apps.yml`) using `flutter-version: '3.50.4'` (`channel: stable`, aligned with `pubspec.lock` `dart: ">=3.14.0 <4.0.0"`), `actions/cache@v5` on `.dart_tool/hooks_runner`, top-level `permissions: {}`, and PR concurrency cancel-in-progress. Declared `local-gpu` in `packages/flutter_slug/dart_test.yaml` and tagged heavy golden, 500-frame soak, and 1080p performance suites (`smoke_golden_test.dart`, `step2`–`step4` goldens, `step5_memory_soak_test.dart`, `step5_perf_gates_test.dart`, and the golden group in `step6_two_up_spread_test.dart`). CI runs fast deterministic checks (`flutter_slug.yml`: single `unit_and_impeller_smoke` job with `--exclude-tags=local-gpu --enable-impeller --enable-flutter-gpu`; `slug_font.yml`: `vm_ffi` + `chrome_wasm`; `apps.yml`: `[gallery_bench, maltese_reader] x [unit_tests (CPU flutter test), web_wasm]`), while full hardware GPU suites run locally via `dart run melos run test:gpu` (`test:ci` mirrors CI). Left GitHub Pages deployment completely manual.
- [x] **Chrome Wasm hang hardening (`slug_engine_web.dart`, `test_font_loader_web.dart`, `harfbuzz_face_web.dart`):** Confirmed `SkwasmRenderer.createImageFromImageBitmap` is synchronous (`SkwasmImage` handle); eliminated 18 async `rootBundle.loadString` shader fetches per `SlugEngine.create()` by loading directly from compile-time `kSlugWebFallbackShaderSources`; added `WEBGL_lose_context.loseContext()` + canvas zeroing in `SlugEngineBackend.dispose()` to prevent Chromium 16-context eviction of Skwasm's surface; and added `15 s` `AbortController` timeouts with URL/step diagnostics to Web font fetches, `harfbuzz.wasm` fetches, and `WebAssembly.instantiate`.
- [x] **Parallel test isolate split:** Split `step5_soak_and_perf_gates_test.dart` into `step5_memory_soak_test.dart` and `step5_perf_gates_test.dart` so soak and 1080p perf gates execute concurrently across isolates.
- [x] **Melos 8+ workspace & publishable packages:** Added `melos: ^8.0.0` (`8.11.1`) and `melos:` config (`command.version` + `analyze`, `doc`, `test`, `publish:dry-run` scripts) to root `pubspec.yaml`; removed `publish_to: none` and added `topics:` + `platforms:` + package-scoped `repository:` URLs on `packages/slug_font` and `packages/flutter_slug` while keeping `slug_test_fonts`, `gallery_bench`, and `maltese_reader` private (`publish_to: none`).
- [x] **`termui`-style Melos 8+ release & `pub.dev` OIDC workflows:** Added `.github/workflows/release-prepare.yml` (`workflow_dispatch` `standard`/`prerelease`/`graduate` + `MY_PAT` PR creation), `.github/workflows/release-tag.yml` (`chore(release):` `<package>-v<version>` tag creation + publish dispatch), and `.github/workflows/release-publish.yml` (`push: tags: ['*-v*']` + `workflow_dispatch`, `id-token: write` OIDC automated publishing).

## Review Gate

Publish-Prep Step 3 is complete and verified. Paused for user review before committing and publishing initial `0.1.0` releases.
