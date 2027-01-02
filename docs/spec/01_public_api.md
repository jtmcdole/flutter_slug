# Public API Specification (`slug_font` and `flutter_slug`)

This document defines the public Dart API contracts for `packages/slug_font` and `packages/flutter_slug`. All public APIs reject stringly-typed maps (`Map<String, double>`, `Map<String, int>`, `Map<String, Object?>`) in favor of strongly-typed value objects, extension types, enums, and sealed hierarchies.

## 1. Package `slug_font` (Pure Dart)

`slug_font` has zero Flutter SDK dependency and runs on Dart VM (via `harfbuzz_ffi`) and Web/Wasm (via `harfbuzz.wasm`, `dart:js_interop`, and `package:web`).

### 1.1 `OpenTypeTag`

Zero-cost compile-time wrapper around a big-endian 32-bit HarfBuzz tag (`HB_TAG`).

```dart
extension type const OpenTypeTag._(int hbTag) {
  const OpenTypeTag.fromBytes(int b0, int b1, int b2, int b3);
  factory OpenTypeTag.fromAscii(String tag);
  static OpenTypeTag? tryParse(String tag);
  factory OpenTypeTag.fromHbTag(int hbTag);

  String toAscii();
}
```

Packing follows HarfBuzz's big-endian layout:

`hbTag = ((b0 & 0xFF) << 24) | ((b1 & 0xFF) << 16) | ((b2 & 0xFF) << 8) | (b3 & 0xFF)`

Validation rules:
- Length must be exactly 4 ASCII characters.
- Each byte must be printable ASCII in `0x20..0x7E`.
- Trailing spaces are valid (`'a   '`), while leading spaces, all spaces, or interior spaces after a non-space character (`'a b '`) throw `ArgumentError`.
- Because `b0 <= 0x7E`, `hbTag` stays within positive signed 32-bit integers (`<= 0x7E7E7E7E`) across VM, `dart2js`, and `dart2wasm`.

Built-in `static const` axis tags cover `wght`, `wdth`, `opsz`, `slnt`, `ital`, and `grad`. Built-in feature tags cover `kern`, `liga`, `clig`, `dlig`, `hlig`, `smcp`, `zero`, `lnum`, `onum`, `pnum`, and `tnum`.

### 1.2 `SlugGlyphKey` (Multi-Face Composite Key)

A single `int glyphId` collides when a shared atlas mixes primary fonts, fallback scripts, color emoji faces, and variable-weight sibling instances. `SlugGlyphKey` packs `(faceId, glyphId)` into a 31-bit SMI-safe positive integer across Dart VM, `dart2wasm`, and `dart2js`:

```dart
extension type const SlugGlyphKey._(int packed) {
  static const int maxFaceId = 0x7FFF;   // 15 bits (0..32767)
  static const int maxGlyphId = 0xFFFF;  // 16 bits (OpenType uint16 0..65535)

  const SlugGlyphKey.raw(int faceId, int glyphId);
  factory SlugGlyphKey(int faceId, int glyphId);
  factory SlugGlyphKey.fromPacked(int packed);

  int get faceId;
  int get glyphId;
  String describe();
}
```

Packing formula: `((faceId & 0x7FFF) << 16) | (glyphId & 0xFFFF)` (`0..0x7FFFFFFF`).

### 1.3 `SlugFontVariation`

Typed variable-font axis coordinate (`final class`) with value equality.

```dart
final class SlugFontVariation {
  const SlugFontVariation.weight(double value);      // 'wght', 1..1000
  const SlugFontVariation.width(double value);       // 'wdth', > 0
  const SlugFontVariation.opticalSize(double value); // 'opsz', > 0
  const SlugFontVariation.slant(double value);       // 'slnt', -90..90
  const SlugFontVariation.italic(double value);      // 'ital', 0..1
  const SlugFontVariation.grade(double value);       // 'GRAD', finite
  factory SlugFontVariation.custom(String fourCharTag, double value);

  final OpenTypeTag tag;
  final double value;
}
```

### 1.4 `SlugFontFeatures` and `SlugOpenTypeFeature`

Typed OpenType feature switches without string keys.

