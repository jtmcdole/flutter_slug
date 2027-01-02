# API Architecture: Subsystem Reference, Standalone `slug_font` Recipes & UML Index

> **Developer Guides:** [Mental Model](MENTAL_MODEL.md) · [Codelab: Plain Text to 3D Scenes & HUDs](CODELAB_FLUTTER_SLUG.md) · **API Architecture** (you are here)

This reference is for engine contributors, pure-Dart CLI/server/embedded tool authors, and advanced integrators inspecting the exact type boundaries, UML relationships, shader/memory invariants, and post-`0.1.0` roadmap across `packages/slug_font` and `packages/flutter_slug`.

---

## 1. Standalone `slug_font`: Pure Dart Without Flutter

[`packages/slug_font`](../packages/slug_font/pubspec.yaml) has **zero dependency on Flutter or `dart:ui`** and runs identically on Dart VM (`harfbuzz_ffi`) and Web/Wasm (`harfbuzz.wasm` via `dart:js_interop`). It works directly in CLI build tools, servers, `build.dart` hooks, and background isolates.

### What Standalone `slug_font` Gives You

1. **Deterministic Cross-OS HarfBuzz Shaping:** CoreText, DirectWrite, and FreeType never sit in the path—identical glyph IDs, kerning, ligatures, variable axis outlines, and em-space metrics come out on Windows, macOS, Linux, Android, iOS, and Web Wasm.
2. **Grapheme-Safe Multi-Font Fallback ([`SlugFontChain`](../packages/slug_font/lib/src/slug_font_chain.dart)):** Pure-Dart UAX #29 extended grapheme cluster segmentation keeps multi-codepoint sequences (`👨‍👩‍👧‍👦` ZWJ families, `👋🏽` skin-tone modifiers, `U+FE0E`/`U+FE0F` variation selectors, regional flags, and combining accents) intact when resolving across primary and fallback faces.
3. **Low-Level Layout Primitives ([`slug_text_layout.dart`](../packages/slug_font/lib/src/slug_text_layout.dart)):**
   - **`SlugParagraphLayout.compose`** merges multiple positioned [`SlugLayoutBlock`](../packages/slug_font/lib/src/slug_text_layout.dart)s (potentially with different font sizes, alignments, or font chains) into a single layout so cards, badges, tooltips, or book pages render in one GPU draw call.
   - **`sliceLines(startLine, [endLine])`** extracts visual line ranges rebased to `topY = 0.0` without re-shaping—ideal for "Read more" previews, virtualized logs, and multi-column layouts.
   - **`SlugTextAlign.justify` & `firstLineIndent`** handle column alignment and paragraph indentation without inserting synthetic space characters that would corrupt UTF-16 caret offsets.

> [!NOTE]
> **Where `BookPaginator` Lives:** Full book-chapter pagination ([`BookPaginator`](../apps/maltese_reader/lib/src/reader/book_paginator.dart)) is **not** part of `slug_font` or `flutter_slug`—it lives strictly in the private showcase app `apps/maltese_reader`. Only the general-purpose low-level layout primitives (`justify`, `firstLineIndent`, `sliceLines`, `compose`) live in [`slug_text_layout.dart`](../packages/slug_font/lib/src/slug_text_layout.dart) because they must update private `_ClusterDetail` ligature caret arrays so slicing or indenting never corrupts `hitTest` or `selectionBoxesForRange`.

### Standalone Recipes Without `flutter_slug`

| Use Case | Key `slug_font` APIs | How It Works |
| :--- | :--- | :--- |
| **Offline Slug Atlas Baker for Custom Game Engines** (WebGPU / Three.js / Rust / C++) | [`SlugAtlasBaker.bakeMultiFace`](../packages/slug_font/lib/src/slug_atlas_baker.dart), [`SlugAtlas`](../packages/slug_font/lib/src/slug_atlas_types.dart) | Run at build time to emit `curves.bin` (`RGBA32F`), `bands.bin` (`RGBA8`), and a small glyph map (`key -> bandOriginX, bandOriginY, bounds, advance`). Lightweight runtime clients upload two static textures and draw with zero HarfBuzz or `.ttf` parsing at runtime. |
| **4-Bit Grayscale E-Ink & ESP32 Companion Framebuffers** (Zero Skia) | [`SlugCpuEvaluator.evaluateCoverage`](../packages/slug_font/lib/src/slug_cpu_evaluator.dart), [`SlugCpuEvaluator.rasterizeGlyph`](../packages/slug_font/lib/src/slug_cpu_evaluator.dart) | Quantize exact `[0.0..1.0]` coverage to 4-bit `0..15` (2 pixels per byte) on a Dart server, Raspberry Pi, or phone companion app to push raw frames over Wi-Fi/BLE to Inkplate/Waveshare/LilyGO e-ink screens—or run a build-time CLI emitting C `const uint8_t[]` LVGL/EPDiy headers with HarfBuzz kerning and variable weights (`SlugFontVariation.weight(450)`). *(Note: `SlugCpuEvaluator` is a pure-Dart reference solver suited for e-ink refresh cadences and build-time generation, not 60 FPS CPU video.)* |
| **Vector SVG / PDF / CNC / 3D-Print Extrusion Pipelines** | [`SlugFontFace.extractOutline`](../packages/slug_font/lib/src/slug_font_face.dart), [`SlugQuadraticBezier`](../packages/slug_font/lib/src/shaping_types.dart) | Emits clean closed quadratic Bezier contours in normalized em-space (cubics already subdivided to `1e-3` em, degenerates stripped) ready for SVG `<path>`, laser engraving G-code, or 3D-printable embossed geometry. |
| **Pure-Dart Code-Editor Cursor & Selection Engines** | [`SlugTextLayout.layout`](../packages/slug_font/lib/src/hit_testing.dart), `hitTest`, `caretForOffset`, `selectionBoxesForRange` | Evaluate OpenType `GDEF` sub-ligature caret positions (`!==`, `=>`, `ffi`) in pure-Dart domain packages and background isolates with zero Flutter test host overhead. |

