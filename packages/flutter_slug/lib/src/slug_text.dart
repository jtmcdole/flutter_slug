import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_cache_overlay.dart';
import 'slug_camera.dart';
import 'slug_engine.dart';
import 'slug_layer.dart';
import 'slug_surface_hit.dart';
import 'slug_surface_target.dart';
import 'slug_text_style.dart';
import 'telemetry.dart';
import 'timeline_spans.dart';
import 'tuning.dart';

/// Declarative Flutter widget for pure-GPU Lengyel Slug vector typography.
///
/// Never calls `TextPainter`, `Paragraph`, or `Canvas.drawParagraph`.
/// Renders via [SlugEngine] (`flutter_gpu` on native, WebGL2 `OffscreenCanvas`
/// on Web) into a physical-pixel framebuffer, supports ring-isolated retained
/// surface caching ([SlugRenderPolicy.autoRetained] / `.aggressiveCache`),
/// deformed GPU selection highlights and carets, and deformer-aware ligature
/// hit-testing.
final class SlugText extends StatelessWidget {
  /// Creates a GPU vector text widget.
  ///
  /// Optionally pass a shared [engine] to reuse GPU shader pipelines, color
  /// ring textures, and multi-face Slug atlases across multiple widgets.
  const SlugText(
    this.text, {
    required this.style,
    this.deformer = const .flat(),
    this.motion = const .none(),
    this.tuning = .autoRetained,
    this.telemetry,
    this.engine,
    this.contentOffset = Offset.zero,
    this.selection,
    this.selectionColor = const Color(0x553B82F6),
    this.caretOffset,
    this.caretAffinity = .downstream,
    this.caretColor,
    this.caretWidth = 2.0,
    this.onTapDown,
    this.onPanUpdate,
    super.key,
  }) : assert(caretWidth > 0.0, 'caretWidth must be positive.');

  /// UTF-16 text string to shape via HarfBuzz and evaluate on the GPU.
  final String text;

  /// Font face/chain, size, color, OpenType variations, and layout features.
  final SlugTextStyle style;

  /// Surface geometry deformer evaluated analytically in the vertex shader.
  final SlugDeformer deformer;

  /// Orthogonal per-cluster motion modifier composed before [deformer].
  final SlugGlyphMotionModifier motion;

  /// Caching policy, band count, ring size, and debug overlay configuration.
  final SlugTuning tuning;

  /// Optional controller receiving per-frame [SlugFrameSample] telemetry.
  final SlugTelemetryController? telemetry;

  /// Optional caller-owned [SlugEngine] shared across sibling [SlugText]
  /// widgets. When omitted, the widget lazily creates and disposes its own
  /// engine instance.
  final SlugEngine? engine;

  /// Optional offset in logical pixels applied to laid-out glyphs inside the
  /// widget's surface bounds (useful for centered or padded 3D cards).
  final Offset contentOffset;

  /// Optional UTF-16 selection range rendered through `surface_math.glsl`
  /// right behind the glyph ink pass, including fractional ligature slices.
  final TextRange? selection;

  /// Fill color used for [selection] highlight boxes.
  final Color selectionColor;

  /// Optional UTF-16 caret offset rendered through `surface_math.glsl`.
  final int? caretOffset;

  /// Caret affinity at wrap or bidi run boundaries.
  final SlugTextAffinity caretAffinity;

  /// Optional color for the caret bar (defaults to `style.color`).
  final Color? caretColor;

  /// Width of the rendered caret bar in logical pixels (defaults to `2.0`).
  final double caretWidth;

  /// Optional tap-down hit-test callback reporting ligature-aware
  /// [SlugHitTestResult] coordinates (inverse-mapped through [deformer]).
  final ValueChanged<SlugHitTestResult>? onTapDown;

  /// Optional pointer-drag hit-test callback reporting ligature-aware
  /// [SlugHitTestResult] coordinates (inverse-mapped through [deformer]).
  final ValueChanged<SlugHitTestResult>? onPanUpdate;

  @override
  Widget build(BuildContext context) {
    return _SlugTextSurface(
      text: text,
      style: style,
      deformer: deformer,
      motion: motion,
      tuning: tuning,
      telemetry: telemetry,
      externalEngine: engine,
      contentOffset: contentOffset,
      selection: selection,
      selectionColor: selectionColor,
      caretOffset: caretOffset,
      caretAffinity: caretAffinity,
      caretColor: caretColor,
      caretWidth: caretWidth,
      onTapDown: onTapDown,
      onPanUpdate: onPanUpdate,
    );
  }
}