```dart
enum SlugLigatureMode {
  none,
  standard,
  contextualAndStandard,
  allDiscretionary,
}

enum SlugNumericFigure {
  defaultFigure,
  liningProportional,
  liningTabular,
  oldstyleProportional,
  oldstyleTabular,
}

final class SlugOpenTypeFeature {
  static const int globalEnd = 0xFFFFFFFF;

  const SlugOpenTypeFeature(
    this.tag, {
    this.value = 1,
    this.start = 0,
    this.end = globalEnd,
  });

  const SlugOpenTypeFeature.enabled(OpenTypeTag tag, {int start = 0, int end = globalEnd});
  const SlugOpenTypeFeature.disabled(OpenTypeTag tag, {int start = 0, int end = globalEnd});
  factory SlugOpenTypeFeature.stylisticSet(int setNumber, {bool enabled = true, int start = 0, int end = globalEnd}); // 1..20 -> ss01..ss20
  factory SlugOpenTypeFeature.characterVariant(int variantNumber, {int value = 1, int start = 0, int end = globalEnd}); // 1..99 -> cv01..cv99

  final OpenTypeTag tag;
  final int value;
  final int start;
  final int end;
}

final class SlugFontFeatures {
  const SlugFontFeatures({
    this.ligatures = .contextualAndStandard,
    this.numericFigure = .defaultFigure,
    this.kerning = true,
    this.smallCaps = false,
    this.slashedZero = false,
    this.extras = const [],
  });

  List<SlugOpenTypeFeature> toOpenTypeFeatures();
}
```

### 1.5 Shaping, Multi-Face Atlas, and Incremental Deltas

- `enum SlugTextDirection { auto, ltr, rtl, ttb, btt }`
- `final class SlugShapingOptions`: holds `direction`, optional `OpenTypeTag? script`, optional BCP 47 `String? language`, and `SlugFontFeatures features`.
- `final class SlugFontMetrics`: `int upem`, `double ascender`, `double descender`, `double lineGap`, getter `double lineHeight`.
- `final class SlugShapedGlyph`: `int glyphId`, `int cluster`, `double xAdvance`, `double yAdvance`, `double xOffset`, `double yOffset` (normalized em units).
- `final class SlugQuadraticBezier`: control points `(x1, y1, x2, y2, x3, y3)` in normalized Y-up em-space.
- `final class SlugGlyphOutline`: `int glyphId`, `List<SlugQuadraticBezier> curves`, bounds `(minX, minY, maxX, maxY)`.
- `final class SlugGlyphEntry`: keyed by `SlugGlyphKey key` (with `faceId` and `glyphId` getters), padded bounds, `bandOriginX`, `bandOriginY`, `bandCount`, band scale/offset, and `curveCount`.
- `final class SlugAtlas`: `Map<SlugGlyphKey, SlugGlyphEntry> glyphs`, `Float32List curveData` (`RGBA32F`, width `4096`), `Uint8List bandData` (`RGBA8`, width `4096`), dimensions, `totalCurves`, `bandCount`.
- `final class SlugAtlasDelta`: half-open dirty row ranges `[startCurveRow, endCurveRow)` and `[startBandRow, endBandRow)`, `List<SlugGlyphKey> addedKeys`, and `curveTextureResized` / `bandTextureResized` flags so newly discovered glyphs or emojis upload incrementally without full-atlas re-uploads.

### 1.6 Font Face, Fallback Chain, Color Emojis, and Hit-Testing Contracts

- `abstract interface class SlugFontFace`:
  - `static Uri? defaultWebWasmUri` (optional global Web URI for `harfbuzz.wasm` probed before local relative asset URLs; no-op on IO)
  - `static Future<SlugFontFace> loadFromBytes(Uint8List bytes, {List<SlugFontVariation> variations = const [], Uri? wasmUri})`
  - `int get faceId` (monotonic per loaded face and per `withVariations(...)` sibling)
  - `SlugFontMetrics get metrics`
  - `List<SlugFontVariation> get variations`
  - `bool hasGlyph(int rune, {int? variationSelector})`
  - `List<SlugShapedGlyph> shape(String text, {SlugShapingOptions options = const SlugShapingOptions()})`
  - `SlugGlyphOutline extractOutline(int glyphId)`
  - `SlugColorGlyphFormat colorGlyphFormat(int glyphId)`
  - `SlugColorGlyph? extractColorGlyph(int glyphId, {int paletteIndex = 0})`
  - `SlugFontFace withVariations(List<SlugFontVariation> variations)`
  - `void dispose()`