---

## 2. `package:slug_font` UML Architecture & Source Index

`package:slug_font` exports **`13` modules**, **`49` public types**, and **`2` public constants** (`kSlugAtlasWidth = 4096`, `kSlugDefaultBandCount = 16`).

### 2.1 Package Overview

```mermaid
classDiagram
  direction TB

  class OpenTypeTag {
    <<extensionType>>
    +int hbTag
    +fromBytes(b0, b1, b2, b3)
    +fromAscii(String tag) OpenTypeTag
    +fromHbTag(int hbTag) OpenTypeTag
    +tryParse(String tag) OpenTypeTag
    +toAscii() String
  }

  class SlugGlyphKey {
    <<extensionType>>
    +int packed
    +int faceId
    +int glyphId
    +describe() String
  }

  class SlugFontFace {
    <<interface>>
    +Uri defaultWebWasmUri
    +loadFromBytes(bytes, variations, wasmUri) Future~SlugFontFace~
    +int faceId
    +SlugFontMetrics metrics
    +List~SlugFontVariation~ variations
    +hasGlyph(rune, variationSelector) bool
    +shape(text, options) List~SlugShapedGlyph~
    +extractOutline(glyphId) SlugGlyphOutline
    +colorGlyphFormat(glyphId) SlugColorGlyphFormat
    +extractColorGlyph(glyphId, paletteIndex) SlugColorGlyph
    +withVariations(variations) SlugFontFace
    +dispose() void
  }

  class SlugFontChain {
    +List~SlugFontFace~ faces
    +SlugFontFace primary
    +List~SlugFontFace~ fallbacks
    +resolveFaceForRune(rune, variationSelector) SlugFontFace
    +resolveFaceForCluster(cluster) SlugFontFace
    +itemize(text) List~SlugTextRun~
  }

  class SlugShapingOptions {
    +SlugTextDirection direction
    +OpenTypeTag script
    +String language
    +SlugFontFeatures features
  }

  class SlugTextLayout {
    <<interface>>
    +layout(...) SlugParagraphLayout
    +List~SlugTextCluster~ clusters
    +hitTest(localX, localY) SlugHitTestResult
    +caretForOffset(utf16Offset, affinity) SlugCaretPosition
    +selectionBoxesForRange(startUtf16, endUtf16) List
  }

  class SlugParagraphLayout {
    +String text
    +double fontSize
    +double lineAdvance
    +double width
    +double height
    +SlugTextAlign textAlign
    +double firstLineIndent
    +List~SlugTextRun~ runs
    +List~SlugTextLine~ lines
    +List~SlugPositionedGlyph~ glyphs
    +List~SlugTextCluster~ clusters
    +compose(blocks, width, height) SlugParagraphLayout
    +sliceLines(startLine, endLine) SlugParagraphLayout
  }

  class SlugColorGlyph {
    <<sealed>>
    +SlugGlyphKey baseKey
    +SlugColorGlyphFormat format
  }

  class SlugAtlasBaker {
    +int bandCount
    +createAccumulator() SlugAtlasAccumulator
    +bake(font, glyphIds) SlugAtlas
    +bakeMultiFace(batches) SlugAtlas
  }

  class SlugAtlasAccumulator {
    +int bandCount
    +contains(SlugGlyphKey key) bool
    +append(font, glyphIds) SlugAtlasDelta
    +appendColorGlyph(font, colorGlyph) SlugAtlasDelta
    +snapshot() SlugAtlas
  }

  class SlugAtlas {
    +Map~SlugGlyphKey, SlugGlyphEntry~ glyphs
    +Float32List curveData
    +Uint8List bandData
    +int totalCurves
    +int bandCount
  }

  class SlugCpuEvaluator {
    +SlugAtlas atlas
    +evaluateCoverage(glyph, emX, emY, ...) double
    +rasterizeGlyph(glyph, width, height) List~List~double~~
    +toAsciiArt(grid) String
  }

  SlugFontChain o-- SlugFontFace : orders
  SlugFontFace ..> SlugShapingOptions : consumes
  SlugFontFace ..> SlugColorGlyph : extracts
  SlugTextLayout <|.. SlugParagraphLayout
  SlugParagraphLayout ..> SlugFontChain : itemizes via
  SlugParagraphLayout *-- SlugGlyphKey : keys glyphs
  SlugAtlasBaker ..> SlugAtlasAccumulator : creates
  SlugAtlasAccumulator ..> SlugFontFace : extracts outlines
  SlugAtlasAccumulator ..> SlugAtlas : snapshots
  SlugCpuEvaluator --> SlugAtlas : evaluates
```

### 2.2 OpenType Controls, Shaping & Outlines

