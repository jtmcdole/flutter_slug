import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_cache_overlay.dart';
import 'slug_camera.dart';
import 'slug_engine.dart';
import 'slug_layer.dart';
import 'slug_surface_target.dart';
import 'telemetry.dart';
import 'timeline_spans.dart';
import 'tuning.dart';

/// Declarative multi-layer GPU vector typography scene compositing an ordered
/// back-to-front stack of [SlugLayer] surfaces in a single hardware-stenciled
/// render pass.
///
/// Honors [SlugTuning.renderPolicy] with ring-isolated retained snapshots
/// (`autoRetained`, `alwaysLiveVector`, `aggressiveCache`) and immediate
/// disposal of transient `ui.Image` handles (Hardware Invariant #3).
final class SlugScene extends StatefulWidget {
  /// Creates a multi-layer GPU vector typography scene widget.
  SlugScene({
    required List<SlugLayer> layers,
    this.backgroundColor = const Color(0x00000000),
    this.camera = const .identity(),
    this.tuning = .autoRetained,
    this.telemetry,
    this.engine,
    super.key,
  }) : layers = List<SlugLayer>.unmodifiable(layers);

  /// Ordered back-to-front stack of composited [SlugLayer] surfaces.
  final List<SlugLayer> layers;

  /// Clear color behind all layers in this scene.
  final Color backgroundColor;

  /// Optional camera zoom and focus center applied directly in vertex shaders.
  final SlugCamera camera;

  /// Caching policy, band count, ring size, and debug overlay configuration.
  final SlugTuning tuning;

  /// Optional controller receiving per-frame [SlugFrameSample] telemetry.
  final SlugTelemetryController? telemetry;

  /// Optional caller-owned [SlugEngine]. When omitted, the scene lazily creates
  /// and disposes its own engine instance.
  final SlugEngine? engine;

  @override
  State<SlugScene> createState() => _SlugSceneState();
}

final class _SlugSceneRetainedBox {
  ui.Image? image;
  SlugEngine? ownerEngine;
  List<SlugLayer>? layers;
  Color? backgroundColor;
  SlugCamera? camera;
  SlugTuning? tuning;
  Size? size;
  double? dpr;
  int? targetPhysicalWidth;
  int? targetPhysicalHeight;
  int? scaleKeyX;
  int? scaleKeyY;
  int? atlasEpoch;
  SlugRenderPath? lastPresentedPath;

  void store({
    required ui.Image nextImage,
    required SlugEngine engine,
    required List<SlugLayer> nextLayers,
    required Color nextBackgroundColor,
    required SlugCamera nextCamera,
    required SlugTuning nextTuning,
    required Size nextSize,
    required double nextDpr,
    required int nextTargetPhysicalWidth,
    required int nextTargetPhysicalHeight,
    required int nextScaleKeyX,
    required int nextScaleKeyY,
    required int nextEpoch,
  }) {
    invalidate();
    image = nextImage;
    ownerEngine = engine;
    layers = nextLayers;
    backgroundColor = nextBackgroundColor;
    camera = nextCamera;
    tuning = nextTuning;
    size = nextSize;
    dpr = nextDpr;
    targetPhysicalWidth = nextTargetPhysicalWidth;
    targetPhysicalHeight = nextTargetPhysicalHeight;
    scaleKeyX = nextScaleKeyX;
    scaleKeyY = nextScaleKeyY;
    atlasEpoch = nextEpoch;
  }

  void invalidate() {
    final old = image;
    final eng = ownerEngine;
    image = null;
    ownerEngine = null;
    layers = null;
    backgroundColor = null;
    camera = null;
    tuning = null;
    size = null;
    dpr = null;
    targetPhysicalWidth = null;
    targetPhysicalHeight = null;
    scaleKeyX = null;
    scaleKeyY = null;
    atlasEpoch = null;
    if (old != null) {
      if (eng != null) {
        eng.releaseRetainedImage(old);
      } else {
        old.dispose();
      }
    }
  }
}

final class _SlugSceneState extends State<SlugScene> {
  SlugEngine? _ownedEngine;
  bool _creatingOwnedEngine = false;
  final _SlugSceneRetainedBox _retainedCache = _SlugSceneRetainedBox();

