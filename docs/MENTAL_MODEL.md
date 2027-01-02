# Mental Model: Most of the Time, Nothing Is Running

> **Developer Guides:** **Mental Model** (you are here) · [Codelab: Plain Text to 3D Scenes & HUDs](CODELAB_FLUTTER_SLUG.md) · [API Architecture & UML Reference](API_ARCHITECTURE.md)

[`slug_font`](../packages/slug_font/lib/slug_font.dart) (`13` exported modules, `49` public types) and [`flutter_slug`](../packages/flutter_slug/lib/flutter_slug.dart) (`12` exported modules, `30` public types) look substantial on paper, yet almost every type exists to enforce **one architectural rule**: separate rare CPU compilation from frequent GPU rendering so that most of the engine stays asleep on any given frame.

---

## 1. The Core Mental Model

Before diving into classes or shaders, here is what is—and is *not*—running on any given frame:

> [!IMPORTANT]
> **Most of the time, neither HarfBuzz nor Slug's GPU Bezier shader is running:**
> - **Reading settled static text on screen?** Under the default [`SlugTuning.autoRetained`](../packages/flutter_slug/lib/src/tuning.dart), Frame 1 renders crisp GPU vectors into a ring-isolated texture and **Frame 2+ blits that cached `ui.Image` with `0` GPU Slug draw calls (`~0.01 ms`)**.
> - **Zooming `6x`, panning, waving, tilting a 3D card, or curling a book page?** HarfBuzz is asleep, atlas packing is asleep, and vertex mesh building is asleep (`meshBuildMs == 0`). Only a `176`-byte `VertUniforms` block (plus a `64`-byte fragment uniform block) updates per draw while the vertex shader bends the cached mesh.
> - **Animating individual letters (fade-in cascade, bounce, pop, tint)?** HarfBuzz is still asleep and the cached GPU glyph mesh is untouched. Only a compact `1024`-wide `RGBA32F` row (`u_motionTex`, 2 texels per cluster) uploads each frame.
> - **Changing the text string or typography style?** `slug_font` re-shapes the text, and [`SlugAtlasAccumulator`](../packages/slug_font/lib/src/slug_atlas_baker.dart) extracts and uploads *only* glyphs the engine has never seen before via partial-row [`SlugAtlasDelta`](../packages/slug_font/lib/src/slug_atlas_types.dart) updates. Every previously seen character is already resident in VRAM.

### What Wakes Up on Each Kind of Change

| Change on Frame `N` | `slug_font` (HarfBuzz) | Atlas Bake / VRAM Upload | GPU Mesh Build | Per-Frame GPU Work |
| :--- | :--- | :--- | :--- | :--- |
| **Idle flat text (`autoRetained`, Frame 2+)** | Asleep | None | None | `0` Slug draws (`Canvas.drawImageRect` blit of isolated snapshot) |
| **Camera zoom/pan or deformer animation (same `SlugMeshLod`)** | Asleep | None | None (24-slot LRU hit) | `176`-byte `VertUniforms` + live vector render pass |
| **Per-cluster kinetic animation (`cascade` / `clusters`)** | Asleep | None | None (24-slot LRU hit) | Dirty `u_motionTex` row + `176`-byte `VertUniforms` + live pass |
| **New text with already-seen characters** | Re-shapes text | None (`SlugAtlasDelta.empty`) | Rebuilds mesh for changed block | Uploads mesh once, then caches in LRU |
| **New text containing unseen glyphs or variable weight** | Re-shapes text | Extracts unseen glyphs -> partial-row `SlugAtlasDelta` | Rebuilds mesh for changed block | Partial `copyBufferToTexture` / `texSubImage2D` + live pass |

---

## 2. Why Four Separate Orthogonal Objects?

Instead of one monolithic text configuration object, `flutter_slug` splits styling, surface geometry, per-cluster motion, and camera control into four immutable value objects so Dart and GPU caches can invalidate at the narrowest possible boundary:

