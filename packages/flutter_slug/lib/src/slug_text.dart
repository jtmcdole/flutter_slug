import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_engine.dart';
import 'slug_text_style.dart';
import 'telemetry.dart';
import 'timeline_spans.dart';
import 'tuning.dart';

/// Declarative Flutter widget for pure-GPU Lengyel Slug vector typography.
///
/// Never calls `TextPainter`, `Paragraph`, or `Canvas.drawParagraph`.
/// Renders via [SlugEngine] (`flutter_gpu` on native, WebGL2 `OffscreenCanvas`
/// on Web) into a physical-pixel framebuffer and immediately disposes transient
/// `ui.Image` handles right after `Canvas.drawImageRect`.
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
    super.key,
  });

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
    );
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
  });

  final String text;
  final SlugTextStyle style;
  final SlugDeformer deformer;
  final SlugGlyphMotionModifier motion;
  final SlugTuning tuning;
  final SlugTelemetryController? telemetry;
  final SlugEngine? externalEngine;
  final Offset contentOffset;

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
    }

    if (oldWidget.text != widget.text ||
        oldWidget.style.fontSize != widget.style.fontSize ||
        oldWidget.style.features != widget.style.features ||
        oldWidget.style.lineHeight != widget.style.lineHeight ||
        oldWidget.style.letterSpacing != widget.style.letterSpacing) {
      _cachedLayout = null;
    }
  }

  @override
  void dispose() {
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
            : (layout.width + widget.contentOffset.dx)
                  .ceilToDouble()
                  .clamp(constraints.minWidth, constraints.maxWidth);
        final targetHeight = constraints.hasTightHeight
            ? constraints.maxHeight
            : (layout.height + widget.contentOffset.dy)
                  .ceilToDouble()
                  .clamp(constraints.minHeight, constraints.maxHeight);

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

        return SizedBox(
          width: width,
          height: height,
          child: engine == null || engine.isDisposed
              ? const SizedBox.shrink()
              : CustomPaint(
                  painter: _SlugTextPainter(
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
                  ),
                ),
        );
      },
    );
  }
}

final class _SlugTextPainter extends CustomPainter {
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

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0.0 || size.height <= 0.0 || engine.isDisposed) {
      return;
    }

    final image = engine.renderFrame(
      logicalSize: size,
      devicePixelRatio: devicePixelRatio,
      deformer: deformer,
      layout: layout,
      inkColor: inkColor,
      colorPaletteIndex: colorPaletteIndex,
      contentOffset: contentOffset,
      motion: motion,
      tuning: tuning,
      telemetry: telemetry,
    );
    if (image == null) {
      return;
    }

    try {
      SlugTimelineSpans.traceSync(SlugTimelineSpans.present, () {
        final src = Rect.fromLTWH(
          0.0,
          0.0,
          image.width.toDouble(),
          image.height.toDouble(),
        );
        final dst = Offset.zero & size;
        canvas.drawImageRect(
          image,
          src,
          dst,
          Paint()..filterQuality = FilterQuality.none,
        );
      });
    } finally {
      // HARDWARE INVARIANT #3: Dispose transient ui.Image immediately after
      // Canvas.drawImageRect retains the engine DlImage synchronously.
      image.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _SlugTextPainter oldDelegate) {
    return oldDelegate.engine != engine ||
        oldDelegate.layoutRevision != layoutRevision ||
        oldDelegate.inkColor != inkColor ||
        oldDelegate.colorPaletteIndex != colorPaletteIndex ||
        oldDelegate.contentOffset != contentOffset ||
        oldDelegate.deformer != deformer ||
        oldDelegate.motion != motion ||
        oldDelegate.tuning != tuning ||
        oldDelegate.telemetry != telemetry ||
        oldDelegate.devicePixelRatio != devicePixelRatio;
  }
}
