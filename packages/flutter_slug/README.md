# flutter_slug

`flutter_slug` is the Flutter GPU rendering and widget layer of the `flutter_slug` workspace. It evaluates Lengyel Slug quadratic Bezier curves directly on the GPU through `flutter_gpu` (Impeller) on native platforms and a zero-PlatformView WebGL2 `OffscreenCanvas` on Web.

## Rendering Architecture

```mermaid
flowchart TD
  Widget["SlugText / SlugScene"] --> Policy{"SlugRenderPolicy"}
  Policy -- "Retained Hit (0 GPU draws)" --> Blit["Canvas.drawImageRect (Ring-Isolated Snapshot)"]
  Policy -- "Live Vector Frame" --> Engine["SlugEngine.renderFrame / renderLayers"]
  Engine --> Plan["SlugRenderPlan (Front-to-Back Stencil Ordering)"]
  Plan --> Native["Impeller flutter_gpu (4-Slot Color Ring + Stencil)"]
  Plan --> Web["WebGL2 OffscreenCanvas (transferToImageBitmap)"]
  Native --> Dispose["Draw & Immediately Dispose Transient ui.Image"]
  Web --> Dispose
```

## Core APIs

- `SlugEngine`: Owns shader pipelines, 4096-wide `RGBA32F`/`RGBA8` atlases with incremental `uploadAtlasDelta`, and `COLRv1` gradient plus `sbix`/`CBDT` sprite tables. It also manages per-cluster motion textures, a 4-slot native color ring, one depth-stencil buffer, and a 24-entry LRU mesh cache.
- `SlugDeformer`: Sealed family of closed-form GPU surfaces with analytical screen-space Jacobians. Variants include `flat` and `planar3D` (`LOD0` `1x1`), `cylinderFold` presets and `curvedPanel` (`LOD1` `4x1`), and `wave` (`LOD1` `4x2`).
- `SlugGlyphMotionModifier`: Orthogonal per-cluster transforms (`SlugGlyphMotionModifier.none()`, `.clusters(...)`, `.cascade(...)`) applied in the vertex shader before surface deformation with zero mesh rebuilds during 60 to 120 FPS animation.
- `SlugText` and `SlugScene`: Declarative Flutter widgets with ring-isolated retained surface caching (`autoRetained`, `alwaysLiveVector`, `aggressiveCache`), GPU-deformed selection highlights and carets, and deformer-aware ligature hit-testing (`SlugSurfaceHitMapper`).
- `SlugTelemetryController` and `SlugDebugOverlayMode`: Fixed-capacity ring buffer computing `p50`/`p95`/`p99` latencies for `cpuEncodeMs`, `gpuTimeMs`, and `meshBuildMs`. Pairs with Perfetto `Timeline` spans (`SlugTimelineSpans`) and four live overlays (`.wireframe`, `.bandHeatmap`, `.overdraw`, `.cacheStatus`).

## Quickstart

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

final class SampleSlugView extends StatefulWidget {
  const SampleSlugView({required this.fontChain, super.key});

  final SlugFontChain fontChain;

  @override
  State<SampleSlugView> createState() => _SampleSlugViewState();
}

final class _SampleSlugViewState extends State<SampleSlugView> {
  final SlugTelemetryController _telemetry = SlugTelemetryController()
    ..startCapture();
  SlugEngine? _engine;
  TextRange? _selection = const TextRange(start: 2, end: 11);
  int _caret = 2;

  @override
  void initState() {
    super.initState();
    SlugEngine.create(tuning: SlugTuning.autoRetained).then((created) {
      if (!mounted) {
        created.dispose();
        return;
      }
      setState(() => _engine = created);
    });
  }

  @override
  void dispose() {
    _telemetry.dispose();
    _engine?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    if (engine == null) return const SizedBox.shrink();

    return SlugText(
      'office waffle 🔥🚀',
      engine: engine,
      deformer: const SlugDeformer.wave(amplitude: 10.0, wavelength: 220.0),
      motion: const SlugGlyphMotionModifier.cascade(progress: 0.90),
      tuning: const SlugTuning(
        renderPolicy: .autoRetained,
        debugOverlay: .none,
      ),
      telemetry: _telemetry,
      selection: _selection,
      caretOffset: _caret,
      onTapDown: (hit) {
        setState(() {
          _caret = hit.caret.utf16Offset;
          _selection = null;
        });
      },
      style: SlugTextStyle(
        fontChain: widget.fontChain,
        fontSize: 34.0,
        color: const Color(0xFFF8FAFC),
      ),
    );
  }
}
```

## Platform Build Notes

### Native (`android`, `ios`, `linux`, `macos`, `windows`)

`hook/build.dart` compiles all GLSL 460 shaders into `build/shaderbundles/flutter_slug.shaderbundle` through `flutter_gpu_shaders` whenever `input.config.buildCodeAssets` is true. Launch native apps and tests with Impeller and Flutter GPU enabled:

```bash
flutter run --enable-impeller --enable-flutter-gpu
flutter test --enable-impeller --enable-flutter-gpu
```

### Web (`--wasm` / Skwasm)

`pubspec.yaml` uses `platforms:` asset partitioning so Web builds ship raw GLSL shaders and `harfbuzz.wasm` instead of native `.shaderbundle` artifacts. `hook/build.dart` exits immediately when `input.config.buildCodeAssets` is false, so `impellerc` never runs on Web builds. Frames render on a single reusable WebGL2 `OffscreenCanvas` (`stencil: true`, `premultipliedAlpha: true`) and export via `transferToImageBitmap()` and `ui_web.createImageFromImageBitmap()`.

```bash
flutter build web --wasm
flutter test --platform chrome --wasm
```

## Golden Testing and Diagnostics

Run native Impeller goldens, memory soak tests, and 1080p latency gates from `packages/flutter_slug`:

```bash
flutter test --enable-impeller --enable-flutter-gpu
```

On Linux CI without a hardware GPU, set `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json` and run under `xvfb-run -a`. Switch `SlugTuning.debugOverlay` at runtime to inspect quad edges (`.wireframe`), curve loop counts (`.bandHeatmap`), additive touch counts (`.overdraw`), or live-vector versus retained-cache regions (`.cacheStatus`).

## Developer Guides

- [Mental Model: Most of the Time, Nothing Is Running](https://github.com/jtmcdole/flutter_slug/blob/main/docs/MENTAL_MODEL.md)
- [Codelab: Plain GPU Text to 3D Stenciled Scenes & Pre-Warmed HUDs](https://github.com/jtmcdole/flutter_slug/blob/main/docs/CODELAB_FLUTTER_SLUG.md)
- [API Architecture, Standalone `slug_font` Recipes & UML Index](https://github.com/jtmcdole/flutter_slug/blob/main/docs/API_ARCHITECTURE.md)