@immutable
final class _SlugTextRenderSignature {
  const _SlugTextRenderSignature({
    required this.engine,
    required this.layoutRevision,
    required this.inkColorArgb,
    required this.colorPaletteIndex,
    required this.contentOffset,
    required this.deformer,
    required this.motion,
    required this.tuning,
    required this.selection,
    required this.selectionColorArgb,
    required this.caretOffset,
    required this.caretAffinity,
    required this.caretColorArgb,
    required this.caretWidth,
    required this.size,
    required this.devicePixelRatio,
    required this.targetPhysicalWidth,
    required this.targetPhysicalHeight,
    required this.scaleKeyX,
    required this.scaleKeyY,
    required this.atlasEpoch,
  });

  final SlugEngine engine;
  final int layoutRevision;
  final int inkColorArgb;
  final int colorPaletteIndex;
  final Offset contentOffset;
  final SlugDeformer deformer;
  final SlugGlyphMotionModifier motion;
  final SlugTuning tuning;
  final TextRange? selection;
  final int selectionColorArgb;
  final int? caretOffset;
  final SlugTextAffinity caretAffinity;
  final int? caretColorArgb;
  final double caretWidth;
  final Size size;
  final double devicePixelRatio;
  final int targetPhysicalWidth;
  final int targetPhysicalHeight;
  final int scaleKeyX;
  final int scaleKeyY;
  final int atlasEpoch;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is _SlugTextRenderSignature &&
            identical(other.engine, engine) &&
            other.layoutRevision == layoutRevision &&
            other.inkColorArgb == inkColorArgb &&
            other.colorPaletteIndex == colorPaletteIndex &&
            other.contentOffset == contentOffset &&
            other.deformer == deformer &&
            other.motion == motion &&
            other.tuning == tuning &&
            other.selection == selection &&
            other.selectionColorArgb == selectionColorArgb &&
            other.caretOffset == caretOffset &&
            other.caretAffinity == caretAffinity &&
            other.caretColorArgb == caretColorArgb &&
            other.caretWidth == caretWidth &&
            other.size == size &&
            other.devicePixelRatio == devicePixelRatio &&
            other.targetPhysicalWidth == targetPhysicalWidth &&
            other.targetPhysicalHeight == targetPhysicalHeight &&
            other.scaleKeyX == scaleKeyX &&
            other.scaleKeyY == scaleKeyY &&
            other.atlasEpoch == atlasEpoch);
  }

  @override
  int get hashCode => Object.hash(
    identityHashCode(engine),
    layoutRevision,
    inkColorArgb,
    colorPaletteIndex,
    contentOffset,
    deformer,
    motion,
    tuning,
    selection,
    selectionColorArgb,
    caretOffset,
    caretAffinity,
    caretColorArgb,
    caretWidth,
    size,
    devicePixelRatio,
    Object.hash(targetPhysicalWidth, targetPhysicalHeight),
    scaleKeyX,
    scaleKeyY,
    atlasEpoch,
  );
}

final class _SlugRetainedSurfaceBox {
  ui.Image? image;
  SlugEngine? ownerEngine;
  _SlugTextRenderSignature? signature;
  SlugRenderPath? lastPresentedPath;

  void store({
    required ui.Image nextImage,
    required SlugEngine engine,
    required _SlugTextRenderSignature nextSignature,
  }) {
    invalidate();
    image = nextImage;
    ownerEngine = engine;
    signature = nextSignature;
  }

  void invalidate() {
    final old = image;
    final eng = ownerEngine;
    image = null;
    ownerEngine = null;
    signature = null;
    if (old != null) {
      if (eng != null) {
        eng.releaseRetainedImage(old);
      } else {
        old.dispose();
      }
    }
  }
}

final class _SlugTextSurface extends StatefulWidget {
  const _SlugTextSurface({
    required this.text,
    required this.style,
    required this.deformer,
    required this.motion,
    required this.tuning,
    required this.telemetry,
    required this.externalEngine,
    required this.contentOffset,
    required this.selection,
    required this.selectionColor,
    required this.caretOffset,
    required this.caretAffinity,
    required this.caretColor,
    required this.caretWidth,
    required this.onTapDown,
    required this.onPanUpdate,
  });

