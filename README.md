# flutter_slug

`flutter_slug` is a GPU-native vector text engine for Flutter based on Eric Lengyel's Slug quadratic Bezier algorithm. Fragment shaders evaluate glyph outlines directly with anisotropic screen-space anti-aliasing. Text stays sharp under arbitrary zoom, 3D perspective, cylindrical page folds, curved XR panels, and wave motion.

Native targets render through `flutter_gpu` on Impeller (Vulkan, Metal, and ANGLE/GLES). Web targets render through a single reusable WebGL2 `OffscreenCanvas` exported synchronously as an `ImageBitmap` with zero HTML `PlatformView` overlays. Neither `slug_font` nor `flutter_slug` calls `TextPainter`, `Paragraph`, `ParagraphBuilder`, or `Canvas.drawParagraph`.

## Architecture

```mermaid
flowchart LR
  Bytes["TTF / OTF Font Bytes"] --> HB["slug_font (HarfBuzz FFI / Wasm)"]
  HB --> Layout["SlugParagraphLayout (UAX #29 + Ligature Hit-Testing)"]
  HB --> Color["COLRv0 / COLRv1 / sbix / CBDT Extractor"]
  HB --> Baker["SlugAtlasAccumulator (4096-wide RGBA32F + RGBA8)"]
  Layout --> Engine["SlugEngine (Impeller flutter_gpu / WebGL2 OffscreenCanvas)"]
  Color --> Engine
  Baker --> Engine
  Engine --> Widgets["SlugText & SlugScene (Deformers, Motion, Retained Cache)"]
  Engine --> Telemetry["SlugTelemetryController & Perfetto Timeline Spans"]
```

## Architecture & Developer Guides

- **[Mental Model: Most of the Time, Nothing Is Running](docs/MENTAL_MODEL.md)** — How `slug_font` (CPU) and `flutter_slug` (GPU) split work, `autoRetained` 0-draw sleep vs. live offscreen vector passes, orthogonal objects (`SlugTextStyle`, `SlugDeformer`, `SlugGlyphMotionModifier`, `SlugCamera`), ecosystem diagrams, and execution sequence flows.
- **[Codelab: Plain GPU Text to 3D Stenciled Scenes & Pre-Warmed HUDs](docs/CODELAB_FLUTTER_SLUG.md)** — 4-stage Flutter progression, Web & DartPad `harfbuzz.wasm` resolution notes, and a boot-time pre-warmed `core_bus` in-game HUD blueprint.
- **[API Architecture, Standalone `slug_font` Recipes & UML Index](docs/API_ARCHITECTURE.md)** — Pure-Dart standalone recipes (offline atlas baking, 4-bit e-ink/ESP32 framebuffers, vector outlines, pure-Dart `GDEF` carets), subsystem UML class diagrams, source index tables, hardware invariants, and roadmap issues.

## Workspace Packages

| Package | Role | Key Dependencies |
| :--- | :--- | :--- |
| [packages/slug_font](packages/slug_font/README.md) | Pure-Dart HarfBuzz shaping, outline extraction, color emoji decoding, ligature hit-testing, and incremental Slug atlas packing | `harfbuzz_ffi`, `ffi`, `web`, `meta` (zero Flutter SDK) |
| [packages/flutter_slug](packages/flutter_slug/README.md) | GPU renderers, single-source GLSL shaders, 5 geometric deformers, per-cluster motion, `SlugText` / `SlugScene` widgets, and telemetry | `slug_font`, `flutter`, `flutter_gpu`, `flutter_gpu_shaders`, `vector_math`, `web` |
| [packages/slug_test_fonts](packages/slug_test_fonts/README.md) | Internal workspace-only pure-Dart package holding the single canonical copy of all 5 test/showcase `.ttf` fonts and verbatim license texts (`publish_to: none`) | None (zero Flutter SDK) |
| `apps/gallery_bench` | Four-tab interactive showcase studio and 600-frame Perfetto benchmark runner | `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, `material_ui` |
| `apps/maltese_reader` | Real-world 253-page *The Maltese Falcon* GPU book reader (1-up/2-up spreads, rapid `PageTurnQueue`, 6x zoom inspector, 600-frame sweep) | `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, `material_ui` |
| `examples/visor_hud` | Focused curved helmet-visor HUD and `core_bus` floating damage swarm (`0` mid-combat atlas uploads) | `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, `core_bus`, `material_ui` |
| `examples/card_hand` | Fanned 3D Balatro-style opaque card hand (`5..24` cards) showcasing 255-layer monotonic hardware stencil occlusion | `flutter`, `slug_font`, `flutter_slug`, `slug_test_fonts`, `vector_math`, `material_ui` |
| [examples/codelab_steps](examples/codelab_steps/README.md) | Standalone 4-step interactive multi-file codelab packaged for DartPad (`?url=`) and Flutter Web | `flutter`, `slug_font`, `flutter_slug`, `http`, `material_ui` |

## Quickstart

### 1. Load Fonts, Variable Axes, and Fallback Emoji Chains

Every public API uses strongly-typed value objects instead of string-keyed maps (`OpenTypeTag`, `SlugFontVariation`, `SlugFontFeatures`, and `SlugFontChain`).

```dart
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