```mermaid
classDiagram
  direction LR

  class OpenTypeTag {
    <<extensionType>>
    +int hbTag
    +OpenTypeTag wght
    +OpenTypeTag wdth
    +OpenTypeTag opsz
    +OpenTypeTag slnt
    +OpenTypeTag ital
    +OpenTypeTag grad
    +OpenTypeTag kern
    +OpenTypeTag liga
    +OpenTypeTag tnum
  }

  class SlugFontVariation {
    +OpenTypeTag tag
    +double value
    +fromTag(tag, value)
    +weight(double value)
    +width(double value)
    +opticalSize(double value)
    +slant(double value)
    +italic(double value)
    +grade(double value)
    +custom(String tag, double value)
  }

  class SlugLigatureMode {
    <<enumeration>>
    none
    standard
    contextualAndStandard
    allDiscretionary
  }

  class SlugNumericFigure {
    <<enumeration>>
    defaultFigure
    liningProportional
    liningTabular
    oldstyleProportional
    oldstyleTabular
  }

  class SlugOpenTypeFeature {
    +OpenTypeTag tag
    +int value
    +int start
    +int end
    +enabled(tag, start, end)
    +disabled(tag, start, end)
    +stylisticSet(setNumber, enabled)
    +characterVariant(variantNumber, value)
  }

  class SlugFontFeatures {
    +SlugLigatureMode ligatures
    +SlugNumericFigure numericFigure
    +bool kerning
    +bool smallCaps
    +bool slashedZero
    +List~SlugOpenTypeFeature~ extras
    +toOpenTypeFeatures() List~SlugOpenTypeFeature~
  }

  class SlugTextDirection {
    <<enumeration>>
    auto
    ltr
    rtl
    ttb
    btt
  }

  class SlugShapingOptions {
    +SlugTextDirection direction
    +OpenTypeTag script
    +String language
    +SlugFontFeatures features
  }

  class SlugFontMetrics {
    +int upem
    +double ascender
    +double descender
    +double lineGap
    +double lineHeight
  }

  class SlugShapedGlyph {
    +int glyphId
    +int cluster
    +double xAdvance
    +double yAdvance
    +double xOffset
    +double yOffset
  }

  class SlugQuadraticBezier {
    +double x1
    +double y1
    +double x2
    +double y2
    +double x3
    +double y3
    +bool isHorizontal
    +bool isVertical
  }

  class SlugGlyphOutline {
    +int glyphId
    +List~SlugQuadraticBezier~ curves
    +double minX
    +double minY
    +double maxX
    +double maxY
    +bool isEmpty
  }

  SlugFontVariation *-- OpenTypeTag
  SlugOpenTypeFeature *-- OpenTypeTag
  SlugFontFeatures *-- SlugLigatureMode
  SlugFontFeatures *-- SlugNumericFigure
  SlugFontFeatures *-- SlugOpenTypeFeature
  SlugShapingOptions *-- SlugTextDirection
  SlugShapingOptions *-- SlugFontFeatures
  SlugGlyphOutline *-- SlugQuadraticBezier
```

### 2.3 Paragraph Layout, Composition & Hit-Testing

```mermaid
classDiagram
  direction TB

  class SlugTextAlign {
    <<enumeration>>
    start
    center
    end
    justify
  }

  class SlugTextAffinity {
    <<enumeration>>
    upstream
    downstream
  }

  class SlugTextRun {
    +SlugFontFace face
    +int utf16Start
    +int utf16End
    +String text
  }

  class SlugPositionedGlyph {
    +SlugFontFace face
    +SlugGlyphKey key
    +int glyphId
    +int clusterIndex
    +int lineIndex
    +double x
    +double baselineY
    +double xAdvance
    +double xOffset
    +double yOffset
    +double fontSize
  }

  class SlugTextLine {
    +int lineIndex
    +int utf16Start
    +int utf16End
    +double topY
    +double bottomY
    +double baselineY
    +double left
    +double width
    +int clusterStart
    +int clusterEnd
  }

  class SlugTextCluster {
    +int utf16Start
    +int utf16End
    +int glyphStart
    +int glyphCount
    +double minX
    +double maxX
    +double minY
    +double maxY
    +int ligatureComponentCount
    +bool isRtl
  }

  class SlugCaretPosition {
    +int utf16Offset
    +SlugTextAffinity affinity
    +double x
    +double topY
    +double bottomY
  }

  class SlugHitTestResult {
    +SlugCaretPosition caret
    +int clusterIndex
    +int ligatureComponentIndex
    +bool isInsideGlyphBounds
  }

  class SlugLayoutBlock {
    +SlugParagraphLayout layout
    +double offsetX
    +double offsetY
  }

  class SlugParagraphLayout {
    +layout(text, fontChain, fontSize, maxWidth, ...) SlugParagraphLayout
    +compose(List~SlugLayoutBlock~ blocks) SlugParagraphLayout
    +sliceLines(int startLine, int endLine) SlugParagraphLayout
    +hitTest(double localX, double localY) SlugHitTestResult
    +caretForOffset(int utf16Offset, SlugTextAffinity affinity) SlugCaretPosition
    +selectionBoxesForRange(int startUtf16, int endUtf16) List
  }

  SlugParagraphLayout *-- SlugTextAlign
  SlugParagraphLayout *-- SlugTextRun
  SlugParagraphLayout *-- SlugTextLine
  SlugParagraphLayout *-- SlugPositionedGlyph
  SlugParagraphLayout *-- SlugTextCluster
  SlugLayoutBlock o-- SlugParagraphLayout
  SlugParagraphLayout ..> SlugHitTestResult : computes
  SlugHitTestResult *-- SlugCaretPosition
  SlugCaretPosition *-- SlugTextAffinity
```

### 2.4 Color Glyphs (`COLRv0`, `COLRv1` & PNG Strikes)

