# Public API Specification (`slug_font` and `flutter_slug`)

This document defines the public Dart API contracts for `packages/slug_font` and `packages/flutter_slug`. All public APIs reject stringly-typed maps (`Map<String, double>`, `Map<String, int>`, `Map<String, Object?>`) in favor of strongly-typed value objects, extension types, enums, and sealed hierarchies.

## 1. Package `slug_font` (Pure Dart)

`slug_font` has zero Flutter SDK dependency and runs on Dart VM (via `harfbuzz_ffi`) and Web/Wasm (via `harfbuzz.wasm` and `dart:js_interop`).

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
- Trailing spaces are valid (`'a   '`), but leading spaces, all spaces, or interior spaces after a non-space character (`'a b '`) are rejected with `ArgumentError`.
- Because `b0 <= 0x7E`, `hbTag` stays within positive signed 32-bit integers (`<= 0x7E7E7E7E`) across VM, dart2js, and dart2wasm.

Built-in `static const` axis tags cover `wght`, `wdth`, `opsz`, `slnt`, `ital`, and `grad`. Built-in feature tags cover `kern`, `liga`, `clig`, `dlig`, `hlig`, `smcp`, `zero`, `lnum`, `onum`, `pnum`, and `tnum`.

### 1.2 `SlugFontVariation`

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

### 1.3 `SlugFontFeatures` and `SlugOpenTypeFeature`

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

  final SlugLigatureMode ligatures;
  final SlugNumericFigure numericFigure;
  final bool kerning;
  final bool smallCaps;
  final bool slashedZero;
  final List<SlugOpenTypeFeature> extras;

  /// Compiles structured fields and [extras] into ordered HarfBuzz features.
  List<SlugOpenTypeFeature> toOpenTypeFeatures();
}
```

### 1.4 Shaping, Outline, and Atlas Types

- `enum SlugTextDirection { auto, ltr, rtl, ttb, btt }`
- `final class SlugShapingOptions`: holds `direction`, optional `OpenTypeTag? script`, optional BCP 47 `String? language`, and `SlugFontFeatures features`.
- `final class SlugFontMetrics`: `int upem`, `double ascender`, `double descender`, `double lineGap`, getter `double lineHeight`.
- `final class SlugShapedGlyph`: `int glyphId`, `int cluster`, `double xAdvance`, `double yAdvance`, `double xOffset`, `double yOffset` (normalized em units).
- `final class SlugQuadraticBezier`: control points `(x1, y1, x2, y2, x3, y3)` in normalized Y-up em-space.
- `final class SlugGlyphOutline`: `int glyphId`, `List<SlugQuadraticBezier> curves`, bounds `(minX, minY, maxX, maxY)`.
- `final class SlugGlyphEntry`: baked atlas bounds, `bandOriginX`, `bandOriginY`, `bandCount`, `bandScaleX`, `bandScaleY`, `bandOffsetX`, `bandOffsetY`, `curveCount`.
- `final class SlugAtlas`: `Map<int, SlugGlyphEntry> glyphs`, `Float32List curveData` (`RGBA32F`, width `4096`), `Uint8List bandData` (`RGBA8`, width `4096`), dimensions, `totalCurves`, `bandCount`.

### 1.5 Engine Stub Interfaces (Implemented in Step 1)

- `abstract interface class SlugFontFace`:
  - `static Future<SlugFontFace> loadFromBytes(Uint8List bytes, {List<SlugFontVariation> variations = const []})`
  - `SlugFontMetrics get metrics`
  - `List<SlugFontVariation> get variations`
  - `List<SlugShapedGlyph> shape(String text, {SlugShapingOptions options = const SlugShapingOptions()})`
  - `SlugGlyphOutline extractOutline(int glyphId)`
  - `SlugFontFace withVariations(List<SlugFontVariation> variations)`
  - `void dispose()`
- `final class SlugAtlasBaker`: `SlugAtlas bake(SlugFontFace font, Iterable<int> glyphIds)` (default `bandCount = 16`).
- `final class SlugCpuEvaluator`: `List<List<double>> rasterizeGlyph(SlugGlyphEntry glyph, {required int width, required int height})`.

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
| `SlugCylinderFoldDeformer` | `SlugDeformer.cylinderFold(...)`, `.pageTurn(...)`, `.stickerPeel(...)`, `.scrollUnroll(...)` | `lod1Strip4x1` | Page turns, corner sticker peels, unrolling scrolls |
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

final class SlugLatencyPercentiles {
  const SlugLatencyPercentiles({required this.p50Ms, required this.p95Ms, required this.p99Ms});
}

final class SlugTelemetrySummary {
  const SlugTelemetrySummary({
    required this.sampleCount,
    required this.cpuEncode,
    required this.gpuTime,
    required this.meshBuild,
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

### 2.5 Styling, Engine, and Widget Stubs (Implemented in Steps 1 and 2)

- `final class SlugTextStyle`: holds `SlugFontFace font`, `double fontSize`, `Color color`, `List<SlugFontVariation> variations`, `SlugFontFeatures features`, `double? lineHeight`, `double letterSpacing`.
- `final class SlugEngine`: owns GPU backend pipelines, atlas textures, bounded 4-slot color ring, and LRU mesh cache. Entry points throw `UnimplementedError('Step 1')` until backend bring-up begins.
- `final class SlugText extends StatelessWidget`: declarative Flutter widget accepting `String text`, `SlugTextStyle style`, `SlugDeformer deformer = const .flat()`, `SlugGlyphMotionModifier motion = const .none()`, `SlugTuning tuning = .autoRetained`, and optional `SlugTelemetryController? telemetry`.