  SlugEngine? get _activeEngine => widget.engine ?? _ownedEngine;

  @override
  void initState() {
    super.initState();
    _ensureEngine();
  }

  @override
  void didUpdateWidget(covariant SlugScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      _retainedCache.invalidate();
      if (widget.engine != null) {
        _ownedEngine?.dispose();
        _ownedEngine = null;
      } else {
        _ensureEngine();
      }
    }
    if (oldWidget.backgroundColor != widget.backgroundColor ||
        oldWidget.camera != widget.camera ||
        oldWidget.tuning != widget.tuning ||
        !_layersEqual(oldWidget.layers, widget.layers)) {
      _retainedCache.invalidate();
    }
  }

  @override
  void dispose() {
    _retainedCache.invalidate();
    _ownedEngine?.dispose();
    _ownedEngine = null;
    super.dispose();
  }

  void _ensureEngine() {
    if (widget.engine != null || _ownedEngine != null || _creatingOwnedEngine) {
      return;
    }
    _creatingOwnedEngine = true;
    unawaited(
      SlugEngine.create(tuning: widget.tuning).then((created) {
        _creatingOwnedEngine = false;
        if (!mounted || widget.engine != null) {
          created.dispose();
          return;
        }
        setState(() {
          _ownedEngine = created;
        });
      }),
    );
  }

  static bool _layersEqual(List<SlugLayer> a, List<SlugLayer> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.deformer != y.deformer ||
          !identical(x.layout, y.layout) ||
          x.inkColor != y.inkColor ||
          x.colorPaletteIndex != y.colorPaletteIndex ||
          x.contentOffset != y.contentOffset ||
          !identical(x.versoLayout, y.versoLayout) ||
          x.versoInkColor != y.versoInkColor ||
          x.sheetColor != y.sheetColor ||
          x.backSheetColor != y.backSheetColor ||
          x.sheetRect != y.sheetRect ||
          x.sheetCornerRadius != y.sheetCornerRadius ||
          x.sheetBorderWidth != y.sheetBorderWidth ||
          x.sheetBorderColor != y.sheetBorderColor ||
          x.meshCacheKey != y.meshCacheKey ||
          x.versoMeshCacheKey != y.versoMeshCacheKey ||
          x.motion != y.motion ||
          x.receiveDropShadow != y.receiveDropShadow ||
          x.spreadSide != y.spreadSide ||
          x.gutterShadowStrength != y.gutterShadowStrength ||
          x.paperGrainIntensity != y.paperGrainIntensity ||
          x.selection != y.selection ||
          x.selectionColor != y.selectionColor ||
          x.caretOffset != y.caretOffset ||
          x.caretAffinity != y.caretAffinity ||
          x.caretColor != y.caretColor ||
          x.caretWidth != y.caretWidth) {
        return false;
      }
    }
    return true;
  }

  static Size _computeFallbackBounds(List<SlugLayer> layers) {
    var maxW = 0.0;
    var maxH = 0.0;
    for (final layer in layers) {
      if (layer.sheetRect case final rect?) {
        if (rect.right.isFinite) maxW = math.max(maxW, rect.right);
        if (rect.bottom.isFinite) maxH = math.max(maxH, rect.bottom);
      }
      if (layer.layout case final layout?) {
        final w = layer.contentOffset.dx + layout.width;
        final h = layer.contentOffset.dy + layout.height;
        if (w.isFinite) maxW = math.max(maxW, w);
        if (h.isFinite) maxH = math.max(maxH, h);
      }
      if (layer.versoLayout case final verso?) {
        final w = layer.contentOffset.dx + verso.width;
        final h = layer.contentOffset.dy + verso.height;
        if (w.isFinite) maxW = math.max(maxW, w);
        if (h.isFinite) maxH = math.max(maxH, h);
      }
    }
    return Size(maxW.ceilToDouble(), maxH.ceilToDouble());
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final engine = _activeEngine;
    if (engine != null && !engine.isDisposed) {
      for (final layer in widget.layers) {
        if (layer.layout case final layout?) {
          engine.ensureLayoutBaked(
            layout,
            colorPaletteIndex: layer.colorPaletteIndex,
          );
        }
        if (layer.versoLayout case final verso?) {
          engine.ensureLayoutBaked(
            verso,
            colorPaletteIndex: layer.colorPaletteIndex,
          );
        }
      }
    }

    final fallbackSize = _computeFallbackBounds(widget.layers);
    if (engine == null || engine.isDisposed) {
      return SlugSurfacePaintBox(
        delegate: const _EmptySlugScenePainter(),
        expandToBoundedConstraints: true,
        fallbackSize: fallbackSize,
      );
    }

    return SlugSurfacePaintBox(
      expandToBoundedConstraints: true,
      fallbackSize: fallbackSize,
      delegate: _SlugScenePainter(
        engine: engine,
        layers: widget.layers,
        backgroundColor: widget.backgroundColor,
        camera: widget.camera,
        tuning: widget.tuning,
        telemetry: widget.telemetry,
        devicePixelRatio: dpr,
        retainedCache: _retainedCache,
      ),
    );
  }
}