```mermaid
classDiagram
  direction TB

  class SlugColorGlyphFormat {
    <<enumeration>>
    monochromeOutline
    colrV0Layers
    colrV1PaintGraph
    bitmapPng
  }

  class SlugColorGlyph {
    <<sealed>>
    +SlugGlyphKey baseKey
    +SlugColorGlyphFormat format
  }

  class SlugColrV0Glyph {
    +List~SlugColorLayer~ layers
  }

  class SlugColrV1Glyph {
    +List~SlugColrV1Paint~ paints
  }

  class SlugBitmapGlyph {
    +Uint8List pngBytes
    +int pixelWidth
    +int pixelHeight
    +double bearingX
    +double bearingY
    +int ppem
  }

  class SlugColorLayer {
    +SlugGlyphKey glyphKey
    +SlugRgbaColor color
    +bool useForegroundColor
  }

  class SlugColrV1Paint {
    <<sealed>>
  }

  class SlugColrV1SolidPaint {
    +SlugGlyphKey glyphKey
    +SlugRgbaColor color
    +double alpha
    +bool useForegroundColor
    +SlugAffine2D clipTransform
    +bool isClippedToGlyph
  }

  class SlugColrV1LinearGradientPaint {
    +SlugGlyphKey glyphKey
    +List~SlugColorStop~ stops
    +SlugGradientExtend extend
    +SlugAffine2D clipTransform
    +bool isClippedToGlyph
  }

  class SlugColrV1RadialGradientPaint {
    +SlugGlyphKey glyphKey
    +List~SlugColorStop~ stops
    +SlugGradientExtend extend
    +SlugAffine2D clipTransform
    +SlugAffine2D paintTransform
    +bool isClippedToGlyph
  }

  class SlugColrV1SweepGradientPaint {
    +SlugGlyphKey glyphKey
    +List~SlugColorStop~ stops
    +SlugGradientExtend extend
    +SlugAffine2D clipTransform
    +SlugAffine2D paintTransform
    +bool isClippedToGlyph
  }

  class SlugColrV1CompositePaint {
    +SlugCompositeMode mode
    +SlugColrV1Paint source
    +SlugColrV1Paint backdrop
  }

  class SlugAffine2D {
    +double xx
    +double yx
    +double xy
    +double yy
    +double dx
    +double dy
    +multiply(SlugAffine2D other) SlugAffine2D
    +transformPoint(double x, double y) Record
    +tryInvert() SlugAffine2D
  }

  SlugColorGlyph <|-- SlugColrV0Glyph
  SlugColorGlyph <|-- SlugColrV1Glyph
  SlugColorGlyph <|-- SlugBitmapGlyph
  SlugColrV0Glyph *-- SlugColorLayer
  SlugColrV1Glyph *-- SlugColrV1Paint
  SlugColrV1Paint <|-- SlugColrV1SolidPaint
  SlugColrV1Paint <|-- SlugColrV1LinearGradientPaint
  SlugColrV1Paint <|-- SlugColrV1RadialGradientPaint
  SlugColrV1Paint <|-- SlugColrV1SweepGradientPaint
  SlugColrV1Paint <|-- SlugColrV1CompositePaint
  SlugColrV1RadialGradientPaint *-- SlugAffine2D
  SlugColrV1SweepGradientPaint *-- SlugAffine2D
```

### 2.5 Lengyel Atlas Packing & CPU Reference Evaluator

```mermaid
classDiagram
  direction LR

  class SlugGlyphEntry {
    +SlugGlyphKey key
    +int faceId
    +int glyphId
    +double minX
    +double minY
    +double maxX
    +double maxY
    +int bandOriginX
    +int bandOriginY
    +int bandCount
    +double bandScaleX
    +double bandScaleY
    +double bandOffsetX
    +double bandOffsetY
    +int curveCount
    +bool isEmpty
  }

  class SlugAtlasDelta {
    +int startCurveRow
    +int endCurveRow
    +int startBandRow
    +int endBandRow
    +List~SlugGlyphKey~ addedKeys
    +bool curveTextureResized
    +bool bandTextureResized
    +int dirtyCurveRowCount
    +int dirtyBandRowCount
    +bool isEmpty
  }

  class SlugAtlas {
    +Map~SlugGlyphKey, SlugGlyphEntry~ glyphs
    +Float32List curveData
    +int curveTexWidth
    +int curveTexHeight
    +Uint8List bandData
    +int bandTexWidth
    +int bandTexHeight
    +int totalCurves
    +int bandCount
    +int glyphCount
  }

  class SlugAtlasAccumulator {
    +int bandCount
    +contains(SlugGlyphKey key) bool
    +append(SlugFontFace font, Iterable~int~ glyphIds) SlugAtlasDelta
    +appendColorGlyph(SlugFontFace font, SlugColorGlyph glyph) SlugAtlasDelta
    +snapshot() SlugAtlas
  }

  class SlugAtlasBaker {
    +int bandCount
    +createAccumulator() SlugAtlasAccumulator
    +bake(SlugFontFace font, Iterable~int~ glyphIds) SlugAtlas
    +bakeMultiFace(batches) SlugAtlas
  }

  class SlugCpuEvaluator {
    +SlugAtlas atlas
    +evaluateCoverage(SlugGlyphEntry glyph, double emX, double emY) double
    +rasterizeGlyph(SlugGlyphEntry glyph, int width, int height) List~List~double~~
    +calcRootCode(double y1, double y2, double y3) int
    +toAsciiArt(grid) String
  }

  SlugAtlasBaker ..> SlugAtlasAccumulator : creates
  SlugAtlasAccumulator ..> SlugAtlasDelta : emits dirty rows
  SlugAtlasAccumulator ..> SlugAtlas : snapshots
  SlugAtlas *-- SlugGlyphEntry
  SlugCpuEvaluator --> SlugAtlas : raycasts 0x2E74
```

### 2.6 `slug_font` Source Index

| Subsystem | Exported Symbols | Source File(s) |
| :--- | :--- | :--- |
| **Tags & Keys** | `OpenTypeTag`, `SlugGlyphKey` | [open_type_tag.dart](../packages/slug_font/lib/src/open_type_tag.dart), [slug_glyph_key.dart](../packages/slug_font/lib/src/slug_glyph_key.dart) |
| **OpenType Controls** | `SlugFontVariation`, `SlugFontFeatures`, `SlugOpenTypeFeature`, `SlugLigatureMode`, `SlugNumericFigure` | [font_variation.dart](../packages/slug_font/lib/src/font_variation.dart), [font_features.dart](../packages/slug_font/lib/src/font_features.dart) |
| **Faces, Fallback & Backends** | `SlugFontFace`, `SlugFontChain`, `SlugTextRun` (internal: HarfBuzz IO/Wasm & `resolveWebWasmCandidateUrls`) | [slug_font_face.dart](../packages/slug_font/lib/src/slug_font_face.dart), [slug_font_chain.dart](../packages/slug_font/lib/src/slug_font_chain.dart), [harfbuzz_common.dart](../packages/slug_font/lib/src/harfbuzz_common.dart), [harfbuzz_face_io.dart](../packages/slug_font/lib/src/harfbuzz_face_io.dart), [harfbuzz_face_web.dart](../packages/slug_font/lib/src/harfbuzz_face_web.dart) |
| **Shaping & Outlines** | `SlugTextDirection`, `SlugShapingOptions`, `SlugFontMetrics`, `SlugShapedGlyph`, `SlugQuadraticBezier`, `SlugGlyphOutline` | [shaping_types.dart](../packages/slug_font/lib/src/shaping_types.dart) |
| **Color Emojis** | `SlugColorGlyphFormat`, `SlugRgbaColor`, `SlugAffine2D`, `SlugColorGlyph`, `SlugColrV0Glyph`, `SlugColrV1Glyph`, `SlugBitmapGlyph`, `SlugColrV1Paint` (5 subtypes), `SlugColorLayer`, `SlugColorStop`, `SlugGradientExtend`, `SlugCompositeMode` | [color_glyph.dart](../packages/slug_font/lib/src/color_glyph.dart) |
| **Layout & Hit-Testing** | `SlugTextLayout`, `SlugParagraphLayout`, `SlugLayoutBlock`, `SlugTextLine`, `SlugPositionedGlyph`, `SlugTextCluster`, `SlugCaretPosition`, `SlugHitTestResult`, `SlugTextAlign`, `SlugTextAffinity` | [hit_testing.dart](../packages/slug_font/lib/src/hit_testing.dart), [slug_text_layout.dart](../packages/slug_font/lib/src/slug_text_layout.dart) |
| **Atlas & CPU Reference** | `SlugAtlasBaker`, `SlugAtlasAccumulator`, `SlugAtlas`, `SlugAtlasDelta`, `SlugGlyphEntry`, `SlugCpuEvaluator`, `kSlugAtlasWidth`, `kSlugDefaultBandCount` | [slug_atlas_types.dart](../packages/slug_font/lib/src/slug_atlas_types.dart), [slug_atlas_baker.dart](../packages/slug_font/lib/src/slug_atlas_baker.dart), [slug_cpu_evaluator.dart](../packages/slug_font/lib/src/slug_cpu_evaluator.dart) |

