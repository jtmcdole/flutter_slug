# Codelab: From Plain GPU Text to 3D Stenciled Scenes & Pre-Warmed HUDs

> **Developer Guides:** [Mental Model](MENTAL_MODEL.md) · **Codelab** (you are here) · [API Architecture & UML Reference](API_ARCHITECTURE.md)
>
> **Runnable Micro-Examples:** [examples/codelab_steps](../examples/codelab_steps/README.md) ([Open in DartPad](https://dartpad.dev/?url=https://jtmcdole.github.io/flutter_slug/codelab_steps.tar.gz&file=lib/main.dart) — activates once `0.1.1` publishes to `pub.dev`) · [examples/visor_hud](../examples/visor_hud/lib/main.dart) · [examples/card_hand](../examples/card_hand/lib/main.dart)

A Flutter developer starts with three types—[`SlugFontFace`](../packages/slug_font/lib/src/slug_font_face.dart), [`SlugTextStyle`](../packages/flutter_slug/lib/src/slug_text_style.dart), and [`SlugText`](../packages/flutter_slug/lib/src/slug_text.dart)—and graduates to per-cluster kinetic animation, 3D surface deformation, multi-layer hardware-stenciled scenes, and pre-warmed in-game HUDs by composing orthogonal objects rather than rewriting layout code.

---

## 1. Four-Stage Progression

### Stage 1: Plain Crisp GPU Text (`autoRetained` 0-Draw Caching)

Load raw `.ttf`/`.otf` bytes into [`SlugFontFace.loadFromBytes`](../packages/slug_font/lib/src/slug_font_face.dart), wrap primary + fallback faces in a [`SlugFontChain`](../packages/slug_font/lib/src/slug_font_chain.dart), create one shared [`SlugEngine`](../packages/flutter_slug/lib/src/slug_engine.dart) per screen or app, and render with [`SlugText`](../packages/flutter_slug/lib/src/slug_text.dart).

```dart
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

// Initialize once (for example in initState / app bootstrap) and dispose on teardown:
final serifBytes = (await rootBundle.load('assets/fonts/EBGaramond.ttf'))
    .buffer
    .asUint8List();
final emojiBytes = (await rootBundle.load('assets/fonts/NotoColorEmoji.ttf'))
    .buffer
    .asUint8List();

final serif = await SlugFontFace.loadFromBytes(serifBytes);
final emoji = await SlugFontFace.loadFromBytes(emojiBytes);
final chain = SlugFontChain(primary: serif, fallbacks: [emoji]);
final engine = await SlugEngine.create(); // Share 1 engine across sibling widgets

// Render in your widget tree:
SlugText(
  'office waffle 🔥',
  engine: engine, // Optional (lazy-creates one if omitted; sharing is best)
  style: SlugTextStyle(
    fontChain: chain, // Or `font: serif` for a single face
    fontSize: 28,
    color: const Color(0xFFF8FAFC),
    features: const SlugFontFeatures(
      ligatures: .contextualAndStandard,
      numericFigure: .liningTabular,
    ),
  ),
);
```

Under the default [`SlugTuning.autoRetained`](../packages/flutter_slug/lib/src/tuning.dart):
- **Frame 1** incrementally bakes unseen glyphs into VRAM via [`SlugAtlasDelta`](../packages/slug_font/lib/src/slug_atlas_types.dart), evaluates quadratic Bezier curves on the GPU into a ring-isolated texture, and blits the result to `Canvas`.
- **Frame 2+** blits that retained snapshot with **`0` GPU Slug draw calls (`~0.01 ms`)** until text, style, size, DPR, ancestor scale, or `atlasEpoch` changes.

---

### Stage 2: Per-Cluster Kinetic Animation (Zero Mesh Rebuilds)

Drive [`SlugGlyphMotionModifier.cascade`](../packages/flutter_slug/lib/src/glyph_motion.dart) from any Flutter `AnimationController` (`0.0..1.0`). Layout and GPU vertex buffers stay 100% cached (`meshBuildMs == 0.0`); only a compact `1024`-wide `RGBA32F` per-cluster lookup row (`u_motionTex`) uploads each frame.

```dart
SlugText(
  'office waffle 🔥',
  engine: engine,
  motion: SlugGlyphMotionModifier.cascade(
    progress: controller.value,
    stagger: 0.05,
    entryOffset: const Offset(0, 16),
    startScale: 0.85,
  ),
  style: SlugTextStyle(
    fontChain: chain,
    fontSize: 28,
    color: const Color(0xFFF8FAFC),
  ),
);
```

For custom per-character choreography (damage pops, karaoke highlights, hover waves), pass [`SlugGlyphMotionModifier.clusters`](../packages/flutter_slug/lib/src/glyph_motion.dart) with a `List<SlugClusterTransform>` specifying local `translation`, `scale`, `rotationRadians`, `opacity`, and optional `tintOverride`.

---

### Stage 3: 3D Surface Deformation + Deformed Ligature Selection & Hit-Testing

Compose any geometric [`SlugDeformer`](../packages/flutter_slug/lib/src/deformer.dart) orthogonally alongside `motion:`, `selection`, `caretOffset`, and `onTapDown`.

```dart
SlugText(
  'office waffle · a !== b => c 🔥',
  engine: engine,
  deformer: SlugDeformer.wave(
    amplitude: 10.0,
    wavelength: 220.0,
    phase: controller.value * 6.28318,
  ),
  motion: SlugGlyphMotionModifier.cascade(progress: revealProgress),
  selection: activeSelection,
  caretOffset: activeCaret,
  onTapDown: (hit) {
    // Inverse-mapped from the deformed 3D wave back into paragraph coordinates.
    // Tapping 1/3 or 2/3 into "ffi" or "!==" reports exact sub-ligature slots!
    setState(() {
      activeCaret = hit.caret.utf16Offset;
      activeSelection = null;
    });
  },
  style: SlugTextStyle(
    fontChain: chain,
    fontSize: 28,
    color: const Color(0xFFF8FAFC),
  ),
);
```

What happens automatically under the hood:
1. `SlugText` upgrades glyph quads from `LOD0` (`1x1` quad) to `LOD1` (`4x1` strip for `cylinderFold`/`curvedPanel`, `4x2` grid for `wave`) and wakes from retained caching while deformed or animating.
2. `decor_quad.vert` + `decor_quad.frag` draw fractional ligature selection boxes and caret bars through the exact same [`surface_math.glsl`](../packages/flutter_slug/shaders/surface_math.glsl) curve right behind glyph ink.
3. [`SlugSurfaceHitMapper.unprojectToLayout`](../packages/flutter_slug/lib/src/slug_surface_hit.dart) inverts pointer taps back to layout space (exact 3x3 homography for `planar3D`, damped Newton-Raphson with analytic Jacobians for curved/wave surfaces) before querying OpenType `GDEF` ligature carets.

---

### Stage 4: Multi-Layer Hardware-Stenciled 3D Scenes & 6x Live Vector Camera

When overlapping deformed surfaces need hardware occlusion—such as 2-up book page turns, fanned 3D card hands, or curved cockpit HUDs—promote to [`SlugScene`](../packages/flutter_slug/lib/src/slug_scene.dart) + ordered back-to-front [`SlugLayer`](../packages/flutter_slug/lib/src/slug_layer.dart) stacks paired with a shader-level [`SlugCamera`](../packages/flutter_slug/lib/src/slug_camera.dart).

```dart
SlugScene(
  engine: engine,
  camera: SlugCamera(
    zoom: zoomLevel, // e.g. 1.0x -> 6.0x live vector zoom with 0 relayout!
    center: focusPoint,
  ),
  layers: [
    SlugLayer(
      deformer: const SlugDeformer.flat(),
      layout: underneathPageLayout,
      sheetColor: const Color(0xFFFAF6EE),
      sheetRect: pageRect,
      contentOffset: textOffset,
      meshCacheKey: 'page_2',
    ),
    SlugLayer(
      deformer: SlugDeformer.pageTurn(
        progress: curlT,
        radius: 48.0,
        tiltDegrees: 12.0,
      ),
      layout: turningFrontLayout,
      versoLayout: turningBackLayout,
      sheetColor: const Color(0xFFFAF6EE),
      backSheetColor: const Color(0xFFF3ECE0),
      sheetRect: pageRect,
      contentOffset: textOffset,
      meshCacheKey: 'page_1_front',
      versoMeshCacheKey: 'page_1_verso',
    ),
  ],
);
```

- **Up to 255 Mutually Occluding Opaque Sheets:** [`SlugRenderPlan`](../packages/flutter_slug/lib/src/slug_render_plan.dart) encodes opaque sheets front-to-back, stamping **monotonic 8-bit hardware stencil layer IDs (`255 -> 1`)** (`SlugRenderPlan.maxOpaqueStencilLayers = 255`). Lower layers skip `slug_text.frag`'s 16-band Bezier curve loops wherever a higher opaque sheet covers them—scaling cleanly from book spreads to deep fanned 3D card decks at zero extra VRAM.
- **Zero-Relayout 6x Zoom:** `SlugCamera` transforms vertices and analytic screen-space Jacobians directly inside [`surface_math.glsl`](../packages/flutter_slug/shaders/surface_math.glsl), keeping every glyph contour razor-sharp at `6x` magnification without re-shaping text or rebuilding GPU meshes.

---

## 2. Web & DartPad Deployment Notes

On Web (`flutter build web --wasm`), `flutter_slug` renders through a single reusable WebGL2 `OffscreenCanvas` exported synchronously via `transferToImageBitmap()` and `ui_web.createImageFromImageBitmap()`—with **zero HTML `PlatformView` overlays**. All 9 GLSL shaders are bundled as Web assets (`platforms: [web]`) and mirrored in compile-time Dart strings ([`slug_web_shader_fallback.dart`](../packages/flutter_slug/lib/src/slug_web_shader_fallback.dart)) so WebGL2 initializes immediately without waiting on async shader fetches.

### How `harfbuzz.wasm` Resolves on Web

`slug_font` loads its single canonical `harfbuzz.wasm` runtime lazily on the first [`SlugFontFace.loadFromBytes`](../packages/slug_font/lib/src/slug_font_face.dart) call and caches the instantiated Wasm runtime singleton for all subsequent faces. Candidate URLs are built by `resolveWebWasmCandidateUrls` in [`harfbuzz_common.dart`](../packages/slug_font/lib/src/harfbuzz_common.dart) in strict priority order:

1. **Per-call `wasmUri` override:** `SlugFontFace.loadFromBytes(bytes, wasmUri: uri)` (ignored on native IO).
2. **Global startup override:** `SlugFontFace.defaultWebWasmUri` (configure once in `main()` before the first `loadFromBytes`; ignored on native IO).
3. **Local-first bundled assets:** Local test-runner paths and relative package / Flutter Web asset paths (`packages/slug_font/src/wasm/harfbuzz.wasm`, `assets/packages/slug_font/src/wasm/harfbuzz.wasm`, etc.). Standard `flutter build web --wasm` deployments load their own local bundled `harfbuzz.wasm` with zero external CDN requests.
4. **Automatic DartPad / sandbox CDN fallback:** If no explicit override or local asset can be fetched (for example inside `dartpad.dev`'s sandboxed `about:srcdoc` / `origin == 'null'` iframe), `resolveWebWasmCandidateUrls` automatically appends a last-resort CORS-enabled jsDelivr URL:
   ```text
   https://cdn.jsdelivr.net/gh/jtmcdole/flutter_slug@main/packages/slug_font/lib/src/wasm/harfbuzz.wasm
   ```

> [!TIP]
> **Running Live Examples on `dartpad.dev`:** The custom `wasmUri`, `SlugFontFace.defaultWebWasmUri`, and automatic jsDelivr fallback (landed in [PR #15](https://github.com/jtmcdole/flutter_slug/pull/15)) become available directly on `dartpad.dev` once `slug_font` `0.1.1` and `flutter_slug` `0.1.1` publish to `pub.dev`. Launch the multi-file 4-step codelab (`examples/codelab_steps/`) via DartPad's `?url=` archive loader at `https://dartpad.dev/?url=https://jtmcdole.github.io/flutter_slug/codelab_steps.tar.gz&file=lib/main.dart` (generated alongside the Web Wasm demos by `tool/build_pages.{ps1,sh}`). Because DartPad does not package local `rootBundle` font assets, `examples/codelab_steps/lib/font_loader.dart` fetches `.ttf` bytes over HTTPS using `package:http`:

```dart
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:slug_font/slug_font.dart';
import 'package:web/web.dart' as web;

Future<Uint8List> fetchFontBytes(String url) async {
  final response = await web.window.fetch(url.toJS).toDart;
  if (!response.ok) {
    throw StateError('Failed to fetch font ($url): HTTP ${response.status}');
  }
  final buffer = await response.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

Future<SlugFontFace> loadDartPadFont() async {
  // Optional: pin a self-hosted or version-tagged harfbuzz.wasm URL at startup.
  // Omit this line to use local bundled assets first and fall back automatically
  // to jsDelivr inside sandboxed DartPad iframes.
  SlugFontFace.defaultWebWasmUri = Uri.parse(
    'https://cdn.jsdelivr.net/gh/jtmcdole/flutter_slug@main/'
    'packages/slug_font/lib/src/wasm/harfbuzz.wasm',
  );

  final ttfBytes = await fetchFontBytes(
    'https://cdn.jsdelivr.net/gh/jtmcdole/flutter_slug@main/'
    'packages/slug_test_fonts/lib/fonts/EBGaramond.ttf',
  );
  return SlugFontFace.loadFromBytes(ttfBytes);
}
```

---

## 3. Dynamic In-Game HUD Blueprint (`core_bus` + Boot-Time Pre-Warming)

Game HUDs are a natural fit for Lengyel Slug: curved helmet visors ([`SlugDeformer.curvedPanel`](../packages/flutter_slug/lib/src/deformer.dart)), diegetic 3D tactical readouts ([`SlugDeformer.planar3D`](../packages/flutter_slug/lib/src/deformer.dart)), wave objective banners ([`SlugDeformer.wave`](../packages/flutter_slug/lib/src/deformer.dart)), and bursts of floating combat numbers (`"-420 CRIT 🔥"`) that scale under recoil without bitmap blur or SDF corner rounding.

### 3.1 Four Engineering Pillars

1. **Boot-Time Glyph Pre-Warming:** During level load, shape a single warmup layout covering all expected HUD digits, punctuation, ASCII letters, and combat emojis and call [`engine.ensureLayoutBaked(warmup)`](../packages/flutter_slug/lib/src/slug_engine.dart). Mid-combat spawns then trigger **zero HarfBuzz outline extraction and zero VRAM atlas uploads**.
2. **Two-Tier Batching Strategy:**
   - Keep `4–8` curved or 3D visor panels as individual `SlugLayer`s with stable `meshCacheKey`s. Enable `SlugNumericFigure.liningTabular` + `slashedZero: true` so rapidly ticking counters never jitter horizontally.
   - Merge simultaneous floating damage callouts via [`SlugParagraphLayout.compose`](../packages/slug_font/lib/src/slug_text_layout.dart) into **one** `SlugLayer` animated in a single draw call through [`SlugGlyphMotionModifier.clusters`](../packages/flutter_slug/lib/src/glyph_motion.dart).
3. **Ticker-Decoupled Event Ingestion (`core_bus`):**
   - Use `Event<T>.broadcast` + `addListener` for high-frequency ephemeral combat spawns (synchronous callbacks avoid `StreamController` microtask churn and avoid calling `setState` per hit).
   - Use `Event<T>.replay` (single latest value, or `.replays(limit: N)` for history) for stateful HUD chrome (ammo, shields, objectives) so late-mounting visor layers hydrate immediately.
   - Rebuild the composed callout swarm only on frames when a callout spawns or expires, and advance per-cluster motion transforms once per vsync `Ticker`.
   - Optionally feed [`SlugTelemetryController`](../packages/flutter_slug/lib/src/telemetry.dart) samples back onto `core_bus` for closed-loop quality throttling if frame latency rises.
4. **Explicit `SlugTuning`:** Raise `maxCachedMeshes` (for example `64`) for dynamic HUD pools, and choose `.alwaysLiveVector` for continuously moving curved visors or `.autoRetained` when static panels settle.

```mermaid
sequenceDiagram
  participant Sim as "Game Simulation / ECS / Flame"
  participant Bus as "core_bus (EventBus)"
  participant Dir as "HudSlugDirector (Pool & Batcher)"
  participant Font as "slug_font (SlugParagraphLayout)"
  participant Eng as "flutter_slug (SlugEngine)"

  Note over Dir,Eng: Level boot: engine.ensureLayoutBaked(warmupLayout) pre-warms VRAM
  Sim->>Bus: combatDamageEvent.post(bus, DamageDealt(-420, isCrit: true))
  Bus->>Dir: addListener synchronous callback (0 Stream microtasks)
  Dir->>Font: SlugTextLayout.layout("-420 CRIT 🔥") once on spawn
  Font-->>Dir: Cached SlugParagraphLayout + cluster count
  Note over Dir: Vsync Ticker tick (60 / 120 FPS)
  Dir->>Dir: Update SlugClusterTransform[] (rise, pop scale, alpha fade)
  Dir->>Eng: renderLayers([curvedVisor, composedCalloutSwarm])
  Eng-->>Sim: Single hardware-stenciled ui.Image -> Canvas.drawImageRect + dispose()
```

### 3.2 Complete `HudSlugDirector` Blueprint

```dart
import 'package:core_bus/core_bus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

final class DamageDealt {
  const DamageDealt({
    required this.amount,
    required this.screenOrigin,
    this.isCrit = false,
  });
  final int amount;
  final Offset screenOrigin;
  final bool isCrit;
}

final class VisorTelemetry {
  const VisorTelemetry({required this.ammo, required this.shieldPct});
  final int ammo;
  final int shieldPct;
}

const combatDamageEvent = Event<DamageDealt>.broadcast(name: 'hud.damage');
const visorStateEvent = Event<VisorTelemetry>.replay(name: 'hud.visor');

final class _ActiveCallout {
  _ActiveCallout({
    required this.layout,
    required this.origin,
    required this.isCrit,
    required this.spawnTime,
  });
  final SlugParagraphLayout layout;
  final Offset origin;
  final bool isCrit;
  final Duration spawnTime;
}

final class HudSlugDirector extends ChangeNotifier {
  HudSlugDirector({
    required this.bus,
    required this.engine,
    required this.hudChain,
  }) {
    combatDamageEvent.addListener(bus, _onDamage);
    visorStateEvent.addListener(bus, _onVisorState);
  }

  final EventBus bus;
  final SlugEngine engine;
  final SlugFontChain hudChain;

  final List<_ActiveCallout> _callouts = [];
  SlugParagraphLayout? _composedSwarm;
  int _swarmGeneration = 0;
  bool _swarmStructureDirty = false;
  SlugParagraphLayout? _visorLayout;
  int _visorGeneration = 0;
  Duration _now = Duration.zero;

  /// Call once during level load so mid-combat spawns trigger zero HarfBuzz
  /// outline extractions and zero VRAM atlas uploads.
  void prewarm() {
    const warmupAlphabet =
        '0123456789+-x%|.:! '
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
        '🔥⚡🛡️';
    final warmup = SlugTextLayout.layout(
      text: warmupAlphabet,
      fontChain: hudChain,
      fontSize: 24.0,
      options: const SlugShapingOptions(
        features: SlugFontFeatures(
          numericFigure: .liningTabular,
          slashedZero: true,
        ),
      ),
    );
    engine.ensureLayoutBaked(warmup);
  }

  void _onDamage(DamageDealt event) {
    final label = event.isCrit ? '-${event.amount} CRIT 🔥' : '-${event.amount}';
    final layout = SlugTextLayout.layout(
      text: label,
      fontChain: hudChain,
      fontSize: event.isCrit ? 28.0 : 20.0,
      options: const SlugShapingOptions(
        features: SlugFontFeatures(numericFigure: .liningTabular),
      ),
    );
    engine.ensureLayoutBaked(layout);
    _callouts.add(
      _ActiveCallout(
        layout: layout,
        origin: event.screenOrigin,
        isCrit: event.isCrit,
        spawnTime: _now,
      ),
    );
    _swarmStructureDirty = true;
  }

  void _onVisorState(VisorTelemetry state) {
    _visorLayout = SlugTextLayout.layout(
      text:
          'AMMO ${state.ammo.toString().padLeft(3, '0')}  |  SHIELD ${state.shieldPct}%',
      fontChain: hudChain,
      fontSize: 18.0,
      options: const SlugShapingOptions(
        features: SlugFontFeatures(
          numericFigure: .liningTabular,
          slashedZero: true,
        ),
      ),
    );
    engine.ensureLayoutBaked(_visorLayout!);
    _visorGeneration++;
  }

  void tick(Duration elapsed) {
    _now = elapsed;
    const ttlUs = 900000;
    final before = _callouts.length;
    _callouts.removeWhere(
      (c) => (elapsed - c.spawnTime).inMicroseconds >= ttlUs,
    );
    if (_callouts.length != before) {
      _swarmStructureDirty = true;
    }
    if (_swarmStructureDirty) {
      _composedSwarm = _callouts.isEmpty
          ? null
          : SlugParagraphLayout.compose([
              for (final c in _callouts)
                SlugLayoutBlock(
                  layout: c.layout,
                  offsetX: c.origin.dx,
                  offsetY: c.origin.dy,
                ),
            ]);
      _swarmGeneration++;
      _swarmStructureDirty = false;
    }
    notifyListeners();
  }

  List<SlugLayer> buildLayers(Rect visorRect) {
    final transforms = <SlugClusterTransform>[];
    for (final c in _callouts) {
      final t = ((_now - c.spawnTime).inMicroseconds / 900000.0).clamp(0.0, 1.0);
      final clusterTransform = SlugClusterTransform(
        translation: Offset(0, -48.0 * t),
        scale: c.isCrit ? (1.35 - 0.35 * t) : 1.0,
        opacity: (1.0 - t * t).clamp(0.0, 1.0),
        tintOverride: c.isCrit ? const Color(0xFFFBBF24) : null,
      );
      for (var i = 0; i < c.layout.clusters.length; i++) {
        transforms.add(clusterTransform);
      }
    }
    return [
      if (_visorLayout case final visor?)
        SlugLayer(
          deformer: const SlugDeformer.curvedPanel(
            radius: 520.0,
            arcRadians: 0.45,
          ),
          layout: visor,
          inkColor: const Color(0xFF38BDF8),
          sheetRect: visorRect,
          contentOffset: visorRect.topLeft + const Offset(16, 12),
          meshCacheKey: ('visor', _visorGeneration),
        ),
      if (_composedSwarm case final swarm?)
        SlugLayer(
          deformer: const SlugDeformer.flat(),
          layout: swarm,
          inkColor: const Color(0xFFF8FAFC),
          motion: SlugGlyphMotionModifier.clusters(transforms),
          meshCacheKey: ('swarm', _swarmGeneration),
        ),
    ];
  }

  @override
  void dispose() {
    combatDamageEvent.removeListener(bus, _onDamage);
    visorStateEvent.removeListener(bus, _onVisorState);
    super.dispose();
  }
}
```

> [!NOTE]
> **Scaling Ceiling:** Pre-warming via `engine.ensureLayoutBaked` eliminates atlas baking and VRAM curve/band uploads, while `SlugParagraphLayout.compose` rebuilds the swarm vertex buffer only on frames where a callout spawns or expires (`< 0.5 ms` for `5–30` concurrent FPS callouts). For interleaving game sprites *between* HUD layers or sharing an external 3D depth buffer, see the [Architectural Trade-Offs and Roadmap](API_ARCHITECTURE.md#5-architectural-trade-offs-and-roadmap).