- `final class SlugFontChain`:
  - Non-empty ordered list of `[primary, ...fallbacks]` (`SlugFontChain({required SlugFontFace primary, List<SlugFontFace> fallbacks = const []})`, `.single(SlugFontFace)`, `.fromFaces(List<SlugFontFace>)`).
  - `SlugFontFace? resolveFaceForRune(int rune, {int? variationSelector})`.
  - Never disposes caller-owned faces.
- `final class SlugAtlasAccumulator` and `final class SlugAtlasBaker`:
  - `SlugAtlasAccumulator`: stateful multi-face builder exposing `contains(SlugGlyphKey)`, `append(SlugFontFace font, Iterable<int> glyphIds) -> SlugAtlasDelta`, and `snapshot() -> SlugAtlas`.
  - `SlugAtlasBaker`: `createAccumulator()`, batch `bake(SlugFontFace font, Iterable<int> glyphIds)`, and `bakeMultiFace(...)`.
- `final class SlugCpuEvaluator`: `List<List<double>> rasterizeGlyph(SlugGlyphEntry glyph, {required int width, required int height})`.
- **Unicode Color Emojis (`color_glyph.dart`):**
  - `enum SlugColorGlyphFormat { monochromeOutline, colrV0Layers, colrV1PaintGraph, bitmapPng }`
  - `final class SlugRgbaColor` (pure-Dart 8-bit RGBA without `dart:ui`)
  - `final class SlugAffine2D` (`xx`, `yx`, `xy`, `yy`, `dx`, `dy` normalized em-space 2D affine matrix with `identity`, `isIdentity`, `determinant`, `multiply`, `transformPoint`, `tryInvert`)
  - Sealed `SlugColorGlyph`:
    - `SlugColrV0Glyph` (`List<SlugColorLayer>` referencing Slug atlas `SlugGlyphKey` contours + `CPAL` or foreground color)
    - `SlugColrV1Glyph` (`List<SlugColrV1Paint>` sealed over solid, linear/radial/sweep gradients with `SlugColorStop`/`SlugGradientExtend`, `SlugAffine2D clipTransform` on every leaf contour, `SlugAffine2D paintTransform` on radial and sweep gradients, `bool isClippedToGlyph` distinguishing clipped contours from unclipped group-opacity backdrops, and `SlugCompositeMode` blends)
    - `SlugBitmapGlyph` (`sbix` and `CBDT`/`CBLC` PNG strike fallback bytes, dimensions, bearings, and `ppem`)
- **Book-Grade Typography, Ligature-Aware Hit-Testing, and Multi-Block Composition (`hit_testing.dart`, `slug_text_layout.dart`):**
  - `enum SlugTextAffinity { upstream, downstream }`
  - `enum SlugTextAlign { start, center, end, justify }`
  - `final class SlugTextCluster`: UTF-16 span `[utf16Start, utf16End)`, glyph span, layout bounds, `ligatureComponentCount` (`>= 2` for ligatures such as `fi`, `ffi`, `!==`), and `isRtl`.
  - `final class SlugCaretPosition`: `utf16Offset`, `affinity`, `x`, `topY`, `bottomY`.
  - `final class SlugHitTestResult`: `caret`, `clusterIndex`, `ligatureComponentIndex`, `isInsideGlyphBounds`.
  - `final class SlugPositionedGlyph`: includes optional per-glyph `double? fontSize` so multi-size composed layouts render in a single GPU mesh.
  - `final class SlugTextLine`: includes `double left` alongside `width`, `topY`, `bottomY`, `baselineY`, and cluster/UTF-16 ranges.
  - `final class SlugLayoutBlock`: positioned `(layout, offsetX, offsetY)` entry passed to `SlugParagraphLayout.compose`.
  - `abstract interface class SlugTextLayout` / `final class SlugParagraphLayout`:
    - `layout(..., SlugTextAlign textAlign = .start, double firstLineIndent = 0.0)`: distributes inter-word justify slack evenly on wrapped lines while keeping final paragraph lines and single-word lines start-aligned, and indents line 0 of each hard paragraph without synthetic space characters so exact UTF-16 indices are preserved.
    - `sliceLines(int startLine, [int? endLine])`: extracts a vertical line range rebased to `topY = 0.0` for clean page-break splits.
    - `SlugParagraphLayout.compose(List<SlugLayoutBlock> blocks, {double? width, double? height})`: combines multi-size headers, chapter titles, justified body paragraphs, and folios into a single GPU-renderable `SlugParagraphLayout`.
    - `clusters`, `hitTest(localX, localY)`, `caretForOffset(utf16Offset, {affinity})`, and `selectionBoxesForRange(startUtf16, endUtf16)`.

