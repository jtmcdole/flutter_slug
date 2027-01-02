/// @docImport 'slug_scene.dart';
/// @docImport 'slug_text.dart';
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'slug_camera.dart';

/// Resolved physical backing resolution, snapped destination rect, adjusted
/// camera, and filter quality for painting a [SlugScene] or [SlugText] surface.
///
/// Accounts for cumulative ancestor widget transforms (`FittedBox`,
/// `Transform.scale`, `InteractiveViewer`, etc.) via `RenderBox.getTransformTo`
/// without introducing layout/paint feedback loops, caps backing dimensions to
/// [maxBackingDimension] (`4096`), and aligns axis-aligned surfaces 1:1 with
/// the physical pixel grid to prevent sub-pixel blur and nearest-neighbor
/// column/row skipping.
@immutable
final class SlugSurfaceMetrics {
  /// Creates a resolved surface target descriptor.
  const SlugSurfaceMetrics({
    required this.logicalSize,
    required this.devicePixelRatio,
    required this.ancestorScaleX,
    required this.ancestorScaleY,
    required this.scaleKeyX,
    required this.scaleKeyY,
    required this.effectiveDevicePixelRatio,
    required this.targetPhysicalWidth,
    required this.targetPhysicalHeight,
    required this.renderLogicalSize,
    required this.renderCamera,
    required this.destinationRect,
    required this.filterQuality,
    required this.isPixelSnapped,
    required this.isCapped,
  });

  /// Maximum single-axis physical backing texture dimension (`4096`) used when
  /// scaling up for ancestor transforms or ultra-high-DPI surfaces.
  static const int maxBackingDimension = 4096;

  /// Original widget logical size.
  final ui.Size logicalSize;

  /// Raw `MediaQuery` device pixel ratio.
  final double devicePixelRatio;

  /// Cumulative X scale factor from widget-local space to root logical space.
  final double ancestorScaleX;

  /// Cumulative Y scale factor from widget-local space to root logical space.
  final double ancestorScaleY;

  /// Quantized X scale key (`(ancestorScaleX * 1000).round()`) for cache keys.
  final int scaleKeyX;

  /// Quantized Y scale key (`(ancestorScaleY * 1000).round()`) for cache keys.
  final int scaleKeyY;

  /// Effective pixel ratio passed to `SlugEngine` (incorporating ancestor scale
  /// and clamped by [maxBackingDimension]).
  final double effectiveDevicePixelRatio;

  /// Exact target physical framebuffer width in pixels.
  final int targetPhysicalWidth;

  /// Exact target physical framebuffer height in pixels.
  final int targetPhysicalHeight;

  /// Logical viewport size passed to `SlugEngine` so
  /// `renderLogicalSize * effectiveDevicePixelRatio` matches the integer
  /// physical framebuffer dimensions 1:1.
  final ui.Size renderLogicalSize;

  /// Camera adjusted for any sub-pixel padding between [logicalSize] and
  /// [renderLogicalSize] so local `(0, 0)` stays anchored to texel `(0, 0)`.
  final SlugCamera renderCamera;

  /// Destination rectangle in local widget coordinates passed to
  /// `Canvas.drawImageRect`.
  final ui.Rect destinationRect;

  /// Hardware sampling filter used when blitting the rendered GPU texture.
  final ui.FilterQuality filterQuality;

  /// Whether [destinationRect] and [renderLogicalSize] align 1:1 with integer
  /// physical monitor pixels.
  final bool isPixelSnapped;

  /// Whether backing resolution was clamped by [maxBackingDimension].
  final bool isCapped;

