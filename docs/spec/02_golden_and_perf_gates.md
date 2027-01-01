# Golden Testing and Performance Gates

This specification defines golden comparison rules across GPUs, test execution targets, performance budgets, and the six-step delivery checklist for `flutter_slug`.

## 1. Test Targets and Commands

Every pull request runs fast deterministic unit tests, static analysis, `dart doc` link validation, and Web Wasm builds on GitHub CI. Heavy hardware GPU suites (pixel goldens, 500-frame soak, and 1080p performance gates) are tagged `local-gpu` in `packages/flutter_slug/dart_test.yaml` so cloud VMs exclude them while workstations run the full suite on real GPU hardware before releases.

| Suite | Scope | Working Directory | Command |
| :--- | :--- | :--- | :--- |
| Static analysis | CI & local | `.` | `dart analyze` |
| Pure Dart font core (VM + FFI) | CI & local | `packages/slug_font` | `dart test -j 2` |
| Pure Dart font core (Wasm) | CI & local | `packages/slug_font` | `dart test -p chrome --compiler dart2wasm -j 2` |
| `flutter_slug` unit & Impeller smoke | CI (`ubuntu-24.04` Lavapipe) & local (`melos run test:ci`) | `packages/flutter_slug` | `xvfb-run -a flutter test --concurrency=2 --exclude-tags=local-gpu --enable-impeller --enable-flutter-gpu` |
| `flutter_slug` full hardware GPU (`local-gpu` goldens, soak, 1080p perf) | Local hardware GPU (`melos run test:gpu`) | `packages/flutter_slug` | `flutter test --concurrency=4 --enable-impeller --enable-flutter-gpu` |
| App unit tests & Web Wasm builds | CI & local | `apps/gallery_bench`, `apps/maltese_reader` | `flutter test` and `flutter build web --wasm` |
| App Impeller GPU tests | Local hardware GPU (`melos run test:gpu`) | `apps/gallery_bench`, `apps/maltese_reader` | `flutter test --enable-impeller --enable-flutter-gpu` |

On Linux CI (`ubuntu-24.04`), software Vulkan runs via Mesa Lavapipe (`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json`). On Windows hosts with Flutter 3.50.4, `_localCanvasKitHandler` in `flutter_tools/lib/src/test/flutter_web_platform.dart` checks `fullPath.startsWith('canvaskit/')` against backslash paths, so `flutter test --platform chrome --wasm` is not run on Windows or GPUless cloud CI; instead `slug_font.yml` verifies `dart2wasm` + `harfbuzz.wasm` in headless Chrome and `apps.yml` verifies `flutter build web --wasm`.

## 2. Fuzzy Golden Comparator Across GPUs

GPU drivers differ slightly in sub-pixel rounding and edge tie-breaking across Vulkan Lavapipe, ANGLE/D3D11, Metal, and Chrome WebGL2. Pixel-exact PNG matching flakes across these backends, so `packages/flutter_slug/test_support/slug_golden_comparator.dart` installs `SlugGoldenComparator` via `packages/flutter_slug/test/flutter_test_config.dart`.

### 2.1 Tolerance Thresholds

Default tolerance (`SlugPixelDiffTolerance`):
- `maxChannelDelta <= 4` (per RGBA channel on the `0..255` scale). Pixels whose maximum absolute channel delta across R, G, B, and A is at most 4 pass as driver rounding noise.
- `diffRatio <= 0.0015` (at most 0.15% of total image pixels may exceed `maxChannelDelta`).
- Dimension mismatches always fail with `diffRatio = 1.0`.

### 2.2 Failure Diagnostics

When a golden comparison fails, `SlugGoldenComparator` writes four PNG files under `test/failures/`. It then throws a `FlutterError` with the observed `maxChannelDelta`, exceeding pixel count, `diffRatio`, and active thresholds:
- `<golden>_masterImage.png`
- `<golden>_testImage.png`
- `<golden>_isolatedDiff.png`
- `<golden>_maskedDiff.png`

CI uploads `packages/flutter_slug/test/failures/**` on failure so visual regressions are inspectable without re-running locally.