Future<SlugFontChain> loadTypographyChain() async {
  final serifData = await rootBundle.load('assets/fonts/EBGaramond.ttf');
  final emojiData = await rootBundle.load(
    'assets/fonts/NotoColorEmoji-COLRv1-subset.ttf',
  );

  final serif = await SlugFontFace.loadFromBytes(
    serifData.buffer.asUint8List(),
    variations: const [SlugFontVariation.weight(500)],
  );
  final emoji = await SlugFontFace.loadFromBytes(
    emojiData.buffer.asUint8List(),
  );

  return SlugFontChain(primary: serif, fallbacks: [emoji]);
}
```

### 2. Render Deformed 3D Text with Kinetic Motion and Ligature Selection

`SlugText` renders flat or deformed text with orthogonal per-cluster motion, GPU-deformed selection highlights, fractional ligature hit-testing, and automatic retained caching (`SlugTuning.autoRetained`).

```dart
SlugText(
  'office waffle · a !== b => c 🔥🚀',
  engine: sharedEngine,
  deformer: const SlugDeformer.curvedPanel(
    radius: 340.0,
    arcRadians: 0.90,
    verticalCurvature: 0.14,
  ),
  motion: const SlugGlyphMotionModifier.cascade(
    progress: 0.85,
    stagger: 0.03,
    entryOffset: Offset(0, 18),
    startScale: 0.78,
  ),
  tuning: const SlugTuning(
    renderPolicy: .autoRetained,
    debugOverlay: .none,
  ),
  telemetry: telemetryController,
  selection: const TextRange(start: 2, end: 11),
  caretOffset: 2,
  onTapDown: (hit) {
    // Reports ligatureComponentIndex (0, 1, 2 inside "ffi") and UTF-16 offset.
  },
  style: SlugTextStyle(
    fontChain: fontChain,
    fontSize: 32.0,
    color: const Color(0xFFF8FAFC),
    features: const SlugFontFeatures(
      ligatures: .contextualAndStandard,
      numericFigure: .liningTabular,
      slashedZero: true,
    ),
  ),
);
```

### 3. Compose Multi-Layer Stenciled Page Turns with `SlugScene`

`SlugScene` composites ordered back-to-front `SlugLayer` stacks in a single hardware-stenciled pass. Opaque sheets stamp monotonic 8-bit stencil layer IDs (`255 -> 1`) from front to back (supporting up to 255 mutually occluding sheets) so occluded pixels skip fragment curve evaluation.

```dart
SlugScene(
  engine: sharedEngine,
  backgroundColor: const Color(0xFF1F1B17),
  layers: [
    SlugLayer(
      deformer: const SlugDeformer.flat(),
      layout: nextPageLayout,
      contentOffset: textOffset,
      sheetColor: const Color(0xFFFAF6EE),
      sheetRect: pageRect,
    ),
    SlugLayer(
      deformer: SlugDeformer.pageTurn(
        progress: 0.42,
        radius: 48.0,
        tiltDegrees: 12.0,
      ),
      layout: frontPageLayout,
      versoLayout: versoPageLayout,
      contentOffset: textOffset,
      sheetColor: const Color(0xFFFAF6EE),
      backSheetColor: const Color(0xFFF1E8DA),
      sheetRect: pageRect,
    ),
  ],
);
```

## Hardware Shader and GPU Invariants

Four hardware invariants keep rendering consistent across Vulkan, Metal, ANGLE/D3D11, and WebGL2:

1. `slug_text.frag` hoists `fwidth(v_emCoord)` to the top of `main()` above every branch and contains zero early `return` statements. This avoids SPIRV-Cross `do { ... break; } while (false);` wrappers that zero derivatives on ANGLE/D3D11.
2. Every uniform block member and `sampler2D` declared in a shader stage is referenced by that stage. This satisfies Flutter's Vulkan reflection checks.
3. Native `flutter_gpu` renderers use a bounded 4-slot `StorageMode.devicePrivate` color ring (never `GpuImageSurface`) and dispose transient `ui.Image` handles right after `Canvas.drawImageRect`. Retained surfaces render into dedicated widget-owned textures that never alias the ring.
4. Both backends pack two 4096-wide atlases. `u_curveTex` (`RGBA32F`) stores two consecutive texels per quadratic Bezier without row wrapping. `u_bandTex` (`RGBA8` UNorm) packs two little-endian `uint16` values per texel.

## Running the Sample Applications

Native desktop runners (`windows`, `macos`, and `linux`) enable Impeller and `flutter_gpu` directly in the embedder configuration, so both `flutter run` and standalone builds launch with GPU vector text rendering enabled out of the box. Web targets compile to WebAssembly with zero `PlatformView` elements and load `harfbuzz.wasm` plus raw GLSL shaders automatically.

### 253-Page Book Reader (`apps/maltese_reader`)

Paginates and renders Dashiell Hammett's full *The Maltese Falcon* (1930, US public domain; ~253 pages / 363,705 characters) through `SlugTextLayout.layout` (`SlugTextAlign.justify`, `firstLineIndent`, multi-size `SlugParagraphLayout.compose`), spine-anchored 2-up book spreads with gutter AO and procedural paper grain, `PageTurnQueue` rapid spring chaining, `SlugCamera` 1x/2.5x/6x live-vector zoom, `autoRetained` 0-draw idle sleep, and a 600-frame curl benchmark sweep.

```bash
cd apps/maltese_reader
flutter run -d windows --enable-impeller --enable-flutter-gpu
flutter run -d macos --enable-impeller --enable-flutter-gpu
flutter run -d linux --enable-impeller --enable-flutter-gpu
flutter run -d chrome --wasm
```

### Interactive Showcase Studio (`apps/gallery_bench`)

```bash
cd apps/gallery_bench
flutter run -d windows --enable-impeller --enable-flutter-gpu
flutter run -d macos --enable-impeller --enable-flutter-gpu
flutter run -d linux --enable-impeller --enable-flutter-gpu
flutter run -d chrome --wasm
```

### GitHub Pages & DartPad Deployment

The helper scripts [tool/build_pages.sh](tool/build_pages.sh) (Linux/macOS) and [tool/build_pages.ps1](tool/build_pages.ps1) (Windows) build all five WebAssembly targets plus the clean DartPad codelab archive into a single `build/pages/` tree:

- Root (`--base-href "/flutter_slug/"`): `apps/maltese_reader` -> `https://jtmcdole.github.io/flutter_slug/`
- Studio (`--base-href "/flutter_slug/studio/"`): `apps/gallery_bench` -> `https://jtmcdole.github.io/flutter_slug/studio/`
- Visor HUD (`--base-href "/flutter_slug/visor/"`): `examples/visor_hud` -> `https://jtmcdole.github.io/flutter_slug/visor/`
- Card Hand (`--base-href "/flutter_slug/cards/"`): `examples/card_hand` -> `https://jtmcdole.github.io/flutter_slug/cards/`
- 4-Step Codelab (`--base-href "/flutter_slug/codelab/"`): `examples/codelab_steps` -> `https://jtmcdole.github.io/flutter_slug/codelab/`
- DartPad Multi-File Archive (`codelab_steps.tar.gz`): `https://dartpad.dev/?url=https://jtmcdole.github.io/flutter_slug/codelab_steps.tar.gz&file=lib/main.dart` *(activates once `slug_font` and `flutter_slug` `0.1.1` publish to `pub.dev`)*