---

## 3. `package:flutter_slug` UML Architecture & Source Index

`package:flutter_slug` exports **`12` modules** and **`30` public types**.

### 3.1 Package Overview

```mermaid
classDiagram
  direction TB

  class SlugText {
    <<widget>>
    +String text
    +SlugTextStyle style
    +SlugDeformer deformer
    +SlugGlyphMotionModifier motion
    +SlugTuning tuning
    +SlugTelemetryController telemetry
    +SlugEngine engine
    +Offset contentOffset
    +TextRange selection
    +int caretOffset
    +onTapDown(SlugHitTestResult)
    +onPanUpdate(SlugHitTestResult)
  }

  class SlugScene {
    <<widget>>
    +List~SlugLayer~ layers
    +Color backgroundColor
    +SlugCamera camera
    +SlugTuning tuning
    +SlugTelemetryController telemetry
    +SlugEngine engine
  }

  class SlugTextStyle {
    +SlugFontChain fontChain
    +SlugFontFace primaryFont
    +double fontSize
    +Color color
    +List~SlugFontVariation~ variations
    +SlugFontFeatures features
    +SlugTextAlign textAlign
    +double firstLineIndent
  }

  class SlugLayer {
    +SlugDeformer deformer
    +SlugParagraphLayout layout
    +SlugParagraphLayout versoLayout
    +Color inkColor
    +Color sheetColor
    +Color backSheetColor
    +Rect sheetRect
    +SlugGlyphMotionModifier motion
    +SlugSpreadSide spreadSide
    +double gutterShadowStrength
    +double paperGrainIntensity
    +TextRange selection
    +int caretOffset
    +bool hasOpaqueSheet
  }

  class SlugCamera {
    +double zoom
    +Offset center
    +resolveCenter(Size) Offset
    +copyWith(...) SlugCamera
  }

  class SlugDeformer {
    <<sealed>>
    +SlugMeshLod meshLod
    +flat() SlugFlatDeformer
    +planar3D(transform, specularIntensity) SlugPlanar3DDeformer
    +cylinderFold(...) SlugCylinderFoldDeformer
    +pageTurn(...) SlugCylinderFoldDeformer
    +stickerPeel(...) SlugCylinderFoldDeformer
    +scrollUnroll(...) SlugCylinderFoldDeformer
    +curvedPanel(...) SlugCurvedSurfaceDeformer
    +wave(...) SlugWaveRibbonDeformer
  }

  class SlugGlyphMotionModifier {
    <<sealed>>
    +none() SlugStaticGlyphMotion
    +clusters(transforms) SlugClusterTransformMotion
    +cascade(...) SlugCascadeGlyphMotion
  }

  class SlugSurfaceHitMapper {
    <<utility>>
    +projectToWidget(localPos, logicalSize, deformer, sheetRect, camera) Offset
    +unprojectToLayout(pointerLocal, logicalSize, deformer, contentOffset, sheetRect, camera) Offset
  }

  class SlugEngine {
    +create(SlugTuning tuning) Future~SlugEngine~
    +SlugGpuBackend backend
    +SlugTuning tuning
    +int atlasEpoch
    +int colorRingTextureCount
    +int retainedSnapshotCount
    +int cachedMeshCount
    +ensureLayoutBaked(layout, colorPaletteIndex) SlugAtlasDelta
    +uploadAtlas(SlugAtlas atlas) void
    +uploadAtlasDelta(SlugAtlas atlas, SlugAtlasDelta delta) void
    +renderFrame(...) Image
    +renderLayers(...) Image
    +releaseRetainedImage(Image) void
    +recordRetainedCacheHit(...) void
    +dispose() void
  }

  class SlugTuning {
    +SlugRenderPolicy renderPolicy
    +int bandCount
    +int colorRingSlots
    +int maxCachedMeshes
    +bool opticalStemBoost
    +SlugDebugOverlayMode debugOverlay
  }

  class SlugTelemetryController {
    +bool isCapturing
    +int sampleCount
    +SlugFrameSample latest
    +startCapture() void
    +stopCapture() void
    +snapshot() List~SlugFrameSample~
    +summarize() SlugTelemetrySummary
  }

  SlugText *-- SlugTextStyle
  SlugText *-- SlugDeformer
  SlugText *-- SlugGlyphMotionModifier
  SlugText *-- SlugTuning
  SlugText o-- SlugEngine
  SlugText o-- SlugTelemetryController
  SlugText ..> SlugSurfaceHitMapper : unprojects taps
  SlugScene *-- SlugLayer
  SlugScene *-- SlugCamera
  SlugScene *-- SlugTuning
  SlugScene o-- SlugEngine
  SlugScene o-- SlugTelemetryController
  SlugLayer *-- SlugDeformer
  SlugLayer *-- SlugGlyphMotionModifier
  SlugEngine *-- SlugTuning
  SlugEngine ..> SlugLayer : composites front-to-back
  SlugEngine ..> SlugCamera : applies in shader
  SlugEngine ..> SlugTelemetryController : records samples
```