## 2. Package `flutter_slug` (Flutter GPU + WebGL2)

### 2.1 Geometric Deformers (`SlugDeformer`)

`SlugDeformer` is a sealed hierarchy of geometric surface primitives. Each subtype maps directly to closed-form `(worldPos, normal, jacobian)` evaluation in GLSL and declares its required glyph mesh level of detail (`SlugMeshLod`).

```dart
enum SlugMeshLod {
  lod0Quad1x1(columns: 1, rows: 1),
  lod1Strip4x1(columns: 4, rows: 1),
  lod1Grid4x2(columns: 4, rows: 2);

  const SlugMeshLod({required this.columns, required this.rows});
  final int columns;
  final int rows;
}
```

| Subtype | Factory Constructor(s) | Mesh LOD | Use Cases |
| :--- | :--- | :--- | :--- |
| `SlugFlatDeformer` | `SlugDeformer.flat()` | `lod0Quad1x1` | Crisp 2D UI text, documents, terminals, zoomable canvases |
| `SlugPlanar3DDeformer` | `SlugDeformer.planar3D({required Matrix4 transform, double specularIntensity = 0.0})` | `lod0Quad1x1` | 3D perspective cards, flips, tabletop boards |
| `SlugCylinderFoldDeformer` | `SlugDeformer.cylinderFold(...)`, `.pageTurn(..., bool spineAnchored = false)`, `.stickerPeel(...)`, `.scrollUnroll(...)` | `lod1Strip4x1` | 1-up and spine-anchored 2-up book page turns, corner sticker peels, unrolling scrolls |
| `SlugCurvedSurfaceDeformer` | `SlugDeformer.curvedPanel({required double radius, double arcRadians = ..., double verticalCurvature = 0.0, double depthOffset = 0.0})` | `lod1Strip4x1` | XR/VR curved HUDs, cylindrical carousels |
| `SlugWaveRibbonDeformer` | `SlugDeformer.wave({required double amplitude, required double wavelength, double phase = 0.0, double angleRadians = 0.0})` | `lod1Grid4x2` | Animated banners, ribbon headers, fluid distortions |

`SlugPlanar3DDeformer` defensively copies the input `Matrix4` on construction so external mutations cannot corrupt cached deformer state or equality checks.

### 2.2 Per-Cluster Motion (`SlugGlyphMotionModifier`)

`SlugGlyphMotionModifier` composes orthogonally on top of any `SlugDeformer` via a per-cluster/grapheme transform buffer before surface deformation runs in the vertex shader.

- `final class SlugClusterTransform`: `Offset translation`, `double scale`, `double rotationRadians`, `double opacity`, `Color? tintOverride`.
- `sealed class SlugGlyphMotionModifier`:
  - `SlugStaticGlyphMotion` (`SlugGlyphMotionModifier.none()`): zero-overhead identity transform.
  - `SlugClusterTransformMotion` (`SlugGlyphMotionModifier.clusters(List<SlugClusterTransform> transforms)`): explicit per-cluster transform table for word pop, highlight, or kinetic emphasis.
  - `SlugCascadeGlyphMotion` (`SlugGlyphMotionModifier.cascade({required double progress, double stagger = 0.06, Offset entryOffset = const Offset(0, 12), double startScale = 0.92})`): deterministic staggered reveal across clusters.

### 2.3 Rendering Tuning (`SlugTuning`)