  final String text;
  final SlugTextStyle style;
  final SlugDeformer deformer;
  final SlugGlyphMotionModifier motion;
  final SlugTuning tuning;
  final SlugTelemetryController? telemetry;
  final SlugEngine? externalEngine;
  final Offset contentOffset;
  final TextRange? selection;
  final Color selectionColor;
  final int? caretOffset;
  final SlugTextAffinity caretAffinity;
  final Color? caretColor;
  final double caretWidth;
  final ValueChanged<SlugHitTestResult>? onTapDown;
  final ValueChanged<SlugHitTestResult>? onPanUpdate;

  @override
  State<_SlugTextSurface> createState() => _SlugTextSurfaceState();
}

final class _SlugTextSurfaceState extends State<_SlugTextSurface> {
  SlugEngine? _ownedEngine;
  bool _creatingOwnedEngine = false;

  SlugFontChain? _resolvedChain;
  List<SlugFontFace> _derivedFaces = const [];

  SlugParagraphLayout? _cachedLayout;
  double? _cachedMaxWidth;
  int _layoutRevision = 0;

  final _SlugRetainedSurfaceBox _retainedCache = _SlugRetainedSurfaceBox();

  SlugEngine? get _activeEngine => widget.externalEngine ?? _ownedEngine;

  @override
  void initState() {
    super.initState();
    _rebuildResolvedChain();
    _ensureEngine();
  }

  @override
  void didUpdateWidget(covariant _SlugTextSurface oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.externalEngine != widget.externalEngine) {
      _retainedCache.invalidate();
      if (widget.externalEngine != null) {
        _ownedEngine?.dispose();
        _ownedEngine = null;
      } else {
        _ensureEngine();
      }
    }

    final chainChanged =
        !_sameFontChain(oldWidget.style.fontChain, widget.style.fontChain) ||
        !listEquals(oldWidget.style.variations, widget.style.variations);
    if (chainChanged) {
      _disposeDerivedFaces();
      _rebuildResolvedChain();
      _cachedLayout = null;
      _retainedCache.invalidate();
    }

    if (oldWidget.text != widget.text ||
        oldWidget.style.fontSize != widget.style.fontSize ||
        oldWidget.style.features != widget.style.features ||
        oldWidget.style.lineHeight != widget.style.lineHeight ||
        oldWidget.style.letterSpacing != widget.style.letterSpacing ||
        oldWidget.style.textAlign != widget.style.textAlign ||
        oldWidget.style.firstLineIndent != widget.style.firstLineIndent) {
      _cachedLayout = null;
      _retainedCache.invalidate();
    }

