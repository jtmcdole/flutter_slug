import 'dart:ui' as ui;

import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_engine_io.dart'
    if (dart.library.js_interop) 'slug_engine_web.dart';
import 'slug_layer.dart';
import 'telemetry.dart';
import 'tuning.dart';

/// Core GPU rendering engine owning Slug shader pipelines, VRAM atlases, the
/// bounded 4-slot native color ring, hardware stencil attachment, dynamic emoji
/// sprite atlas, and LRU mesh cache.
///
/// Native platforms bind `flutter_gpu` (Impeller); Web binds a zero-PlatformView
/// WebGL2 `OffscreenCanvas` exported synchronously via `transferToImageBitmap`.
final class SlugEngine {
  SlugEngine._(this._backend, this.tuning);

  final SlugEngineBackend _backend;

  /// Default tuning parameters configured when this engine was created.
  final SlugTuning tuning;

  /// Initializes the platform GPU backend and compiles/loads Slug shaders.
  static Future<SlugEngine> create({SlugTuning tuning = .autoRetained}) async {
    final backend = await createSlugEngineBackend(tuning: tuning);
    return SlugEngine._(backend, tuning);
  }

  /// Active GPU backend (`flutterGpuImpeller` on native, `webGl2Offscreen` on Web).
  SlugGpuBackend get backend => _backend.backend;

  /// Whether [dispose] has been called on this engine.
  bool get isDisposed => _backend.isDisposed;

  /// Most recently uploaded [SlugAtlas], or `null` if none has been uploaded.
  SlugAtlas? get currentAtlas => _backend.currentAtlas;

  /// Number of color render-target textures currently allocated in the ring
  /// (`<= tuning.colorRingSlots` on native; `1` on Web).
  int get colorRingTextureCount => _backend.colorRingTextureCount;

  /// Number of hardware depth-stencil buffers currently retained (`0` before
  /// first render or after [dispose], `1` once allocated).
  int get stencilTextureCount => _backend.stencilTextureCount;

  /// Current physical stencil buffer width in pixels (`0` when unallocated).
  int get stencilTextureWidth => _backend.stencilTextureWidth;

  /// Current physical stencil buffer height in pixels (`0` when unallocated).
  int get stencilTextureHeight => _backend.stencilTextureHeight;

  /// Number of GPU meshes currently resident in the bounded LRU mesh cache
  /// (`<= tuning.maxCachedMeshes`).
  int get cachedMeshCount => _backend.cachedMeshCount;

  /// Total full-atlas texture allocations/uploads performed.
  int get fullAtlasUploadCount => _backend.fullAtlasUploadCount;

  /// Total incremental partial-row sub-uploads performed via [uploadAtlasDelta].
  int get deltaAtlasUploadCount => _backend.deltaAtlasUploadCount;

  /// Most recent physical framebuffer width in pixels.
  int get framebufferWidth => _backend.framebufferWidth;

  /// Most recent physical framebuffer height in pixels.
  int get framebufferHeight => _backend.framebufferHeight;

  /// Stages a complete baked [SlugAtlas] into GPU VRAM (`RGBA32F` curve texture
  /// + `RGBA8` band texture).
  void uploadAtlas(SlugAtlas atlas) => _backend.uploadAtlas(atlas);

  /// Uploads only the dirty curve and band row ranges recorded in [delta] from
  /// [atlas] (`copyBufferToTexture` / `texSubImage2D`), reallocating only when
  /// [SlugAtlasDelta.curveTextureResized] or [SlugAtlasDelta.bandTextureResized]
  /// is set.
  void uploadAtlasDelta(SlugAtlas atlas, SlugAtlasDelta delta) =>
      _backend.uploadAtlasDelta(atlas, delta);

  /// Incrementally bakes any uncached vector glyphs (and `COLRv0`/`COLRv1`
  /// sub-glyph contours) referenced by [layout] into this engine's internal
  /// [SlugAtlasAccumulator] and uploads the resulting [SlugAtlasDelta].
  ///
  /// Returns [SlugAtlasDelta.empty] when every glyph in [layout] is already
  /// present in VRAM.
  SlugAtlasDelta ensureLayoutBaked(
    SlugParagraphLayout layout, {
    int colorPaletteIndex = 0,
  }) => _backend.ensureLayoutBaked(
    layout,
    colorPaletteIndex: colorPaletteIndex,
  );

  /// Renders a single Slug typography layer into the next color-ring slot and
  /// returns a caller-owned [ui.Image] (which must be disposed immediately
  /// after `Canvas.drawImageRect`).
  ui.Image? renderFrame({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required SlugDeformer deformer,
    SlugParagraphLayout? layout,
    ui.Color inkColor = const ui.Color(0xFF1E1A16),
    int colorPaletteIndex = 0,
    ui.Offset contentOffset = ui.Offset.zero,
    ui.Color backgroundColor = const ui.Color(0x00000000),
    Object? meshCacheKey,
    SlugGlyphMotionModifier motion = const .none(),
    SlugTuning? tuning,
    SlugTelemetryController? telemetry,
  }) => _backend.renderFrame(
    logicalSize: logicalSize,
    devicePixelRatio: devicePixelRatio,
    deformer: deformer,
    layout: layout,
    inkColor: inkColor,
    colorPaletteIndex: colorPaletteIndex,
    contentOffset: contentOffset,
    backgroundColor: backgroundColor,
    meshCacheKey: meshCacheKey,
    motion: motion,
    tuning: tuning ?? this.tuning,
    telemetry: telemetry,
  );

  /// Renders an ordered back-to-front stack of [SlugLayer] surfaces in a single
  /// front-to-back stenciled GPU render pass.
  ///
  /// Opaque sheets (`SlugLayer.sheetColor` with full alpha) stamp disjoint
  /// hardware stencil bits from topmost to bottommost so occluded background
  /// pixels never execute `slug_text.frag`'s 16-band curve loops.
  ///
  /// Callers own the returned [ui.Image] handle and must dispose it immediately
  /// after `Canvas.drawImageRect`.
  ui.Image? renderLayers({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required List<SlugLayer> layers,
    ui.Color backgroundColor = const ui.Color(0x00000000),
    SlugTuning? tuning,
    SlugTelemetryController? telemetry,
  }) => _backend.renderLayers(
    logicalSize: logicalSize,
    devicePixelRatio: devicePixelRatio,
    layers: layers,
    backgroundColor: backgroundColor,
    tuning: tuning ?? this.tuning,
    telemetry: telemetry,
  );

  /// Releases GPU buffers, textures, and pipeline handles.
  void dispose() => _backend.dispose();
}