  /// Resolves physical target dimensions and blit alignment from [logicalSize],
  /// [devicePixelRatio], and the widget's cumulative [logicalToRoot] transform.
  factory SlugSurfaceMetrics.resolve({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required Matrix4 logicalToRoot,
    SlugCamera camera = const .identity(),
    int maxTextureDimension = maxBackingDimension,
  }) {
    final safeDpr = devicePixelRatio.isFinite && devicePixelRatio > 0.0
        ? devicePixelRatio
        : 1.0;
    final m = logicalToRoot.storage;

    final rawScaleX = math.sqrt(m[0] * m[0] + m[1] * m[1]);
    final rawScaleY = math.sqrt(m[4] * m[4] + m[5] * m[5]);
    final scaleX = rawScaleX.isFinite && rawScaleX > 1e-4 ? rawScaleX : 1.0;
    final scaleY = rawScaleY.isFinite && rawScaleY > 1e-4 ? rawScaleY : 1.0;
    final scaleKeyX = (scaleX * 1000.0).round();
    final scaleKeyY = (scaleY * 1000.0).round();

    final isAxisAligned =
        m[0].isFinite &&
        m[5].isFinite &&
        m[12].isFinite &&
        m[13].isFinite &&
        m[0] > 1e-4 &&
        m[5] > 1e-4 &&
        m[1].abs() < 1e-5 &&
        m[4].abs() < 1e-5 &&
        m[3].abs() < 1e-5 &&
        m[7].abs() < 1e-5 &&
        m[11].abs() < 1e-5 &&
        (m[15] - 1.0).abs() < 1e-5;
    final isUniformScale =
        (scaleX - scaleY).abs() <= 1e-4 * math.max(scaleX, scaleY);

    final maxScale = math.max(scaleX, scaleY);
    final uncappedDpr = safeDpr * maxScale;
    final rawMaxW = logicalSize.width * uncappedDpr;
    final rawMaxH = logicalSize.height * uncappedDpr;
    final maxDim = maxTextureDimension.toDouble();

    final exceedsCap = rawMaxW > maxDim + 1e-4 || rawMaxH > maxDim + 1e-4;
    if (exceedsCap) {
      final capRatio = math.min(maxDim / rawMaxW, maxDim / rawMaxH);
      final cappedDpr = math.max(1e-3, uncappedDpr * capRatio);
      final physW = math.max(
        1,
        math.min(
          maxTextureDimension,
          (logicalSize.width * cappedDpr - 1e-6).ceil(),
        ),
      );
      final physH = math.max(
        1,
        math.min(
          maxTextureDimension,
          (logicalSize.height * cappedDpr - 1e-6).ceil(),
        ),
      );
      return SlugSurfaceMetrics(
        logicalSize: logicalSize,
        devicePixelRatio: safeDpr,
        ancestorScaleX: scaleX,
        ancestorScaleY: scaleY,
        scaleKeyX: scaleKeyX,
        scaleKeyY: scaleKeyY,
        effectiveDevicePixelRatio: cappedDpr,
        targetPhysicalWidth: physW,
        targetPhysicalHeight: physH,
        renderLogicalSize: logicalSize,
        renderCamera: camera,
        destinationRect: ui.Offset.zero & logicalSize,
        filterQuality: ui.FilterQuality.low,
        isPixelSnapped: false,
        isCapped: true,
      );
    }

    if (isAxisAligned && isUniformScale) {
      final effScale = safeDpr * scaleX;
      final physW = math.max(1, (logicalSize.width * effScale - 1e-4).ceil());
      final physH = math.max(1, (logicalSize.height * effScale - 1e-4).ceil());

      if (physW <= maxTextureDimension && physH <= maxTextureDimension) {
        final renderW = physW / effScale;
        final renderH = physH / effScale;
        final deltaW = renderW - logicalSize.width;
        final deltaH = renderH - logicalSize.height;
        final exactSize = deltaW.abs() < 1e-6 && deltaH.abs() < 1e-6;

        final renderLogicalSize = exactSize
            ? logicalSize
            : ui.Size(renderW, renderH);
        final SlugCamera renderCamera;
        if (exactSize) {
          renderCamera = camera;
        } else {
          final origCenter = camera.resolveCenter(logicalSize);
          renderCamera = SlugCamera(
            zoom: camera.zoom,
            center: ui.Offset(
              origCenter.dx + (deltaW * 0.5) / camera.zoom,
              origCenter.dy + (deltaH * 0.5) / camera.zoom,
            ),
          );
        }

        final physLeft = m[12] * safeDpr;
        final physTop = m[13] * safeDpr;
        final snapDeltaLeft = physLeft.roundToDouble() - physLeft;
        final snapDeltaTop = physTop.roundToDouble() - physTop;
        final dstLeft = snapDeltaLeft.abs() < 1e-5
            ? 0.0
            : snapDeltaLeft / effScale;
        final dstTop = snapDeltaTop.abs() < 1e-5
            ? 0.0
            : snapDeltaTop / effScale;

        final dstRect = (dstLeft == 0.0 && dstTop == 0.0 && exactSize)
            ? (ui.Offset.zero & logicalSize)
            : ui.Rect.fromLTWH(
                dstLeft,
                dstTop,
                renderLogicalSize.width,
                renderLogicalSize.height,
              );

        return SlugSurfaceMetrics(
          logicalSize: logicalSize,
          devicePixelRatio: safeDpr,
          ancestorScaleX: scaleX,
          ancestorScaleY: scaleY,
          scaleKeyX: scaleKeyX,
          scaleKeyY: scaleKeyY,
          effectiveDevicePixelRatio: effScale,
          targetPhysicalWidth: physW,
          targetPhysicalHeight: physH,
          renderLogicalSize: renderLogicalSize,
          renderCamera: renderCamera,
          destinationRect: dstRect,
          filterQuality: ui.FilterQuality.none,
          isPixelSnapped: true,
          isCapped: false,
        );
      }
    }

    // Rotated, skewed, perspective, or anisotropic ancestor transform:
    // render at boosted DPR and composite with smooth hardware bilinear filter.
    final physW = math.max(
      1,
      math.min(
        maxTextureDimension,
        (logicalSize.width * uncappedDpr - 1e-6).ceil(),
      ),
    );
    final physH = math.max(
      1,
      math.min(
        maxTextureDimension,
        (logicalSize.height * uncappedDpr - 1e-6).ceil(),
      ),
    );
    return SlugSurfaceMetrics(
      logicalSize: logicalSize,
      devicePixelRatio: safeDpr,
      ancestorScaleX: scaleX,
      ancestorScaleY: scaleY,
      scaleKeyX: scaleKeyX,
      scaleKeyY: scaleKeyY,
      effectiveDevicePixelRatio: uncappedDpr,
      targetPhysicalWidth: physW,
      targetPhysicalHeight: physH,
      renderLogicalSize: logicalSize,
      renderCamera: camera,
      destinationRect: ui.Offset.zero & logicalSize,
      filterQuality: ui.FilterQuality.low,
      isPixelSnapped: false,
      isCapped: false,
    );
  }
}