```dart
enum SlugRenderPolicy {
  autoRetained,
  alwaysLiveVector,
  aggressiveCache,
}

enum SlugDebugOverlayMode {
  none,
  wireframe,
  bandHeatmap,
  overdraw,
  cacheStatus,
}

final class SlugTuning {
  const SlugTuning({
    this.renderPolicy = .autoRetained,
    this.bandCount = 16,
    this.colorRingSlots = 4,
    this.maxCachedMeshes = 24,
    this.opticalStemBoost = true,
    this.debugOverlay = .none,
  });

  static const SlugTuning autoRetained = SlugTuning(renderPolicy: .autoRetained);
  static const SlugTuning alwaysLiveVector = SlugTuning(renderPolicy: .alwaysLiveVector);
  static const SlugTuning aggressiveCache = SlugTuning(renderPolicy: .aggressiveCache);
}
```

### 2.4 Telemetry and Perfetto `Timeline` Spans

Telemetry uses strictly typed value objects backed by a fixed-capacity ring buffer.

```dart
enum SlugRenderPath { liveVector, retainedCache }

enum SlugGpuBackend { flutterGpuImpeller, webGl2Offscreen }

final class SlugFrameSample {
  const SlugFrameSample({
    required this.frameIndex,
    required this.timestamp,
    required this.cpuEncodeMs,
    required this.gpuTimeMs,
    required this.meshBuildMs,
    required this.glyphCount,
    required this.triangleCount,
    required this.drawCallCount,
    required this.framebufferWidth,
    required this.framebufferHeight,
    required this.renderPath,
    required this.backend,
  });
}

final class SlugTelemetryController extends ChangeNotifier {
  SlugTelemetryController({int capacity = 2048});

  bool get isCapturing;
  int get capacity;
  int get sampleCount;
  SlugFrameSample? get latest;

  void startCapture();
  void stopCapture();
  void reset();
  void recordSample(SlugFrameSample sample);
  List<SlugFrameSample> snapshot();
  SlugTelemetrySummary summarize();
}
```

Standard `dart:developer` `Timeline` span names (`SlugTimelineSpans`):
- `flutter_slug.shape`
- `flutter_slug.bakeAtlas`
- `flutter_slug.buildMesh`
- `flutter_slug.uploadAtlas`
- `flutter_slug.renderFrame`
- `flutter_slug.encodePass`
- `flutter_slug.submit`
- `flutter_slug.present`

### 2.5 Styling, Camera, Layers, Engine, and Widget Contracts