    if (oldWidget.style.color != widget.style.color ||
        oldWidget.style.colorPaletteIndex != widget.style.colorPaletteIndex ||
        oldWidget.contentOffset != widget.contentOffset ||
        oldWidget.deformer != widget.deformer ||
        oldWidget.motion != widget.motion ||
        oldWidget.tuning != widget.tuning ||
        oldWidget.selection != widget.selection ||
        oldWidget.selectionColor != widget.selectionColor ||
        oldWidget.caretOffset != widget.caretOffset ||
        oldWidget.caretAffinity != widget.caretAffinity ||
        oldWidget.caretColor != widget.caretColor ||
        oldWidget.caretWidth != widget.caretWidth) {
      _retainedCache.invalidate();
    }
  }

  @override
  void dispose() {
    _retainedCache.invalidate();
    _disposeDerivedFaces();
    _ownedEngine?.dispose();
    _ownedEngine = null;
    super.dispose();
  }

  void _ensureEngine() {
    if (widget.externalEngine != null ||
        _ownedEngine != null ||
        _creatingOwnedEngine) {
      return;
    }
    _creatingOwnedEngine = true;
    unawaited(
      SlugEngine.create(tuning: widget.tuning).then((created) {
        _creatingOwnedEngine = false;
        if (!mounted || widget.externalEngine != null) {
          created.dispose();
          return;
        }
        setState(() {
          _ownedEngine = created;
        });
      }),
    );
  }

  void _rebuildResolvedChain() {
    final variations = widget.style.variations;
    if (variations.isEmpty) {
      _resolvedChain = widget.style.fontChain;
      _derivedFaces = const [];
      return;
    }
    final derived = <SlugFontFace>[];
    final faces = <SlugFontFace>[];
    for (final face in widget.style.fontChain.faces) {
      if (listEquals(face.variations, variations)) {
        faces.add(face);
      } else {
        final sibling = face.withVariations(variations);
        derived.add(sibling);
        faces.add(sibling);
      }
    }
    _derivedFaces = derived;
    _resolvedChain = SlugFontChain.fromFaces(faces);
  }

  void _disposeDerivedFaces() {
    for (final face in _derivedFaces) {
      face.dispose();
    }
    _derivedFaces = const [];
  }

  SlugParagraphLayout _layoutFor(double? maxWidth) {
    final existing = _cachedLayout;
    if (existing != null && _cachedMaxWidth == maxWidth) {
      return existing;
    }
    final layout = SlugTimelineSpans.traceSync(
      SlugTimelineSpans.shape,
      () => SlugTextLayout.layout(
        text: widget.text,
        fontChain: _resolvedChain!,
        fontSize: widget.style.fontSize,
        maxWidth: maxWidth,
        options: SlugShapingOptions(features: widget.style.features),
        lineHeight: widget.style.lineHeight,
        letterSpacing: widget.style.letterSpacing,
        textAlign: widget.style.textAlign,
        firstLineIndent: widget.style.firstLineIndent,
      ),
    );
    _cachedLayout = layout;
    _cachedMaxWidth = maxWidth;
    _layoutRevision++;
    return layout;
  }

  static bool _sameFontChain(SlugFontChain a, SlugFontChain b) {
    if (identical(a, b)) return true;
    final fa = a.faces;
    final fb = b.faces;
    if (fa.length != fb.length) return false;
    for (var i = 0; i < fa.length; i++) {
      if (fa[i].faceId != fb[i].faceId) return false;
    }
    return true;
  }

  SlugHitTestResult _hitTestPointer({
    required Offset localPosition,
    required Size surfaceSize,
    required SlugParagraphLayout layout,
  }) {
    final mapped = SlugSurfaceHitMapper.unprojectToLayout(
      pointerLocal: localPosition,
      logicalSize: surfaceSize,
      deformer: widget.deformer,
      contentOffset: widget.contentOffset,
    );
    return layout.hitTest(mapped.dx, mapped.dy);
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth =
            constraints.hasBoundedWidth &&
                constraints.maxWidth.isFinite &&
                constraints.maxWidth > 0.0
            ? math.max(1.0, constraints.maxWidth - widget.contentOffset.dx)
            : null;
        final layout = _layoutFor(maxWidth);

        final targetWidth = constraints.hasTightWidth
            ? constraints.maxWidth
            : (layout.width + widget.contentOffset.dx).ceilToDouble().clamp(
                constraints.minWidth,
                constraints.maxWidth,
              );
        final targetHeight = constraints.hasTightHeight
            ? constraints.maxHeight
            : (layout.height + widget.contentOffset.dy).ceilToDouble().clamp(
                constraints.minHeight,
                constraints.maxHeight,
              );

        final engine = _activeEngine;
        if (engine != null && !engine.isDisposed) {
          engine.ensureLayoutBaked(
            layout,
            colorPaletteIndex: widget.style.colorPaletteIndex,
          );
        }

        final width = targetWidth.isFinite && targetWidth > 0.0
            ? targetWidth
            : 1.0;
        final height = targetHeight.isFinite && targetHeight > 0.0
            ? targetHeight
            : 1.0;
        final surfaceSize = Size(width, height);

        Widget content = SizedBox(
          width: width,
          height: height,
          child: engine == null || engine.isDisposed
              ? const SizedBox.shrink()
              : SlugSurfacePaintBox(
                  delegate: _SlugTextPainter(
                    engine: engine,
                    layout: layout,
                    layoutRevision: _layoutRevision,
                    inkColor: widget.style.color,
                    colorPaletteIndex: widget.style.colorPaletteIndex,
                    contentOffset: widget.contentOffset,
                    deformer: widget.deformer,
                    motion: widget.motion,
                    tuning: widget.tuning,
                    telemetry: widget.telemetry,
                    devicePixelRatio: dpr,
                    selection: widget.selection,
                    selectionColor: widget.selectionColor,
                    caretOffset: widget.caretOffset,
                    caretAffinity: widget.caretAffinity,
                    caretColor: widget.caretColor,
                    caretWidth: widget.caretWidth,
                    retainedCache: _retainedCache,
                  ),
                ),
        );

        final onTapDown = widget.onTapDown;
        final onPanUpdate = widget.onPanUpdate;
        if (onTapDown != null || onPanUpdate != null) {
          content = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: onTapDown == null
                ? null
                : (details) => onTapDown(
                    _hitTestPointer(
                      localPosition: details.localPosition,
                      surfaceSize: surfaceSize,
                      layout: layout,
                    ),
                  ),
            onPanUpdate: onPanUpdate == null
                ? null
                : (details) => onPanUpdate(
                    _hitTestPointer(
                      localPosition: details.localPosition,
                      surfaceSize: surfaceSize,
                      layout: layout,
                    ),
                  ),
            child: content,
          );
        }

        return content;
      },
    );
  }
}