final class _EmptySlugScenePainter extends SlugSurfacePaintDelegate {
  const _EmptySlugScenePainter();

  @override
  void paint(Canvas canvas, Size size, Matrix4 logicalToRoot) {}

  @override
  bool shouldRepaint(covariant _EmptySlugScenePainter oldDelegate) => false;
}

final class _SlugScenePainter extends SlugSurfacePaintDelegate {
  const _SlugScenePainter({
    required this.engine,
    required this.layers,
    required this.backgroundColor,
    required this.camera,
    required this.tuning,
    required this.telemetry,
    required this.devicePixelRatio,
    required this.retainedCache,
  });

  final SlugEngine engine;
  final List<SlugLayer> layers;
  final Color backgroundColor;
  final SlugCamera camera;
  final SlugTuning tuning;
  final SlugTelemetryController? telemetry;
  final double devicePixelRatio;
  final _SlugSceneRetainedBox retainedCache;

  bool get _canRetain => switch (tuning.renderPolicy) {
    .alwaysLiveVector => false,
    .autoRetained => layers.every(
      (l) =>
          l.deformer is SlugFlatDeformer && l.motion is SlugStaticGlyphMotion,
    ),
    .aggressiveCache => true,
  };

  List<SlugLayer> _resolveRenderLayers(Size widgetSize, Size renderSize) {
    if (renderSize == widgetSize || !layers.any((l) => l.sheetRect == null)) {
      return layers;
    }
    final defaultRect = Offset.zero & widgetSize;
    return [
      for (final l in layers)
        if (l.sheetRect != null)
          l
        else
          SlugLayer(
            deformer: l.deformer,
            layout: l.layout,
            inkColor: l.inkColor,
            colorPaletteIndex: l.colorPaletteIndex,
            contentOffset: l.contentOffset,
            versoLayout: l.versoLayout,
            versoInkColor: l.versoInkColor,
            sheetColor: l.sheetColor,
            backSheetColor: l.backSheetColor,
            sheetRect: defaultRect,
            sheetCornerRadius: l.sheetCornerRadius,
            sheetBorderWidth: l.sheetBorderWidth,
            sheetBorderColor: l.sheetBorderColor,
            meshCacheKey: l.meshCacheKey,
            versoMeshCacheKey: l.versoMeshCacheKey,
            motion: l.motion,
            receiveDropShadow: l.receiveDropShadow,
            spreadSide: l.spreadSide,
            gutterShadowStrength: l.gutterShadowStrength,
            paperGrainIntensity: l.paperGrainIntensity,
            selection: l.selection,
            selectionColor: l.selectionColor,
            caretOffset: l.caretOffset,
            caretAffinity: l.caretAffinity,
            caretColor: l.caretColor,
            caretWidth: l.caretWidth,
          ),
    ];
  }