- `final class SlugCamera`: immutable live-vector camera (`double zoom = 1.0`, `Offset? center`, `const SlugCamera.identity()`) applied directly in `surface_math.glsl` with exact analytic Jacobians so `1x..6x+` zoom, lens panning, and responsive viewport fit-scaling run with zero text re-layout or GPU mesh rebuilds.
- `final class SlugTextStyle`: accepts either `SlugFontFace? font` or `SlugFontChain? fontChain` (mutually exclusive, normalizing internally to `fontChain`), `double fontSize`, `Color color`, `List<SlugFontVariation> variations`, `SlugFontFeatures features`, `double? lineHeight`, `double letterSpacing`, `int colorPaletteIndex`, `SlugTextAlign textAlign = .start`, and `double firstLineIndent = 0.0`.
- `enum SlugSpreadSide { none, left, right }`: spine binding edge for 2-up open-book spread surfaces.
- `final class SlugLayer`: immutable surface layer composited in a single hardware-stenciled GPU pass by `SlugEngine.renderLayers`. Accepts `SlugDeformer deformer`, optional `SlugParagraphLayout? layout`, `Color inkColor`, `int colorPaletteIndex`, `Offset contentOffset`, optional double-sided `SlugParagraphLayout? versoLayout` and `Color? versoInkColor`, optional deformed backing sheet (`Color? sheetColor`, `Color? backSheetColor`, `Rect? sheetRect`, `double sheetCornerRadius`, `double sheetBorderWidth`, `Color? sheetBorderColor`), optional cache keys (`Object? meshCacheKey`, `Object? versoMeshCacheKey`), `SlugGlyphMotionModifier motion`, `bool receiveDropShadow`, 2-up book spread and paper-tooth controls (`SlugSpreadSide spreadSide = .none`, `double gutterShadowStrength = 0.0`, `double paperGrainIntensity = 0.0`), and optional GPU-deformed selection/caret decorations (`TextRange? selection`, `Color selectionColor`, `int? caretOffset`, `SlugTextAffinity caretAffinity`, `Color? caretColor`, `double caretWidth`). Opaque sheets (`sheetColor.a >= 1.0`) stamp disjoint hardware stencil bits front-to-back so occluded lower layers skip `slug_text.frag`'s 16-band curve loops; single-sided `SlugCylinderFoldDeformer` presets (`doubleSided: false`) stamp the overturned backing sheet while culling back-facing ink; spine-anchored 2-up spreads route continuous flap drop-shadows across both spread halves with smooth `t -> 1` landing tapers and `fwidth`-gated 2-octave procedural paper grain. Selection boxes (including fractional ligature slices) and the caret bar render through `surface_math.glsl` right behind glyph ink.
- `abstract final class SlugSurfaceHitMapper`: pure analytical forward projection (`projectToWidget`) and inverse pointer unprojection (`unprojectToLayout`) accepting optional `SlugCamera camera` and matching `surface_math.glsl` across `flat` (exact identity), `planar3D` (exact 3x3 inverse homography), and curved/wave/cylinder surfaces (damped Newton-Raphson inversion with analytical Jacobians).
- `final class SlugEngine`: owns GPU backend pipelines (`flutter_gpu` on native, zero-PlatformView WebGL2 `OffscreenCanvas` on Web), 4096-wide curve/band atlas textures (`uploadAtlas`, incremental `uploadAtlasDelta`, `ensureLayoutBaked`, monotonic `atlasEpoch`), dynamic `COLRv1` gradient table, `sbix`/`CBDT` sprite atlas, compact `1024`-wide `RGBA32F` per-cluster motion table (`1x1` identity placeholder when `.none()`), bounded 4-slot native color ring (`colorRingTextureCount <= tuning.colorRingSlots`), single resized hardware depth-stencil attachment (`stencilTextureCount <= 1`, `stencilTextureWidth`, `stencilTextureHeight`), tracked ring-isolated retained snapshots (`retainedSnapshotCount`, `releaseRetainedImage`, `recordRetainedCacheHit`), and bounded LRU mesh cache (`cachedMeshCount <= tuning.maxCachedMeshes`). Exposes `renderFrame(..., selection, selectionColor, caretOffset, caretAffinity, caretColor, caretWidth, isolateOutput, camera) -> ui.Image?` for single layers and `renderLayers(..., isolateOutput, camera) -> ui.Image?` for multi-layer front-to-back stenciled composition.
- `final class SlugText extends StatelessWidget`: declarative Flutter widget accepting `String text`, `SlugTextStyle style`, `SlugDeformer deformer = const .flat()`, `SlugGlyphMotionModifier motion = const .none()`, `SlugTuning tuning = .autoRetained`, optional `SlugTelemetryController? telemetry`, optional shared `SlugEngine? engine`, `Offset contentOffset = Offset.zero`, optional GPU-deformed selection & caret decorations (`TextRange? selection`, `Color selectionColor`, `int? caretOffset`, `SlugTextAffinity caretAffinity = .downstream`, `Color? caretColor`, `double caretWidth = 2.0`), and deformer-aware ligature hit-testing callbacks (`ValueChanged<SlugHitTestResult>? onTapDown`, `ValueChanged<SlugHitTestResult>? onPanUpdate`). Implements ring-isolated retained caching (`alwaysLiveVector`, `autoRetained`, `aggressiveCache`) with zero GPU Slug shader draws on retained hits, automatic invalidation on any signature mutation or canvas zoom/scale change, and immediate disposal of transient or invalidated `ui.Image` handles.
- `final class SlugScene extends StatefulWidget`: declarative multi-layer Flutter widget compositing an ordered back-to-front `List<SlugLayer> layers` over `Color backgroundColor` with optional `SlugCamera camera = const .identity()` through `SlugEngine.renderLayers`, supporting the same ring-isolated `SlugRenderPolicy` caching, `.cacheStatus` overlay, and immediate disposal guarantees.