| Object | Package / Source | Responsibility | What Invalidates When It Changes |
| :--- | :--- | :--- | :--- |
| **`SlugTextStyle`** | [`slug_text_style.dart`](../packages/flutter_slug/lib/src/slug_text_style.dart) | Font chain, `fontSize`, color, OpenType `variations` & `features`, `lineHeight`, `letterSpacing`, `textAlign`, `firstLineIndent` | Re-shapes via `slug_font` and bakes any unseen glyphs (ink color changes skip shaping). |
| **`SlugDeformer`** | [`deformer.dart`](../packages/flutter_slug/lib/src/deformer.dart) | Closed-form 3D surface geometry (`flat`, `planar3D`, `cylinderFold` / `pageTurn` / `stickerPeel` / `scrollUnroll`, `curvedPanel`, `wave`) and analytic screen-space Jacobians | Leaves `slug_font` asleep; updates `VertUniforms` (`176` bytes). Only switches mesh subdivision if `SlugMeshLod` changes (`1x1` vs. `4x1` vs. `4x2`). |
| **`SlugGlyphMotionModifier`** | [`glyph_motion.dart`](../packages/flutter_slug/lib/src/glyph_motion.dart) | Per-cluster translation, scale, rotation, opacity, and tint override (`.none()`, `.cascade(...)`, `.clusters(...)`) applied *before* surface deformation | Leaves `slug_font` and cached GPU meshes asleep; packs only `u_motionTex` (`1024`-wide `RGBA32F`). |
| **`SlugCamera`** | [`slug_camera.dart`](../packages/flutter_slug/lib/src/slug_camera.dart) | Live-vector magnification (`zoom`) and focus point (`center`) evaluated directly in [`surface_math.glsl`](../packages/flutter_slug/shaders/surface_math.glsl) | Leaves `slug_font` and cached GPU meshes asleep; updates `u_camera` inside `VertUniforms` so `6x` zoom renders crisp vectors with zero relayout. |

Because these four concerns do not tangle, you can animate a `SlugDeformer.wave` at 120 FPS, cascade individual letters with `SlugGlyphMotionModifier.cascade`, and zoom in `6x` with `SlugCamera` simultaneously—all without waking HarfBuzz or rebuilding a single vertex buffer.

---

## 3. Ecosystem Overview: Two Gravitational Hubs

The architecture divides cleanly into two hubs: **`slug_font`** (pure Dart CPU compiler with zero Flutter dependency) and **`flutter_slug`** (Flutter GPU runtime over Impeller `flutter_gpu` and WebGL2 `OffscreenCanvas`).

### 3.1 Connected Dataflow Graph