  @override
  void paint(Canvas canvas, Size size, Matrix4 logicalToRoot) {
    if (size.width <= 0.0 || size.height <= 0.0 || engine.isDisposed) {
      return;
    }

    final metrics = SlugSurfaceMetrics.resolve(
      logicalSize: size,
      devicePixelRatio: devicePixelRatio,
      logicalToRoot: logicalToRoot,
      camera: camera,
    );
    final canRetain = _canRetain;
    final cached = retainedCache.image;
    final blitPaint = Paint()..filterQuality = metrics.filterQuality;

    if (canRetain &&
        cached != null &&
        identical(retainedCache.ownerEngine, engine) &&
        retainedCache.layers != null &&
        _SlugSceneState._layersEqual(retainedCache.layers!, layers) &&
        retainedCache.backgroundColor == backgroundColor &&
        retainedCache.camera == camera &&
        retainedCache.tuning == tuning &&
        retainedCache.size == size &&
        retainedCache.dpr == devicePixelRatio &&
        retainedCache.targetPhysicalWidth == metrics.targetPhysicalWidth &&
        retainedCache.targetPhysicalHeight == metrics.targetPhysicalHeight &&
        retainedCache.scaleKeyX == metrics.scaleKeyX &&
        retainedCache.scaleKeyY == metrics.scaleKeyY &&
        retainedCache.atlasEpoch == engine.atlasEpoch) {
      final sw = Stopwatch()..start();
      SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
        canvas.drawImageRect(
          cached,
          Rect.fromLTWH(
            0.0,
            0.0,
            cached.width.toDouble(),
            cached.height.toDouble(),
          ),
          metrics.destinationRect,
          blitPaint,
        );
      });
      if (tuning.debugOverlay == .cacheStatus) {
        paintSlugCacheStatusOverlay(canvas, size, .retainedCache);
      }
      sw.stop();
      engine.recordRetainedCacheHit(
        framebufferWidth: cached.width,
        framebufferHeight: cached.height,
        cpuEncodeMs: sw.elapsedMicroseconds / 1000.0,
        telemetry: telemetry,
      );
      retainedCache.lastPresentedPath = .retainedCache;
      return;
    }

    retainedCache.invalidate();

    final renderTuning = tuning.debugOverlay == .cacheStatus
        ? tuning.copyWith(debugOverlay: .none)
        : tuning;
    final renderLayers = _resolveRenderLayers(size, metrics.renderLogicalSize);

    final image = engine.renderLayers(
      logicalSize: metrics.renderLogicalSize,
      devicePixelRatio: metrics.effectiveDevicePixelRatio,
      layers: renderLayers,
      backgroundColor: backgroundColor,
      isolateOutput: canRetain,
      camera: metrics.renderCamera,
      tuning: renderTuning,
      telemetry: telemetry,
    );
    if (image == null) return;

    if (canRetain) {
      retainedCache.store(
        nextImage: image,
        engine: engine,
        nextLayers: layers,
        nextBackgroundColor: backgroundColor,
        nextCamera: camera,
        nextTuning: tuning,
        nextSize: size,
        nextDpr: devicePixelRatio,
        nextTargetPhysicalWidth: metrics.targetPhysicalWidth,
        nextTargetPhysicalHeight: metrics.targetPhysicalHeight,
        nextScaleKeyX: metrics.scaleKeyX,
        nextScaleKeyY: metrics.scaleKeyY,
        nextEpoch: engine.atlasEpoch,
      );
      SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(
            0.0,
            0.0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          metrics.destinationRect,
          blitPaint,
        );
      });
    } else {
      try {
        SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
          canvas.drawImageRect(
            image,
            Rect.fromLTWH(
              0.0,
              0.0,
              image.width.toDouble(),
              image.height.toDouble(),
            ),
            metrics.destinationRect,
            blitPaint,
          );
        });
      } finally {
        image.dispose();
      }
    }

    if (tuning.debugOverlay == .cacheStatus) {
      paintSlugCacheStatusOverlay(canvas, size, .liveVector);
    }
    retainedCache.lastPresentedPath = .liveVector;
  }

  @override
  bool shouldRepaint(covariant _SlugScenePainter oldDelegate) {
    if (telemetry != null && telemetry!.isCapturing) {
      return true;
    }
    if (tuning.debugOverlay == .cacheStatus &&
        _canRetain &&
        retainedCache.lastPresentedPath == .liveVector) {
      return true;
    }
    return oldDelegate.engine != engine ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.camera != camera ||
        oldDelegate.tuning != tuning ||
        oldDelegate.telemetry != telemetry ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        !_SlugSceneState._layersEqual(oldDelegate.layers, layers);
  }
}