```bash
./tool/build_pages.sh          # Linux / macOS
.\tool\build_pages.ps1         # Windows PowerShell
```

## Verification and CI Commands

Run static analysis from the workspace root and execute tests from each package directory so native build hooks (`harfbuzz_ffi` and `flutter_gpu_shaders`) run:

```bash
dart analyze
(cd packages/slug_font && dart test && dart test -p chrome --compiler dart2wasm)
(cd packages/flutter_slug && flutter test --enable-impeller --enable-flutter-gpu)
(cd packages/flutter_slug && flutter test --platform chrome --wasm)
(cd apps/gallery_bench && flutter test && flutter test --enable-impeller --enable-flutter-gpu && flutter build web --wasm)
(cd apps/maltese_reader && flutter test && flutter test --enable-impeller --enable-flutter-gpu && flutter build web --wasm)
```

On Windows hosts, chain PowerShell commands with `;` instead of `&&`. Cross-GPU golden tests use `SlugGoldenComparator` (`maxChannelDelta <= 4`, `diffRatio <= 0.0015`) so Vulkan Lavapipe, ANGLE/D3D11, Metal, and Chrome WebGL2 pass without sub-pixel flakiness. See [docs/spec/01_public_api.md](docs/spec/01_public_api.md) and [docs/spec/02_golden_and_perf_gates.md](docs/spec/02_golden_and_perf_gates.md) for the full API contract and benchmark gates.