```mermaid
graph LR
  SF(("slug_font (Pure Dart CPU)"))
  FS(("flutter_slug (Flutter GPU)"))

  %% slug_font spokes
  SF --- Face["SlugFontFace (HarfBuzz FFI / Wasm)"]
  SF --- OT["OpenType Controls (Variations & Features)"]
  SF --- Chain["SlugFontChain (Multi-Font Fallback)"]
  SF --- Layout["SlugParagraphLayout (Wrap, Carets, Compose)"]
  SF --- Emoji["SlugColorGlyph (COLRv0, COLRv1, PNG)"]
  SF --- Baker["SlugAtlasBaker & Accumulator"]
  SF --- Cpu["SlugCpuEvaluator (Reference Rasterizer)"]

  %% Connections inside slug_font
  OT --> Face
  Face --> Chain
  Chain --> Layout
  Face --> Emoji
  Face --> Baker
  Emoji --> Baker
  Baker --> Cpu

  %% Bridge connections across packages
  Chain ==> Style["SlugTextStyle"]
  Layout ==> Layer["SlugLayer"]
  Layout ==> TextW["SlugText"]
  Baker ==>|"SlugAtlasDelta (dirty rows)"| Engine["SlugEngine"]
  Emoji ==>|"u_paintTex & SpriteAtlas"| Engine

  %% flutter_slug spokes
  FS --- TextW
  FS --- SceneW["SlugScene"]
  FS --- Layer
  FS --- Engine
  FS --- Deformer["SlugDeformer (5 Closed-Form 3D Surfaces)"]
  FS --- Motion["SlugGlyphMotionModifier (Per-Cluster GPU Table)"]
  FS --- Camera["SlugCamera (Shader Zoom & Pan)"]
  FS --- Hit["SlugSurfaceHitMapper (Inverse Unprojection)"]
  FS --- Tune["SlugTuning (autoRetained & Debug Overlays)"]
  FS --- Tel["SlugTelemetryController & TimelineSpans"]

  %% Connections inside flutter_slug
  Style --> TextW
  Deformer --> TextW
  Deformer --> Layer
  Motion --> TextW
  Motion --> Layer
  Layer --> SceneW
  Camera --> SceneW
  Camera --> Hit
  Deformer --> Hit
  Hit --> TextW
  TextW --> Engine
  SceneW --> Engine
  Tune --> Engine
  Engine --> Tel

  style SF fill:#0f172a,stroke:#38bdf8,stroke-width:4px,color:#f8fafc
  style FS fill:#0f172a,stroke:#f59e0b,stroke-width:4px,color:#f8fafc
```

### 3.2 Ecosystem Capability Map

```mermaid
mindmap
  root((flutter_slug Ecosystem))
    sf((slug_font))
      Fonts & Fallback
        SlugFontFace — HarfBuzz FFI & Wasm
        SlugFontChain — UAX #29 Fallback
        SlugGlyphKey — 31-bit faceId + glyphId
      OpenType Controls
        SlugFontVariation — wght, opsz, slnt, GRAD
        SlugFontFeatures — liga, tnum, ss01..ss20
      Layout & Carets
        SlugParagraphLayout
        GDEF Ligature Hit-Testing
        compose & sliceLines
      Outlines & Color
        SlugQuadraticBezier — 1e-3 em
        COLRv0, COLRv1 & PNG Strikes
      Lengyel Atlas & CPU
        SlugAtlasAccumulator — SlugAtlasDelta
        SlugCpuEvaluator — 0x2E74 Solver
    fs((flutter_slug))
      Declarative Widgets
        SlugText — Single Surface & Taps
        SlugScene — Multi-Layer Stenciled
        SlugTextStyle
      Zero-Rebuild GPU Animation
        SlugDeformer — flat, planar3D, cylinderFold, curvedPanel, wave
        SlugGlyphMotionModifier — none, cascade, clusters
        SlugCamera — 6x Live Vector Zoom
      Engine & Memory
        SlugEngine — Impeller & WebGL2
        4-Slot Ring & 255-Layer Stencils
        autoRetained 0-Draw Sleep
        SlugSurfaceHitMapper
      Observability
        SlugTuning & 4 Debug Overlays
        SlugTelemetryController — p50, p95, p99
```

---

## 4. Frame-by-Frame Execution Flows

### 4.1 How `slug_font` Compiles Raw Text into Layout & Atlas Deltas

```mermaid
sequenceDiagram
  participant App as "Caller / Widget"
  participant Chain as "SlugFontChain"
  participant Face as "SlugFontFace (HarfBuzz)"
  participant Layout as "SlugParagraphLayout"
  participant Acc as "SlugAtlasAccumulator"

  App->>Layout: SlugTextLayout.layout(text, fontChain, fontSize, maxWidth)
  Layout->>Chain: itemize(text)
  Note over Chain: UAX #29 splits graphemes so ZWJ emojis & accents stay intact
  Chain-->>Layout: Contiguous SlugTextRun[] (1 face per run)
  loop For each SlugTextRun
    Layout->>Face: shape(run.text, options)
    Face-->>Layout: SlugShapedGlyph[] (glyphId, cluster, advance, offset)
  end
  Note over Layout: Word wrap, justify slack, firstLineIndent, GDEF ligature caret splits
  Layout-->>App: Immutable SlugParagraphLayout (lines, clusters, glyphs)

  App->>Acc: append(face, unseenGlyphIds)
  loop Only for glyphs not yet in accumulator
    Acc->>Face: extractOutline(glyphId) & extractColorGlyph(glyphId)
    Face-->>Acc: Quadratic Beziers (1e-3 em) + COLR layers
    Note over Acc: Pack 4096-wide RGBA32F curves + 16-band RGBA8 index
  end
  Acc-->>App: SlugAtlasDelta (half-open dirty row ranges only)
```

