# flutter_slug Agent Guide

`flutter_slug` is a GPU-native vector text engine for Flutter built on Eric Lengyel's Slug quadratic Bezier algorithm. It targets native `flutter_gpu` (Impeller) and zero-PlatformView WebGL2 `OffscreenCanvas`, backed by HarfBuzz (FFI on IO, Wasm on Web).

## Workspace Map

| Path | Role | Allowed Dependencies |
| :--- | :--- | :--- |
| `packages/slug_font` | Pure Dart shaping, outline extraction, and Slug atlas baking | `harfbuzz_ffi`, `ffi`, `web`, `meta` (zero Flutter SDK) |
| `packages/flutter_slug` | GPU renderers, GLSL shaders, deformers, widgets, and telemetry | `slug_font`, `flutter`, `flutter_gpu`, `flutter_gpu_shaders`, `hooks`, `code_assets`, `vector_math`, `web` |
| `packages/slug_test_fonts` | Internal workspace-only canonical `.ttf` font fixtures and verbatim license texts (`publish_to: none`) | None (zero Flutter SDK; pure Dart) |
| `apps/gallery_bench` | Showcase app, Perfetto benchmark runner, and integration goldens | `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, `material_ui` |
| `apps/maltese_reader` | Real-world 253-page *The Maltese Falcon* GPU book reader (1-up/2-up spreads, `PageTurnQueue`, 6x zoom inspector, 600-frame sweep) | `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, `material_ui` |
| `docs/spec/01_public_api.md` | Authoritative public Dart API contract | Spec only |
| `docs/spec/02_golden_and_perf_gates.md` | Cross-GPU golden tolerances, CI commands, and milestone gates | Spec only |
| `docs/STATUS.md` | Active milestone status and next-step entry criteria | Tracking only |

## Hard Bans and Ground-Truth Rules

1. Never use Flutter's text engine inside `slug_font` or `flutter_slug` rendering paths. `TextPainter`, `Paragraph`, `ParagraphBuilder`, and `Canvas.drawParagraph` are banned.
2. Never guess `flutter_gpu` symbols from memory. Before writing or editing any `flutter_gpu` call, inspect the installed SDK directly at `$FLUTTER_ROOT/bin/cache/pkg/flutter_gpu/lib/` (or `$FLUTTER_ROOT/packages/flutter_gpu/lib/` in a Flutter source checkout).
3. Keep `packages/slug_font` strictly pure Dart with zero `package:flutter` or `dart:ui` imports.
4. Never expose stringly-typed maps (`Map<String, double>`, `Map<String, int>`, `Map<String, Object?>`) in public APIs. Use `OpenTypeTag`, `SlugFontVariation`, `SlugFontFeatures`, and typed telemetry classes.
5. Enforce Unix `LF` (`\n`) line endings in every source, shader, config, and doc file.
6. Use modern Dart 3.11+ idioms: `sealed`/`final` class modifiers, extension types, records, dot shorthands, and collection control-flow elements. Avoid `.map()`/`.where()`/`.toList()` chains in production code.

## Four Hardware Shader and GPU Invariants

These four invariants were verified on real hardware in the `gpu_text` prototype and must never be regressed:

1. **Top-level derivatives in `slug_text.frag`.** Hoist `fwidth(v_emCoord)` to line 1 of `main()`, above every `if`, `discard`, or branch. Never use early `return` in `slug_text.frag`; use `if / else` blocks instead. Early returns cause SPIRV-Cross to wrap `main()` in `do { ... break; } while (false);`. On ANGLE/D3D11, that loop zeroes quad derivatives and degrades smooth glyphs to jagged 1-bit edges.
2. **Reference every declared uniform and sampler.** Every `uniform` block member and `sampler2D` declared in a GLSL stage must be referenced by that stage. Unused declarations trigger Flutter 3.50 Vulkan shader reflection crashes (`flutter/flutter#197160`).
3. **Bounded 4-slot color ring plus immediate disposal.** Native `flutter_gpu` renderers must use a fixed 4-slot `StorageMode.devicePrivate` color render-target ring instead of `GpuImageSurface`. Callers must call `ui.Image.dispose()` right after `Canvas.drawImageRect` to avoid `GpuImageSurface` unbounded pool growth (`flutter/flutter#197643`).
4. **Fixed 4096-wide atlas packing.** Because `flutter_gpu` omits `RG16UInt`/`R32UInt` and `f16` loses integer precision above 2048, bake two 4096-wide textures:
   - `u_curveTex`: `RGBA32F` (`width = 4096`), storing 2 consecutive texels per quadratic Bezier `(x1, y1, x2, y2)` and `(x3, y3, 0, 0)` without straddling a row boundary.
   - `u_bandTex`: `RGBA8` UNorm (`width = 4096`), packing two little-endian `uint16` values (`count`, `offset`) per texel, unpacked in GLSL via `uvec4(round(texelFetch(u_bandTex, loc, 0) * 255.0))`.