### 2.3 How Chrome Wasm Uses `SlugGoldenComparator`

On `flutter test --platform chrome --wasm`, Flutter installs `HttpProxyGoldenComparator` inside the browser isolate. When `matchesGoldenFile` executes, the browser sends the encoded PNG to the host `flutter_tools` server, which runs `flutter_test_config.dart` inside a host `flutter_tester` VM process with `LocalFileComparator`.

`flutter_test_config.dart` uses a `dart.library.js_interop` conditional bridge (`test/golden_config_io.dart` vs `test/golden_config_web.dart`) because Flutter's `dart2wasm` test compiler only mounts `test/` under `org-dartlang-app:///`:
- On Dart VM (both native tests and the host golden worker for Chrome Wasm), `golden_config_io.dart` imports `../test_support/slug_golden_comparator.dart`, detects `LocalFileComparator`, and installs `SlugGoldenComparator`.
- On Web/Wasm inside the browser isolate, `golden_config_web.dart` is a no-op so `HttpProxyGoldenComparator` forwards frames cleanly to the host worker.

## 3. Performance and Memory Gates

Measured in `apps/gallery_bench` using `SlugTelemetryController` and Perfetto `Timeline` traces (`SlugTimelineSpans`):

| Metric | Target | Enforcement |
| :--- | :--- | :--- |
| Native color render-target pool | Exactly 4 textures (`colorRingSlots = 4`) | No `GpuImageSurface` usage; assert fixed ring size |
| Steady-state texture init | Zero `TexImage2DInitialization` stalls after warm-up | Perfetto trace inspection |
| Native `renderFrame` CPU encode | p50 <= 0.25 ms, p99 <= 1.0 ms (1080p page) | Benchmark harness gate (Step 5) |
| WebGL2 GPU frame time | p50 <= 1.0 ms (`EXT_disjoint_timer_query_webgl2`) | Benchmark harness gate (Step 5) |
| Page mesh VRAM bound | LRU capped at `maxCachedMeshes` (default 24) | Unit test + telemetry check |
| Test coverage (`slug_font` & `flutter_slug` logic) | >= 90% LCOV on pure-Dart modules | Coverage check per milestone |

## 4. Six-Step Milestone Checklist

| Step | Focus | Exit Criteria |
| :--- | :--- | :--- |
| Step 0 | Bootstrap | Workspace layout, specs, typed value APIs and stubs (multi-face `SlugGlyphKey`, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji and ligature hit-test contracts), test fonts, `SlugGoldenComparator`, smoke golden on Impeller and Chrome Wasm, and Ubuntu CI. |
| Step 1 | HarfBuzz, multi-face baking, and color extraction | `harfbuzz_ffi` (IO) and `harfbuzz.wasm` (Web) shaping with variations, features, and `SlugFontChain` fallback, monotonic `faceId` assignment, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji extraction, incremental `SlugAtlasAccumulator` with `SlugAtlasDelta` dirty rows, ligature-aware `SlugTextLayout` hit-testing, and `SlugCpuEvaluator` parity tests. |
| Step 2 | Flat, Planar3D, and Color Emoji GPU pipeline | Single-source GLSL shaders obeying all four GPU invariants, `hook/build.dart` shaderbundle build, 4-slot color ring, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` vector color layers + `sbix`/`CBDT` PNG fallback compositing, WebGL2 `OffscreenCanvas`, and text + emoji goldens on Impeller and Chrome Wasm. |
| Step 3 | Geometric deformers and stencil | Closed-form GLSL `(worldPos, normal, jacobian)` for `cylinderFold`, `curvedPanel`, and `wave`, `LOD0`/`LOD1` meshes, front-to-back stencil culling, and deformer goldens. |
| Step 4 | Motion, caching, selection, and widgets | `SlugGlyphMotionModifier` cluster transforms, `SlugTuning.autoRetained` caching, ligature-aware caret and selection hit-testing wired into `SlugText`, and debug overlays. |
| Step 5 | Benchmarks and release | `apps/gallery_bench` showcase (variable fonts, ligatures, color emojis, deformers), Perfetto latency sweeps, memory soak checks, `dart doc` validation, and release checklist. |