### 4.2 How `flutter_slug` Renders a Frame (`autoRetained` Sleep vs. Live Vector Pass)

```mermaid
sequenceDiagram
  participant Paint as "SlugText / SlugScene PaintBox"
  participant Eng as "SlugEngine"
  participant Plan as "SlugRenderPlan"
  participant GPU as "Impeller flutter_gpu / WebGL2"
  participant Canvas as "Flutter Canvas"

  Paint->>Paint: Resolve SlugSurfaceMetrics & check RenderSignature
  alt autoRetained Hit (settled flat text, unchanged signature & atlasEpoch)
    Paint->>Canvas: drawImageRect(retainedSnapshot) [0 GPU Slug draws]
    Paint->>Eng: recordRetainedCacheHit(telemetry)
  else Live Vector Frame (miss, zoom/pan, motion, or 3D deformer)
    Paint->>Eng: renderFrame / renderLayers(layers, camera, isolateOutput)
    Eng->>Plan: SlugRenderPlan.build(layers)
    Note over Plan: Opaque sheets front-to-back (255->1 stencil IDs) + non-opaque back-to-front
    Eng->>Eng: Lookup 24-slot LRU mesh cache + pack u_motionTex
    Eng->>GPU: Upload only dirty u_motionTex / SlugAtlasDelta rows
    Eng->>GPU: Offscreen RenderPass (sheet_surface -> decor_quad -> slug_text -> emoji_sprite)
    GPU-->>Eng: Finished offscreen ui.Image (4-slot color ring or isolated snapshot)
    Eng-->>Paint: ui.Image
    Paint->>Canvas: drawImageRect(image)
    Note over Paint: Immediately image.dispose() if transient (Hardware Invariant #3)
  end
```

> [!NOTE]
> **Two-Step Offscreen Render-Then-Blit Architecture:** Flutter's `Canvas` does not allow injecting inline `flutter_gpu` or WebGL2 draw calls inside Impeller's display list. Instead, on every live vector frame, [`SlugEngine`](../packages/flutter_slug/lib/src/slug_engine.dart) runs its GPU pipelines (`sheet_surface`, `decor_quad`, `slug_text.vert` + `slug_text.frag`, and `emoji_sprite`) into an **offscreen GPU texture** first—either a slot from the bounded 4-slot `StorageMode.devicePrivate` color ring on native Impeller, the reusable WebGL2 `OffscreenCanvas` exported via `transferToImageBitmap()` on Web, or a dedicated widget-owned texture when `isolateOutput: true`—and only *after* that GPU pass finishes does `Canvas.drawImageRect` blit the resulting `ui.Image` into Flutter's widget tree. Transient live `ui.Image` handles are disposed immediately after `drawImageRect` so GPU memory stays strictly bounded.

---

## 5. Where to Go Next

- **Build step-by-step interactive typography:** Read the [Flutter Slug Codelab](CODELAB_FLUTTER_SLUG.md) covering plain text, kinetic cascades, 3D deformed ligature selection, multi-layer stenciled scenes, DartPad Web loading, and a `core_bus` pre-warmed game HUD blueprint.
- **Inspect standalone `slug_font` recipes, full UML diagrams, and the roadmap:** Read the [API Architecture & Subsystem Reference](API_ARCHITECTURE.md).