final class _SlugTextPainter extends SlugSurfacePaintDelegate {
  const _SlugTextPainter({
    required this.engine,
    required this.layout,
    required this.layoutRevision,
    required this.inkColor,
    required this.colorPaletteIndex,
    required this.contentOffset,
    required this.deformer,
    required this.motion,
    required this.tuning,
    required this.telemetry,
    required this.devicePixelRatio,
    required this.selection,
    required this.selectionColor,
    required this.caretOffset,
    required this.caretAffinity,
    required this.caretColor,
    required this.caretWidth,
    required this.retainedCache,
  });

  final SlugEngine engine;
  final SlugParagraphLayout layout;
  final int layoutRevision;
  final Color inkColor;
  final int colorPaletteIndex;
  final Offset contentOffset;
  final SlugDeformer deformer;
  final SlugGlyphMotionModifier motion;
  final SlugTuning tuning;
  final SlugTelemetryController? telemetry;
  final double devicePixelRatio;
  final TextRange? selection;
  final Color selectionColor;
  final int? caretOffset;
  final SlugTextAffinity caretAffinity;
  final Color? caretColor;
  final double caretWidth;
  final _SlugRetainedSurfaceBox retainedCache;

  bool get _canRetain => switch (tuning.renderPolicy) {
    .alwaysLiveVector => false,
    .autoRetained =>
      deformer is SlugFlatDeformer && motion is SlugStaticGlyphMotion,
    .aggressiveCache => true,
  };