/// Paint delegate for [SlugSurfacePaintBox] receiving the widget's exact
/// cumulative `logicalToRoot` transform alongside `canvas` and `size`.
abstract class SlugSurfacePaintDelegate {
  /// Creates a surface paint delegate.
  const SlugSurfacePaintDelegate();

  /// Paints the GPU surface into [canvas] with widget bounds [size] and
  /// cumulative `RenderBox.getTransformTo(null)` matrix [logicalToRoot].
  void paint(ui.Canvas canvas, ui.Size size, Matrix4 logicalToRoot);

  /// Whether updating from [oldDelegate] requires a repaint.
  bool shouldRepaint(covariant SlugSurfacePaintDelegate oldDelegate);
}

/// Lightweight [LeafRenderObjectWidget] matching `CustomPaint`'s sizing and
/// hit-testing contract while supplying `RenderBox.getTransformTo(null)` at
/// paint time without layout/paint feedback loops.
final class SlugSurfacePaintBox extends LeafRenderObjectWidget {
  /// Creates a Slug GPU paint surface.
  ///
  /// When [expandToBoundedConstraints] is `true`, each bounded constraint axis
  /// expands to `constraints.maxWidth` / `constraints.maxHeight` while any
  /// unbounded axis falls back to [fallbackSize] (or the constraint minimum),
  /// never producing an infinite size.
  const SlugSurfacePaintBox({
    required this.delegate,
    this.expandToBoundedConstraints = false,
    this.fallbackSize = ui.Size.zero,
    super.key,
  });