## Web and Native Asset Rules

- Guard `packages/flutter_slug/hook/build.dart` with `if (!input.config.buildCodeAssets) return;` so `impellerc` never runs on Web builds.
- Partition shader assets in `pubspec.yaml` with `platforms:`: ship `.shaderbundle` on native targets (`android`, `ios`, `linux`, `macos`, `windows`) and raw GLSL files plus `packages/slug_font/src/wasm/harfbuzz.wasm` on `web` (single canonical `harfbuzz.wasm` in `packages/slug_font/lib/src/wasm/`, never duplicated in `packages/flutter_slug`).
- Keep the single canonical copy of all 5 open-licensed `.ttf` test/showcase fonts (`lib/fonts/`) and 4 verbatim license texts (`lib/licenses/`) in `packages/slug_test_fonts`; never duplicate `.ttf` files in `packages/slug_font`, `packages/flutter_slug`, `apps/gallery_bench`, or `apps/maltese_reader`.
- Web rendering uses a single reusable WebGL2 `OffscreenCanvas` (`stencil: true`, `premultipliedAlpha: true`) exported synchronously via `transferToImageBitmap()` and `ui_web.createImageFromImageBitmap()`. Never add HTML `PlatformView` overlays for text rendering.
- Under `flutter test --platform chrome --wasm`, Flutter's `dart2wasm` test compiler only mounts `test/` as `org-dartlang-app:///`. Any import of `../test_support/` from `test/` must sit behind a `dart.library.js_interop` conditional bridge inside `test/`.

## Verification Commands

Run `dart analyze` from the repo root, and run package tests from each package directory so native build hooks (`harfbuzz_ffi`, `flutter_gpu_shaders`) execute (on Windows PowerShell, chain commands with `;`).

Heavy GPU suites in `packages/flutter_slug` (pixel goldens, 500-frame soak, and 1080p performance gates) are tagged `local-gpu` in `packages/flutter_slug/dart_test.yaml`:
- **CI / fast unit checks (`dart run melos run test:ci`):** Exclude `local-gpu` on `flutter_slug` (`--exclude-tags=local-gpu --enable-impeller --enable-flutter-gpu`), run `slug_font` VM + Chrome `dart2wasm` tests, and run CPU `flutter test` plus `flutter build web --wasm` on the apps.
- **Full local hardware GPU verification (`dart run melos run test:gpu`):** Run the full `flutter_slug` Impeller suite (including `local-gpu` goldens, soak, and 1080p perf gates) and app Impeller GPU tests on a workstation with hardware Vulkan/Metal/D3D11 before releases.

```bash
dart analyze
(cd packages/slug_font && dart test && dart test -p chrome --compiler dart2wasm)
# Fast CI unit + Impeller smoke suite (skips local-gpu goldens/soak/perf):
(cd packages/flutter_slug && flutter test --concurrency=4 --exclude-tags=local-gpu --enable-impeller --enable-flutter-gpu)
# Full local hardware GPU suite (includes local-gpu goldens, soak, and 1080p perf gates):
(cd packages/flutter_slug && flutter test --concurrency=4 --enable-impeller --enable-flutter-gpu)
(cd apps/gallery_bench && flutter test && flutter build web --wasm)
(cd apps/maltese_reader && flutter test && flutter build web --wasm)
# Local hardware GPU app verification:
(cd apps/gallery_bench && flutter test --enable-impeller --enable-flutter-gpu)
(cd apps/maltese_reader && flutter test --enable-impeller --enable-flutter-gpu)
```

Read `docs/STATUS.md` before starting a new step to confirm entry criteria and active scope.