  @override
  void paint(Canvas canvas, Size size, Matrix4 logicalToRoot) {
    if (size.width <= 0.0 || size.height <= 0.0 || engine.isDisposed) {
      return;
    }

    final metrics = SlugSurfaceMetrics.resolve(
      logicalSize: size,
      devicePixelRatio: devicePixelRatio,
      logicalToRoot: logicalToRoot,
    );
    final blitPaint = Paint()..filterQuality = metrics.filterQuality;

    final signature = _SlugTextRenderSignature(
      engine: engine,
      layoutRevision: layoutRevision,
      inkColorArgb: inkColor.toARGB32(),
      colorPaletteIndex: colorPaletteIndex,
      contentOffset: contentOffset,
      deformer: deformer,
      motion: motion,
      tuning: tuning,
      selection: selection,
      selectionColorArgb: selectionColor.toARGB32(),
      caretOffset: caretOffset,
      caretAffinity: caretAffinity,
      caretColorArgb: caretColor?.toARGB32(),
      caretWidth: caretWidth,
      size: size,
      devicePixelRatio: devicePixelRatio,
      targetPhysicalWidth: metrics.targetPhysicalWidth,
      targetPhysicalHeight: metrics.targetPhysicalHeight,
      scaleKeyX: metrics.scaleKeyX,
      scaleKeyY: metrics.scaleKeyY,
      atlasEpoch: engine.atlasEpoch,
    );

    final canRetain = _canRetain;
    final cachedImage = retainedCache.image;
    if (canRetain &&
        cachedImage != null &&
        retainedCache.signature == signature) {
      final sw = Stopwatch()..start();
      SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
        final src = Rect.fromLTWH(
          0.0,
          0.0,
          cachedImage.width.toDouble(),
          cachedImage.height.toDouble(),
        );
        canvas.drawImageRect(
          cachedImage,
          src,
          metrics.destinationRect,
          blitPaint,
        );
      });
      if (tuning.debugOverlay == .cacheStatus) {
        paintSlugCacheStatusOverlay(canvas, size, .retainedCache);
      }
      sw.stop();
      engine.recordRetainedCacheHit(
        framebufferWidth: cachedImage.width,
        framebufferHeight: cachedImage.height,
        cpuEncodeMs: sw.elapsedMicroseconds / 1000.0,
        telemetry: telemetry,
      );
      retainedCache.lastPresentedPath = .retainedCache;
      return;
    }

    // Cache miss or live policy: dispose any stale retained snapshot immediately.
    retainedCache.invalidate();

    // For .cacheStatus overlay, keep the rendered/retained surface clean and
    // draw the live-vs-retained indicator on the Canvas so promoting Frame 1
    // to Frame 2 flips cleanly from amber -> emerald with zero GPU redraws.
    final renderTuning = tuning.debugOverlay == .cacheStatus
        ? tuning.copyWith(debugOverlay: .none)
        : tuning;

    final ui.Image? rendered =
        metrics.renderLogicalSize == size &&
            metrics.renderCamera == const SlugCamera.identity()
        ? engine.renderFrame(
            logicalSize: size,
            devicePixelRatio: metrics.effectiveDevicePixelRatio,
            deformer: deformer,
            layout: layout,
            inkColor: inkColor,
            colorPaletteIndex: colorPaletteIndex,
            contentOffset: contentOffset,
            motion: motion,
            selection: selection,
            selectionColor: selectionColor,
            caretOffset: caretOffset,
            caretAffinity: caretAffinity,
            caretColor: caretColor,
            caretWidth: caretWidth,
            isolateOutput: canRetain,
            tuning: renderTuning,
            telemetry: telemetry,
          )
        : engine.renderLayers(
            logicalSize: metrics.renderLogicalSize,
            devicePixelRatio: metrics.effectiveDevicePixelRatio,
            layers: [
              SlugLayer(
                deformer: deformer,
                layout: layout,
                inkColor: inkColor,
                colorPaletteIndex: colorPaletteIndex,
                contentOffset: contentOffset,
                sheetRect: Offset.zero & size,
                motion: motion,
                selection: selection,
                selectionColor: selectionColor,
                caretOffset: caretOffset,
                caretAffinity: caretAffinity,
                caretColor: caretColor,
                caretWidth: caretWidth,
              ),
            ],
            isolateOutput: canRetain,
            camera: metrics.renderCamera,
            tuning: renderTuning,
            telemetry: telemetry,
          );
    if (rendered == null) {
      return;
    }
    final ui.Image image = rendered;

    if (canRetain) {
      retainedCache.store(
        nextImage: image,
        engine: engine,
        nextSignature: signature,
      );
      SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
        final src = Rect.fromLTWH(
          0.0,
          0.0,
          image.width.toDouble(),
          image.height.toDouble(),
        );
        canvas.drawImageRect(image, src, metrics.destinationRect, blitPaint);
      });
    } else {
      try {
        SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
          final src = Rect.fromLTWH(
            0.0,
            0.0,
            image.width.toDouble(),
            image.height.toDouble(),
          );
          canvas.drawImageRect(image, src, metrics.destinationRect, blitPaint);
        });
      } finally {
        // HARDWARE INVARIANT #3: Dispose transient ui.Image immediately after
        // Canvas.drawImageRect retains the engine DlImage synchronously.
        image.dispose();
      }
    }

    if (tuning.debugOverlay == .cacheStatus) {
      paintSlugCacheStatusOverlay(canvas, size, .liveVector);
    }
    retainedCache.lastPresentedPath = .liveVector;
  }

  @override
  bool shouldRepaint(covariant _SlugTextPainter oldDelegate) {
    if (telemetry != null && telemetry!.isCapturing) {
      return true;
    }
    if (tuning.debugOverlay == .cacheStatus &&
        _canRetain &&
        retainedCache.lastPresentedPath == .liveVector) {
      return true;
    }
    return oldDelegate.engine != engine ||
        oldDelegate.layoutRevision != layoutRevision ||
        oldDelegate.inkColor != inkColor ||
        oldDelegate.colorPaletteIndex != colorPaletteIndex ||
        oldDelegate.contentOffset != contentOffset ||
        oldDelegate.deformer != deformer ||
        oldDelegate.motion != motion ||
        oldDelegate.tuning != tuning ||
        oldDelegate.telemetry != telemetry ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.selection != selection ||
        oldDelegate.selectionColor != selectionColor ||
        oldDelegate.caretOffset != caretOffset ||
        oldDelegate.caretAffinity != caretAffinity ||
        oldDelegate.caretColor != caretColor ||
        oldDelegate.caretWidth != caretWidth;
  }
}