### 3.2 Widgets, Layers, Camera & Hit Unprojection

```mermaid
classDiagram
  direction LR

  class SlugSpreadSide {
    <<enumeration>>
    none
    left
    right
  }

  class SlugTextStyle {
    +SlugFontChain fontChain
    +SlugFontFace primaryFont
    +double fontSize
    +Color color
    +List~SlugFontVariation~ variations
    +SlugFontFeatures features
    +double lineHeight
    +double letterSpacing
    +int colorPaletteIndex
    +SlugTextAlign textAlign
    +double firstLineIndent
  }

  class SlugCamera {
    +double zoom
    +Offset center
    +identity()
    +resolveCenter(Size logicalSize) Offset
    +copyWith(zoom, center, clearCenter) SlugCamera
  }

  class SlugLayer {
    +SlugDeformer deformer
    +SlugParagraphLayout layout
    +Color inkColor
    +int colorPaletteIndex
    +Offset contentOffset
    +SlugParagraphLayout versoLayout
    +Color versoInkColor
    +Color sheetColor
    +Color backSheetColor
    +Rect sheetRect
    +double sheetCornerRadius
    +double sheetBorderWidth
    +Color sheetBorderColor
    +Object meshCacheKey
    +Object versoMeshCacheKey
    +SlugGlyphMotionModifier motion
    +bool receiveDropShadow
    +SlugSpreadSide spreadSide
    +double gutterShadowStrength
    +double paperGrainIntensity
    +TextRange selection
    +Color selectionColor
    +int caretOffset
    +SlugTextAffinity caretAffinity
    +Color caretColor
    +double caretWidth
    +bool hasOpaqueSheet
  }

  class SlugSurfaceHitMapper {
    <<utility>>
    +projectToWidget(...) Offset
    +unprojectToLayout(...) Offset
  }

  SlugLayer *-- SlugSpreadSide
  SlugSurfaceHitMapper ..> SlugCamera : inverts zoom/center
```

### 3.3 Sealed 3D Deformers & Per-Cluster Motion

```mermaid
classDiagram
  direction TB

  class SlugMeshLod {
    <<enumeration>>
    lod0Quad1x1
    lod1Strip4x1
    lod1Grid4x2
    +int columns
    +int rows
    +int vertexCount
    +int triangleCount
  }

  class SlugDeformer {
    <<sealed>>
    +SlugMeshLod meshLod
  }

  class SlugFlatDeformer {
    +SlugMeshLod meshLod
  }

  class SlugPlanar3DDeformer {
    +Matrix4 transform
    +double specularIntensity
    +SlugMeshLod meshLod
  }

  class SlugCylinderFoldDeformer {
    +double progress
    +double radius
    +double angleRadians
    +Offset foldOrigin
    +bool doubleSided
    +bool reverseDirection
    +bool spineAnchored
    +pageTurn(...)
    +stickerPeel(...)
    +scrollUnroll(...)
  }

  class SlugCurvedSurfaceDeformer {
    +double radius
    +double arcRadians
    +double verticalCurvature
    +double depthOffset
  }

  class SlugWaveRibbonDeformer {
    +double amplitude
    +double wavelength
    +double phase
    +double angleRadians
  }

  class SlugGlyphMotionModifier {
    <<sealed>>
  }

  class SlugStaticGlyphMotion

  class SlugClusterTransformMotion {
    +List~SlugClusterTransform~ transforms
  }

  class SlugCascadeGlyphMotion {
    +double progress
    +double stagger
    +Offset entryOffset
    +double startScale
  }

  class SlugClusterTransform {
    +Offset translation
    +double scale
    +double rotationRadians
    +double opacity
    +Color tintOverride
  }

  SlugDeformer ..> SlugMeshLod
  SlugDeformer <|-- SlugFlatDeformer
  SlugDeformer <|-- SlugPlanar3DDeformer
  SlugDeformer <|-- SlugCylinderFoldDeformer
  SlugDeformer <|-- SlugCurvedSurfaceDeformer
  SlugDeformer <|-- SlugWaveRibbonDeformer

  SlugGlyphMotionModifier <|-- SlugStaticGlyphMotion
  SlugGlyphMotionModifier <|-- SlugClusterTransformMotion
  SlugGlyphMotionModifier <|-- SlugCascadeGlyphMotion
  SlugClusterTransformMotion *-- SlugClusterTransform
```

### 3.4 GPU Engine, Tuning, Caching Policy & Telemetry