  /// Delegate executing GPU rendering and retained-cache blitting.
  final SlugSurfacePaintDelegate delegate;

  /// Whether bounded constraint axes expand to fill available space by default.
  final bool expandToBoundedConstraints;

  /// Finite content-derived fallback size used along unbounded constraint axes.
  final ui.Size fallbackSize;

  @override
  RenderSlugSurfacePaintBox createRenderObject(BuildContext context) =>
      RenderSlugSurfacePaintBox(
        delegate: delegate,
        expandToBoundedConstraints: expandToBoundedConstraints,
        fallbackSize: fallbackSize,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderSlugSurfacePaintBox renderObject,
  ) {
    renderObject
      ..delegate = delegate
      ..expandToBoundedConstraints = expandToBoundedConstraints
      ..fallbackSize = fallbackSize;
  }
}

/// Render object backing [SlugSurfacePaintBox].
final class RenderSlugSurfacePaintBox extends RenderBox {
  /// Creates a Slug GPU paint render box.
  RenderSlugSurfacePaintBox({
    required SlugSurfacePaintDelegate delegate,
    bool expandToBoundedConstraints = false,
    ui.Size fallbackSize = ui.Size.zero,
  }) : _delegate = delegate,
       _expandToBoundedConstraints = expandToBoundedConstraints,
       _fallbackSize = fallbackSize;

  SlugSurfacePaintDelegate _delegate;
  bool _expandToBoundedConstraints;
  ui.Size _fallbackSize;

  set delegate(SlugSurfacePaintDelegate next) {
    if (identical(_delegate, next)) return;
    final prev = _delegate;
    _delegate = next;
    if (next.shouldRepaint(prev)) {
      markNeedsPaint();
    }
  }

  set expandToBoundedConstraints(bool value) {
    if (_expandToBoundedConstraints == value) return;
    _expandToBoundedConstraints = value;
    markNeedsLayout();
  }

  set fallbackSize(ui.Size value) {
    if (_fallbackSize == value) return;
    _fallbackSize = value;
    if (_expandToBoundedConstraints) {
      markNeedsLayout();
    }
  }

  @override
  bool hitTestSelf(ui.Offset position) => true;

  @override
  double computeMinIntrinsicWidth(double height) =>
      _fallbackSize.width.isFinite && _fallbackSize.width > 0.0
      ? _fallbackSize.width
      : 0.0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      computeMinIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _fallbackSize.height.isFinite && _fallbackSize.height > 0.0
      ? _fallbackSize.height
      : 0.0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  ui.Size computeDryLayout(covariant BoxConstraints constraints) {
    if (!_expandToBoundedConstraints) {
      return constraints.constrain(ui.Size.zero);
    }
    final fallbackW = _fallbackSize.width.isFinite && _fallbackSize.width > 0.0
        ? _fallbackSize.width
        : 0.0;
    final fallbackH =
        _fallbackSize.height.isFinite && _fallbackSize.height > 0.0
        ? _fallbackSize.height
        : 0.0;
    final targetW = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : (fallbackW > 0.0 ? fallbackW : constraints.minWidth);
    final targetH = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : (fallbackH > 0.0 ? fallbackH : constraints.minHeight);
    return constraints.constrain(
      ui.Size(
        targetW.isFinite ? targetW : 0.0,
        targetH.isFinite ? targetH : 0.0,
      ),
    );
  }

  @override
  void performLayout() {
    size = computeDryLayout(constraints);
  }

  @override
  void paint(PaintingContext context, ui.Offset offset) {
    if (size.width <= 0.0 || size.height <= 0.0) {
      return;
    }
    final logicalToRoot = attached ? getTransformTo(null) : Matrix4.identity();
    final canvas = context.canvas;
    canvas.save();
    if (offset != ui.Offset.zero) {
      canvas.translate(offset.dx, offset.dy);
    }
    _delegate.paint(canvas, size, logicalToRoot);
    canvas.restore();
  }
}