```mermaid
classDiagram
  direction TB

  class SlugRenderPolicy {
    <<enumeration>>
    autoRetained
    alwaysLiveVector
    aggressiveCache
  }

  class SlugDebugOverlayMode {
    <<enumeration>>
    none
    wireframe
    bandHeatmap
    overdraw
    cacheStatus
  }

  class SlugTuning {
    +SlugRenderPolicy renderPolicy
    +int bandCount
    +int colorRingSlots
    +int maxCachedMeshes
    +bool opticalStemBoost
    +SlugDebugOverlayMode debugOverlay
    +copyWith(...) SlugTuning
  }

  class SlugRenderPath {
    <<enumeration>>
    liveVector
    retainedCache
  }

  class SlugGpuBackend {
    <<enumeration>>
    flutterGpuImpeller
    webGl2Offscreen
  }

  class SlugFrameSample {
    +int frameIndex
    +Duration timestamp
    +double cpuEncodeMs
    +double gpuTimeMs
    +double meshBuildMs
    +int glyphCount
    +int triangleCount
    +int drawCallCount
    +int framebufferWidth
    +int framebufferHeight
    +SlugRenderPath renderPath
    +SlugGpuBackend backend
  }

  class SlugLatencyPercentiles {
    +double p50Ms
    +double p95Ms
    +double p99Ms
  }

  class SlugTelemetrySummary {
    +int sampleCount
    +SlugLatencyPercentiles cpuEncode
    +SlugLatencyPercentiles gpuTime
    +SlugLatencyPercentiles meshBuild
  }

  class SlugTelemetryController {
    +int capacity
    +bool isCapturing
    +int sampleCount
    +SlugFrameSample latest
    +startCapture() void
    +stopCapture() void
    +reset() void
    +recordSample(SlugFrameSample) void
    +snapshot() List~SlugFrameSample~
    +summarize() SlugTelemetrySummary
  }

  class SlugTimelineSpans {
    <<utility>>
    +String shape
    +String bakeAtlas
    +String buildMesh
    +String uploadAtlas
    +String renderFrame
    +String encodePass
    +String submit
    +String present
    +traceSync(String name, Function action)
  }

  SlugTuning *-- SlugRenderPolicy
  SlugTuning *-- SlugDebugOverlayMode
  SlugFrameSample *-- SlugRenderPath
  SlugFrameSample *-- SlugGpuBackend
  SlugTelemetryController *-- SlugFrameSample
  SlugTelemetryController ..> SlugTelemetrySummary : computes
  SlugTelemetrySummary *-- SlugLatencyPercentiles
```

### 3.5 `flutter_slug` Source Index

| Subsystem | Exported Symbols / Role | Source File(s) |
| :--- | :--- | :--- |
| **Widgets & Styling** | `SlugText`, `SlugScene`, `SlugTextStyle` | [slug_text.dart](../packages/flutter_slug/lib/src/slug_text.dart), [slug_scene.dart](../packages/flutter_slug/lib/src/slug_scene.dart), [slug_text_style.dart](../packages/flutter_slug/lib/src/slug_text_style.dart) |
| **Layers, Camera & Unprojection** | `SlugLayer`, `SlugSpreadSide`, `SlugCamera`, `SlugSurfaceHitMapper` | [slug_layer.dart](../packages/flutter_slug/lib/src/slug_layer.dart), [slug_camera.dart](../packages/flutter_slug/lib/src/slug_camera.dart), [slug_surface_hit.dart](../packages/flutter_slug/lib/src/slug_surface_hit.dart) |
| **3D Surface Deformers** | `SlugDeformer` (`SlugFlatDeformer`, `SlugPlanar3DDeformer`, `SlugCylinderFoldDeformer`, `SlugCurvedSurfaceDeformer`, `SlugWaveRibbonDeformer`), `SlugMeshLod` | [deformer.dart](../packages/flutter_slug/lib/src/deformer.dart) |
| **Per-Cluster Motion** | `SlugGlyphMotionModifier` (`SlugStaticGlyphMotion`, `SlugClusterTransformMotion`, `SlugCascadeGlyphMotion`), `SlugClusterTransform` | [glyph_motion.dart](../packages/flutter_slug/lib/src/glyph_motion.dart) |
| **GPU Engine & Tuning** | `SlugEngine`, `SlugTuning`, `SlugRenderPolicy`, `SlugDebugOverlayMode` | [slug_engine.dart](../packages/flutter_slug/lib/src/slug_engine.dart), [tuning.dart](../packages/flutter_slug/lib/src/tuning.dart) |
| **Telemetry & Perfetto** | `SlugTelemetryController`, `SlugFrameSample`, `SlugTelemetrySummary`, `SlugLatencyPercentiles`, `SlugRenderPath`, `SlugGpuBackend`, `SlugTimelineSpans` | [telemetry.dart](../packages/flutter_slug/lib/src/telemetry.dart), [timeline_spans.dart](../packages/flutter_slug/lib/src/timeline_spans.dart) |
| **Internal GPU Runtime** | Impeller/WebGL2 backends, 255-layer stencil planner, `VertUniforms` (`176` B), `u_motionTex` (`1024`-wide), ancestor-scale physical snapping, single-source GLSL 460 shaders | [slug_engine_io.dart](../packages/flutter_slug/lib/src/slug_engine_io.dart), [slug_engine_web.dart](../packages/flutter_slug/lib/src/slug_engine_web.dart), [slug_render_plan.dart](../packages/flutter_slug/lib/src/slug_render_plan.dart), [slug_uniforms.dart](../packages/flutter_slug/lib/src/slug_uniforms.dart), [slug_motion_table.dart](../packages/flutter_slug/lib/src/slug_motion_table.dart), [slug_surface_target.dart](../packages/flutter_slug/lib/src/slug_surface_target.dart), [surface_math.glsl](../packages/flutter_slug/shaders/surface_math.glsl), [slug_text.vert](../packages/flutter_slug/shaders/slug_text.vert), [slug_text.frag](../packages/flutter_slug/shaders/slug_text.frag) |
| **Reference Showcase Apps** | Kinetic XR HUD & Ligature Playground (`gallery_bench`); 253-Page 2-Up Book Reader (`maltese_reader`) | [kinetic_hud_tab.dart](../apps/gallery_bench/lib/src/tabs/kinetic_hud_tab.dart), [spread_geometry.dart](../apps/maltese_reader/lib/src/reader/spread_geometry.dart), [book_paginator.dart](../apps/maltese_reader/lib/src/reader/book_paginator.dart) |

---

## 4. Contributor Reference: Pipeline & Hardware Invariants

Every shader and backend change in `flutter_slug` must preserve four hardware-verified invariants plus the stencil and uniform contracts:

1. **Top-Level Derivatives in [`slug_text.frag`](../packages/flutter_slug/shaders/slug_text.frag):** `fwidth(v_emCoord)` is hoisted to line 1 of `main()`, above every `if` or branch, with zero early `return` statements (preventing SPIRV-Cross `do { ... break; } while (false);` wrappers that zero derivatives on ANGLE/D3D11).
2. **Every Declared Uniform & Sampler Referenced:** Every uniform block member (`VertUniforms` = `176` bytes `std140`, `SlugFragUniforms` = `64` bytes `std140`) and every `sampler2D` (`u_curveTex`, `u_bandTex`, `u_paintTex`, `u_motionTex`) is referenced in its stage to satisfy Flutter Vulkan reflection checks.
3. **Bounded 4-Slot Color Ring & Immediate Transient Disposal:** Native `flutter_gpu` uses a bounded 4-slot `StorageMode.devicePrivate` color ring (never `GpuImageSurface`) and disposes transient `ui.Image` handles immediately after `Canvas.drawImageRect`. Retained surfaces render into dedicated widget-owned textures (`isolateOutput: true`) that never alias the ring.
4. **Fixed 4096-Wide Atlases & 255-Layer Monotonic Stencils:** `u_curveTex` (`RGBA32F`, width `4096`) stores 2 consecutive texels per quadratic Bezier without row wrapping; `u_bandTex` (`RGBA8`, width `4096`) packs two little-endian `uint16` values per texel. Multi-layer opaque sheets in [`SlugRenderPlan`](../packages/flutter_slug/lib/src/slug_render_plan.dart) stamp monotonic 8-bit hardware stencil IDs (`255` topmost down to `1`; `0` is cleared background) so up to **255 mutually occluding opaque layers** cull occluded fragment curve loops at zero extra VRAM.

---

## 5. Architectural Trade-Offs and Roadmap

### Already Shipped on `main` / Ready for `0.1.1`

- **255-Layer Monotonic Hardware Stencil Culling ([PR #12](https://github.com/jtmcdole/flutter_slug/pull/12), merged on `main`):** Replaced the initial 8-bit bitmask (capped at 8 mutually occluding opaque cards) with monotonic 8-bit layer IDs (`255 -> 1` using `SlugStencilMode.stampOpaqueSheet`, `matchSheetId`, and `rejectHigherOpaque`), scaling deep fanned card stacks and layered sheets to **255 opaque layers** at zero extra VRAM.
- **Native `SlugCamera` & Ancestor-Transform Physical Pixel Snapping ([PR #13](https://github.com/jtmcdole/flutter_slug/pull/13), merged on `main`):** [`SlugSurfaceMetrics`](../packages/flutter_slug/lib/src/slug_surface_target.dart) resolves cumulative ancestor transforms (`FittedBox`, `Transform.scale`, `InteractiveViewer`) to native physical texels so widgets stay crisp under arbitrary Flutter tree scaling.
- **DartPad & Custom Web `harfbuzz.wasm` Resolution ([PR #15](https://github.com/jtmcdole/flutter_slug/pull/15)):** Adds optional per-call `wasmUri`, global `SlugFontFace.defaultWebWasmUri`, and automatic last-resort CORS-enabled jsDelivr fallback in `resolveWebWasmCandidateUrls` safe for `about:srcdoc` DartPad iframes.

### Tracked Post-`0.1.0` Roadmap & Current Trade-Offs

| Area | Current Compromise Today | Tracked Evolution | Issue |
| :--- | :--- | :--- | :--- |
| **3D Scene & Sprite Interleaving** | Each `renderFrame` / `renderLayers` call executes in an offscreen `gpu.CommandBuffer` -> `ui.Image` blit, so interleaving non-Slug sprites *between* two Slug layers splits them into separate offscreen passes. | Native `flutter_gpu` `encodeIntoPass(gpu.RenderPass)` with external depth testing + `SlugDeformer.world3D(viewProj, model)`. | [#6](https://github.com/jtmcdole/flutter_slug/issues/6) |
| **Long-Lived Atlas VRAM Growth** | `SlugAtlasAccumulator` is append-only until `SlugEngine.dispose()`. | Bounded VRAM atlas LRU / epoch compaction reusing `atlasEpoch` when curve/band rows exceed budget. | [#7](https://github.com/jtmcdole/flutter_slug/issues/7) |
| **Background Isolate Shaping & Staging** | Paragraph layout and vertex buffer tessellation run on the UI isolate. | `TransferableTypedData` layout & pre-built vertex staging across `Isolate.run`. | [#8](https://github.com/jtmcdole/flutter_slug/issues/8) |
| **Sheetless HUD Contrast** | Lengyel Slug computes exact `[0..1]` coverage rather than an SDF distance field, so bare text over bright backgrounds has no built-in drop shadow or outline halo. | Tier 1 zero-allocation offset drop shadow + Tier 2 crisp em-space analytical outline stroke on `SlugLayer` / `SlugTextStyle`. | [#9](https://github.com/jtmcdole/flutter_slug/issues/9) |
| **Multi-Layer `SlugScene` Pointer Routing** | `SlugSurfaceHitMapper` inverts one isolated surface without checking higher-layer `sheetRect` occlusion or `cylinderFold` flap-vs-front branch disambiguation. | Front-to-back multi-layer pointer hit-testing and hover routing across `SlugRenderPlan.subPasses`. | [#10](https://github.com/jtmcdole/flutter_slug/issues/10) |
| **Inline Multi-Style Spans** | Mixing font sizes, weights, or colors mid-sentence requires manually positioned `SlugLayoutBlock`s in `SlugParagraphLayout.compose`. | Optional secondary library (`package:flutter_slug/rich_text.dart`) providing declarative `SlugSpan` -> `SlugParagraphLayout`. | [#11](https://github.com/jtmcdole/flutter_slug/issues/11) |
| **Ultra-High-Volume Swarms (`500+` Callouts/sec)** | Boot-time pre-warming avoids atlas uploads, but `SlugParagraphLayout.compose` still rebuilds the swarm vertex buffer on spawn/expire frames, and `SlugMotionTable` updates active clusters on the CPU. | Future GPU-instanced `SlugInstancedBatch` + `u_time` procedural vertex motion uniforms for bullet-hell / ARPG damage fountains. | Exploratory |
